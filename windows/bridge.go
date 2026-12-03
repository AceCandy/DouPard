package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/egoist/mygo"
)

type QRStatusKind int

const (
	QRIdle QRStatusKind = iota
	QRLoading
	QRReady
	QRScanned
	QRConfirmed
	QRExpired
	QRFailed
)

type QRUpdate struct {
	Kind        QRStatusKind
	Token       string
	ImageBase64 string
	Message     string
}

type CheckInResult struct {
	Success          bool
	AlreadyCheckedIn bool
	Message          string
}

type StreamCallbacks struct {
	OnDelta    func(string)
	OnMeta     func(convID, sectionID, msgID string)
	OnComplete func(full string)
	OnError    func(code int, msg string)
}

// BridgeSink 暴露给后台隐藏 WebView2 页面回调 Go（接收 SSE 流式分片与原版 TTS 播放状态）。
type BridgeSink struct {
	bridge *DoubaoBridge
}

func (s *BridgeSink) Event(payload string) {
	if s.bridge != nil {
		s.bridge.handlePageEvent(payload)
	}
}

// DoubaoBridge 后台静默豆包协议与签名引擎（基于 MyGo Hidden WebView2 窗口）。
type DoubaoBridge struct {
	win *mygo.Window

	readyMu   sync.Mutex
	isReady   bool
	readyCh   chan struct{}
	navMu     sync.Mutex
	navCh     chan struct{}
	verifyWin bool

	streamMu      sync.Mutex
	activeStreams map[string]StreamCallbacks
	streamBuffers map[string]string

	qrMu     sync.Mutex
	qrCancel context.CancelFunc

	ttsMu        sync.Mutex
	onTTSPlaying func(bool)

	OnReady func()
	OnLog   func(string)
}

func NewDoubaoBridge() *DoubaoBridge {
	return &DoubaoBridge{
		readyCh:       make(chan struct{}),
		activeStreams: make(map[string]StreamCallbacks),
		streamBuffers: make(map[string]string),
	}
}

func (b *DoubaoBridge) Start() {
	b.log("正在后台静默初始化豆包协议引擎...")
	b.win = mygo.NewWindow(mygo.WindowOptions{
		Title:       "豆包安全验证",
		URL:         "https://www.doubao.com/chat/",
		Hidden:      true,
		SkipTaskbar: true,
		Width:       460,
		Height:      620,
		Page: mygo.PageOptions{
			PreloadScript:        doubaoBridgeJS,
			TrustedOrigins:       []string{"https://www.doubao.com", "https://accounts.doubao.com"},
			BackgroundThrottling: mygo.ThrottlingOff,
			Autoplay:             mygo.AutoplayAllow,
		},
	})

	b.win.OnClose(func(e *mygo.CloseEvent) {
		if !appQuitting {
			e.PreventDefault()
			b.win.Hide()
			b.verifyWin = false
		}
	})

	b.win.Page().OnDidFinishLoad(func() {
		u := b.win.Page().URL()
		if !strings.Contains(strings.ToLower(u), "doubao.com") {
			return
		}
		go func() {
			time.Sleep(550 * time.Millisecond)
			_, _ = mygo.EvalAs[bool](b.win.Page(), doubaoBridgeJS)

			b.navMu.Lock()
			if b.navCh != nil {
				close(b.navCh)
				b.navCh = nil
			}
			b.navMu.Unlock()

			b.readyMu.Lock()
			first := !b.isReady
			if first {
				b.isReady = true
				close(b.readyCh)
			}
			b.readyMu.Unlock()

			if first {
				b.log("豆包后台协议引擎已就绪")
				if b.OnReady != nil {
					b.OnReady()
				}
			}
		}()
	})
}

func (b *DoubaoBridge) WaitReady(timeout time.Duration) {
	select {
	case <-b.readyCh:
	case <-time.After(timeout):
	}
}

func (b *DoubaoBridge) navigateAndWait(targetURL string, timeout time.Duration) {
	if b.win == nil || b.win.Page() == nil {
		return
	}
	ch := make(chan struct{})
	b.navMu.Lock()
	b.navCh = ch
	b.navMu.Unlock()

	b.win.Page().LoadURL(targetURL)
	select {
	case <-ch:
	case <-time.After(timeout):
	}
	_, _ = mygo.EvalAs[bool](b.win.Page(), doubaoBridgeJS)
}

func (b *DoubaoBridge) fetchJSON(rawURL, method string, body any) (map[string]any, error) {
	b.WaitReady(12 * time.Second)
	if b.win == nil || b.win.Page() == nil {
		return nil, fmt.Errorf("engine not ready")
	}
	_, _ = mygo.EvalAs[bool](b.win.Page(), doubaoBridgeJS)

	bodyStr := ""
	if body != nil {
		if bs, err := json.Marshal(body); err == nil {
			bodyStr = string(bs)
		}
	}

	uJSON, _ := json.Marshal(rawURL)
	mJSON, _ := json.Marshal(method)
	bJSON, _ := json.Marshal(bodyStr)
	code := fmt.Sprintf("return await window.__DBFetchJSONStr(%s, %s, %s);", string(uJSON), string(mJSON), string(bJSON))

	resStr, err := mygo.EvalAs[string](b.win.Page(), code)
	if err != nil {
		return nil, err
	}
	var out map[string]any
	if err := json.Unmarshal([]byte(resStr), &out); err != nil {
		return nil, err
	}
	return out, nil
}

// MARK: - 1. 账号信息查询
func (b *DoubaoBridge) FetchAccountInfo() UserProfile {
	const endpoint = "https://www.doubao.com/passport/account/info/v2/?aid=497858&account_sdk_source=web&device_platform=web&language=zh&sdk_version=2.2.11-doubao.0"
	res, err := b.fetchJSON(endpoint, "GET", nil)
	if err != nil || res == nil {
		return UserProfile{}
	}
	jMap, _ := res["json"].(map[string]any)
	data, _ := jMap["data"].(map[string]any)
	if data == nil {
		return UserProfile{}
	}
	uid := asStr(data["user_id_str"])
	if uid == "" && data["user_id"] != nil {
		uid = fmt.Sprintf("%v", data["user_id"])
	}
	if uid == "" || uid == "0" {
		return UserProfile{}
	}
	name := asStr(data["name"])
	if name == "" {
		name = asStr(data["screen_name"])
	}
	if name == "" {
		name = "豆包用户"
	}
	return UserProfile{
		UserID:    uid,
		Nickname:  name,
		AvatarURL: asStr(data["avatar_url"]),
	}
}

// MARK: - 2. 原生二维码扫码登录
func (b *DoubaoBridge) StartQRLogin(onUpdate func(QRUpdate), onLoggedIn func(UserProfile)) {
	b.StopQRLogin()
	ctx, cancel := context.WithCancel(context.Background())
	b.qrMu.Lock()
	b.qrCancel = cancel
	b.qrMu.Unlock()

	onUpdate(QRUpdate{Kind: QRLoading})

	go func() {
		b.WaitReady(12 * time.Second)
		if ctx.Err() != nil {
			return
		}

		const qrEndpoint = "https://www.doubao.com/passport/web/get_qrcode/?aid=497858&account_sdk_source=web&language=zh&next=https%3A%2F%2Fwww.doubao.com%2Fchat%2F"
		res, err := b.fetchJSON(qrEndpoint, "GET", nil)
		if ctx.Err() != nil {
			return
		}
		jMap, _ := res["json"].(map[string]any)
		data, _ := jMap["data"].(map[string]any)
		if err != nil || data == nil || asInt(data["error_code"], -1) != 0 {
			desc := asStr(data["description"])
			if desc == "" {
				desc = "获取登录二维码失败，请重试"
			}
			onUpdate(QRUpdate{Kind: QRFailed, Message: desc})
			return
		}

		token := asStr(data["token"])
		qrcode := asStr(data["qrcode"])
		if token == "" || qrcode == "" {
			onUpdate(QRUpdate{Kind: QRFailed, Message: "二维码数据为空"})
			return
		}

		b.log("已获取豆包登录二维码，等待手机扫码...")
		onUpdate(QRUpdate{Kind: QRReady, Token: token, ImageBase64: qrcode})

		for i := 0; i < 80; i++ {
			select {
			case <-ctx.Done():
				return
			case <-time.After(1500 * time.Millisecond):
			}

			checkURL := "https://www.doubao.com/passport/web/check_qrconnect/?aid=497858&account_sdk_source=web&language=zh&next=https%3A%2F%2Fwww.doubao.com%2Fchat%2F&token=" + url.QueryEscape(token)
			pRes, pErr := b.fetchJSON(checkURL, "GET", nil)
			if ctx.Err() != nil {
				return
			}
			if pErr != nil || pRes == nil {
				continue
			}
			pJson, _ := pRes["json"].(map[string]any)
			pData, _ := pJson["data"].(map[string]any)
			if pData == nil {
				continue
			}

			code := asInt(pData["error_code"], 0)
			if code != 0 {
				if code == 2035 || code == 1105 {
					desc := asStr(pData["description"])
					if desc == "" {
						desc = fmt.Sprintf("触发风控校验(%d)", code)
					}
					onUpdate(QRUpdate{Kind: QRFailed, Message: desc + "，请点下方「安全验证」"})
					return
				}
				continue
			}

			status := strings.ToLower(asStr(pData["status"]))
			switch status {
			case "scanned":
				onUpdate(QRUpdate{Kind: QRScanned})
			case "confirmed", "login":
				onUpdate(QRUpdate{Kind: QRConfirmed})
				b.log("扫码已确认，正在建立豆包登录态...")

				if redirect := asStr(pData["redirect_url"]); redirect != "" {
					b.navigateAndWait(redirect, 8*time.Second)
				}
				if !strings.Contains(strings.ToLower(b.win.Page().URL()), "www.doubao.com") {
					b.navigateAndWait("https://www.doubao.com/chat/", 8*time.Second)
				}

				for attempt := 1; attempt <= 8; attempt++ {
					if ctx.Err() != nil {
						return
					}
					profile := b.FetchAccountInfo()
					if profile.LoggedIn() {
						b.log("豆包登录成功：" + profile.Nickname)
						onLoggedIn(profile)
						return
					}
					if attempt == 3 {
						b.navigateAndWait("https://www.doubao.com/chat/", 8*time.Second)
					} else {
						time.Sleep(750 * time.Millisecond)
					}
				}
				onUpdate(QRUpdate{Kind: QRFailed, Message: "登录态同步超时，请关闭后刷新账号"})
				return

			case "expired":
				onUpdate(QRUpdate{Kind: QRExpired, Message: "二维码已过期，请刷新"})
				return
			case "refused":
				onUpdate(QRUpdate{Kind: QRExpired, Message: "手机端已取消登录"})
				return
			}
		}

		onUpdate(QRUpdate{Kind: QRExpired, Message: "二维码已超时，请刷新"})
	}()
}

func (b *DoubaoBridge) StopQRLogin() {
	b.qrMu.Lock()
	if b.qrCancel != nil {
		b.qrCancel()
		b.qrCancel = nil
	}
	b.qrMu.Unlock()
}

func (b *DoubaoBridge) Logout() {
	_, _ = b.fetchJSON("https://www.doubao.com/passport/web/logout/?aid=497858&account_sdk_source=web", "GET", nil)
	_ = mygo.Cookies.Clear()
	if b.win != nil && b.win.Page() != nil {
		b.win.Page().LoadURL("https://www.doubao.com/chat/")
	}
	b.log("已退出豆包账号并清理会话")
}

func (b *DoubaoBridge) OpenVerifyFallback(onDone func(UserProfile)) {
	if b.win == nil {
		return
	}
	b.verifyWin = true
	b.win.Center()
	b.win.Show()
	b.win.Focus()

	go func() {
		for i := 0; i < 90; i++ {
			time.Sleep(2 * time.Second)
			if !b.verifyWin {
				return
			}
			p := b.FetchAccountInfo()
			if p.LoggedIn() {
				b.verifyWin = false
				b.win.Hide()
				onDone(p)
				return
			}
		}
	}()
}

const (
	doubaoPCQuery  = "aid=582478&device_platform=web&language=zh&pc_version=2.38.20&pkg_type=release_version&real_aid=582478&region=CN&samantha_web=1&sys_region=CN&use-olympus-account=1&version_code=20800"
	doubaoWebQuery = "aid=497858&device_platform=web&language=zh&pc_version=2.38.20&pkg_type=release_version&real_aid=497858&region=CN&samantha_web=1&sys_region=CN&use-olympus-account=1&version_code=20800"
)

// MARK: - 3. 每日签到与额度查询（对齐豆包桌面端 doubao_pc aid=582478 协议）
func (b *DoubaoBridge) FetchCreditSummary() (string, *bool) {
	endpoint := "https://www.doubao.com/commerce/benefit_supply/credit/get_credit_num_optional_tasks?" + doubaoPCQuery
	res, err := b.fetchJSON(endpoint, "POST", map[string]any{"need_tasks": true})
	if err != nil || res == nil {
		return "—", nil
	}
	jMap, _ := res["json"].(map[string]any)
	data, _ := jMap["data"].(map[string]any)
	if data == nil {
		return "—", nil
	}

	credit := "—"
	if info, ok := data["credit_info"].(map[string]any); ok {
		for _, k := range []string{"total_credit", "remain_credit", "credit_num", "available_credit"} {
			if v, exists := info[k]; exists && v != nil {
				credit = fmt.Sprintf("%v", v)
				break
			}
		}
	}

	var checkedIn *bool
	if tasks, ok := data["optional_tasks"].([]any); ok {
		for _, raw := range tasks {
			t, ok := raw.(map[string]any)
			if !ok {
				continue
			}
			comb := asStr(t["task_key"]) + asStr(t["title"])
			if strings.Contains(strings.ToLower(comb), "checkin") || strings.Contains(comb, "签到") {
				st := asInt(t["status"], -1)
				if st >= 0 {
					v := st == 2 || st == 3
					checkedIn = &v
				}
			}
		}
	}
	return credit, checkedIn
}

func (b *DoubaoBridge) discoverCampaignGroupCode() (groupCode string, alreadyCheckedIn bool) {
	// 1. 从 /alice/user/launch 获取当前账号真实活动 campaign_group_code
	launchURL := "https://www.doubao.com/alice/user/launch?" + doubaoPCQuery
	if res, err := b.fetchJSON(launchURL, "POST", map[string]any{}); err == nil && res != nil {
		jMap, _ := res["json"].(map[string]any)
		data, _ := jMap["data"].(map[string]any)
		for _, container := range []map[string]any{
			asMap(asMap(data["basic"])["ug_campaign_info"]),
			asMap(data["ug_campaign_info"]),
			asMap(asMap(data["basic"])["activity_entry"]),
			asMap(data["activity_entry"]),
		} {
			if code := strings.TrimSpace(asStr(container["campaign_group_code"])); code != "" {
				groupCode = code
				break
			}
		}
	}

	// 2. 调用 /alice/ug/campaign/landing/get 检查今日是否已完成签到（chosen_type == 2 为 CompleteCheckinPage）
	landingURL := "https://www.doubao.com/alice/ug/campaign/landing/get?" + doubaoPCQuery
	if res, err := b.fetchJSON(landingURL, "POST", map[string]any{}); err == nil && res != nil {
		jMap, _ := res["json"].(map[string]any)
		data, _ := jMap["data"].(map[string]any)
		if data != nil {
			chosenType := asInt(data["chosen_type"], 0)
			b.log(fmt.Sprintf("签到活动探测：chosen_type=%d, group=%s", chosenType, groupCode))
			if chosenType == 2 {
				alreadyCheckedIn = true
			}
			if groupCode == "" {
				if ep := asMap(data["extra_params"]); ep != nil {
					if c := strings.TrimSpace(asStr(ep["campaign_group_code"])); c != "" {
						groupCode = c
					}
				}
			}
		}
	}
	return groupCode, alreadyCheckedIn
}

func (b *DoubaoBridge) PerformDailyCheckIn() CheckInResult {
	groupCode, alreadyDone := b.discoverCampaignGroupCode()
	if alreadyDone {
		return CheckInResult{Success: true, AlreadyCheckedIn: true, Message: "今日已完成签到 ✓"}
	}

	// 按官方 s2-ug-sidebar-landing-popup (bYR.is) 协议构造真实请求：
	// DailyCheckIn({ scene: campaignGroupCode || undefined }) —— 不传虚构 scene，空时直接传 {}
	var payloads []map[string]any
	if groupCode != "" {
		payloads = append(payloads, map[string]any{"scene": groupCode})
	}
	payloads = append(payloads, map[string]any{})
	for _, known := range []string{"pc_incentive_task_mvp_v3", "pc_incentive_task_mvp_v2", "pc_incentive_task_mvp_v1"} {
		if known != groupCode {
			payloads = append(payloads, map[string]any{"scene": known})
		}
	}

	queries := []string{doubaoPCQuery, doubaoWebQuery}
	lastMsg := ""

	for _, q := range queries {
		checkURL := "https://www.doubao.com/alice/ug/campaign/landing/checkin?" + q
		for _, body := range payloads {
			res, err := b.fetchJSON(checkURL, "POST", body)
			if err != nil || res == nil {
				continue
			}
			jMap, _ := res["json"].(map[string]any)
			if jMap == nil {
				continue
			}

			code := asInt(jMap["code"], asInt(jMap["status_code"], -1))
			msg := asStr(jMap["msg"])
			if msg == "" {
				msg = asStr(jMap["message"])
			}
			data := asMap(jMap["data"])
			checkedIn, _ := data["checked_in"].(bool)
			days := asInt(data["continuous_days"], 0)
			b.log(fmt.Sprintf("签到接口返回：code=%d checked_in=%v days=%d msg=%s", code, checkedIn, days, msg))

			if msg != "" {
				lastMsg = msg
			}

			if code == 710012001 || strings.Contains(msg, "登录") {
				return CheckInResult{Success: false, Message: "请先登录豆包账号"}
			}
			if (code == 0 || code == 200) && (checkedIn || data != nil) {
				if days > 0 {
					return CheckInResult{Success: true, Message: fmt.Sprintf("签到成功 ✓（已连续 %d 天）", days)}
				}
				return CheckInResult{Success: true, Message: "今日签到成功 ✓"}
			}
			if strings.Contains(msg, "已签到") || strings.Contains(msg, "重复") || strings.Contains(strings.ToLower(msg), "already") {
				return CheckInResult{Success: true, AlreadyCheckedIn: true, Message: "今日已完成签到 ✓"}
			}
		}
	}

	// 兜底：查询 V3 激励任务详情，领取已完成的每日任务奖励
	v3Group := groupCode
	if v3Group == "" {
		v3Group = "pc_incentive_task_mvp_v3"
	}
	v3URL := "https://www.doubao.com/alice/ug/campaign/v3/detail/?" + doubaoPCQuery
	if v3Res, err := b.fetchJSON(v3URL, "POST", map[string]any{"campaign_group_code": v3Group}); err == nil && v3Res != nil {
		jMap, _ := v3Res["json"].(map[string]any)
		data := asMap(jMap["data"])
		if tasks, ok := data["tasks"].([]any); ok {
			for _, raw := range tasks {
				item := asMap(raw)
				if item == nil {
					continue
				}
				title := asStr(item["title"])
				itemCode := asStr(item["campaign_code"])
				if itemCode == "" {
					itemCode = asStr(item["campaign_item_code"])
				}
				taskID := asStr(item["task_id"])
				if strings.Contains(title, "签到") || strings.Contains(strings.ToLower(itemCode), "checkin") || strings.Contains(strings.ToLower(itemCode), "signin") {
					claimURL := "https://www.doubao.com/alice/ug/campaign/item/reward/claim/?" + doubaoPCQuery
					if cRes, cErr := b.fetchJSON(claimURL, "POST", map[string]any{
						"task_id":             taskID,
						"campaign_group_code": v3Group,
						"campaign_item_code":  itemCode,
					}); cErr == nil && cRes != nil {
						cj, _ := cRes["json"].(map[string]any)
						cCode := asInt(cj["code"], -1)
						cMsg := asStr(cj["msg"])
						if cCode == 0 {
							return CheckInResult{Success: true, Message: "每日签到奖励领取成功 ✓"}
						}
						if strings.Contains(cMsg, "已") {
							return CheckInResult{Success: true, AlreadyCheckedIn: true, Message: "今日已完成签到 ✓"}
						}
					}
				}
			}
		}
	}

	if lastMsg == "" || lastMsg == "系统错误" {
		return CheckInResult{Success: false, Message: "当前账号暂未命中签到活动（或需在豆包桌面端触发一次）"}
	}
	return CheckInResult{Success: false, Message: lastMsg}
}

func asMap(v any) map[string]any {
	if m, ok := v.(map[string]any); ok {
		return m
	}
	return nil
}

// MARK: - 4. 快速翻译与 SSE 流式对话
func (b *DoubaoBridge) QuickTranslate(text string, targetLangCode int) (string, string) {
	const endpoint = "https://www.doubao.com/samantha/plugin/translate?aid=582478&version_code=20800&device_platform=web&language=zh"
	res, err := b.fetchJSON(endpoint, "POST", map[string]any{
		"raw_text":    text,
		"target_lang": targetLangCode,
		"source_lang": 0,
	})
	if err != nil || res == nil {
		return "", "网络请求失败"
	}
	jMap, _ := res["json"].(map[string]any)
	code := asInt(jMap["code"], -1)
	if code == 0 {
		if data, ok := jMap["data"].(map[string]any); ok {
			for _, k := range []string{"translated_text", "target_text", "result"} {
				if v := asStr(data[k]); v != "" {
					return v, ""
				}
			}
		}
	}
	msg := asStr(jMap["msg"])
	if msg == "" {
		msg = asStr(jMap["message"])
	}
	if msg == "" {
		msg = fmt.Sprintf("翻译接口错误(%d)", code)
	}
	return "", msg
}

func (b *DoubaoBridge) StartStream(reqID, prompt, convID, sectionID string, cb StreamCallbacks) {
	b.streamMu.Lock()
	b.activeStreams[reqID] = cb
	b.streamBuffers[reqID] = ""
	b.streamMu.Unlock()

	go func() {
		b.WaitReady(12 * time.Second)
		if b.win == nil || b.win.Page() == nil {
			b.failStream(reqID, -1, "后台协议引擎未就绪")
			return
		}
		_, _ = mygo.EvalAs[bool](b.win.Page(), doubaoBridgeJS)

		if convID == "" {
			convID = "0"
		}
		if sectionID == "" {
			sectionID = "0"
		}
		rJ, _ := json.Marshal(reqID)
		pJ, _ := json.Marshal(prompt)
		cJ, _ := json.Marshal(convID)
		sJ, _ := json.Marshal(sectionID)
		code := fmt.Sprintf("window.__DBStartStream(%s, %s, %s, %s); return true;", rJ, pJ, cJ, sJ)
		if _, err := mygo.EvalAs[bool](b.win.Page(), code); err != nil {
			b.failStream(reqID, -1, "启动流式请求失败："+err.Error())
		}
	}()
}

func (b *DoubaoBridge) AbortStream(reqID string) {
	if reqID == "" {
		return
	}
	b.streamMu.Lock()
	delete(b.activeStreams, reqID)
	delete(b.streamBuffers, reqID)
	b.streamMu.Unlock()

	if b.win != nil && b.win.Page() != nil {
		rJ, _ := json.Marshal(reqID)
		_, _ = b.win.Page().Eval(fmt.Sprintf("window.__DBAbortStream && window.__DBAbortStream(%s);", rJ))
	}
}

func (b *DoubaoBridge) failStream(reqID string, code int, msg string) {
	b.streamMu.Lock()
	cb, ok := b.activeStreams[reqID]
	delete(b.activeStreams, reqID)
	delete(b.streamBuffers, reqID)
	b.streamMu.Unlock()
	if ok && cb.OnError != nil {
		cb.OnError(code, msg)
	}
}

// MARK: - 5. 原版豆包神经网络语音朗读（温柔桃子）
func (b *DoubaoBridge) StartSpeak(text string, onPlaying func(bool)) {
	b.ttsMu.Lock()
	b.onTTSPlaying = onPlaying
	b.ttsMu.Unlock()

	if onPlaying != nil {
		onPlaying(true)
	}

	go func() {
		b.WaitReady(12 * time.Second)
		if b.win == nil || b.win.Page() == nil {
			if onPlaying != nil {
				onPlaying(false)
			}
			return
		}
		_, _ = mygo.EvalAs[bool](b.win.Page(), doubaoBridgeJS)
		tJ, _ := json.Marshal(text)
		code := fmt.Sprintf("window.__DBPlayDoubaoTTS(%s, 'zh_female_taozi_conversation_v4_wvae_bigtts'); return true;", tJ)
		if _, err := mygo.EvalAs[bool](b.win.Page(), code); err != nil && onPlaying != nil {
			onPlaying(false)
		}
	}()
}

func (b *DoubaoBridge) StopSpeak() {
	b.ttsMu.Lock()
	cb := b.onTTSPlaying
	b.ttsMu.Unlock()
	if cb != nil {
		cb(false)
	}
	if b.win != nil && b.win.Page() != nil {
		_, _ = b.win.Page().Eval("window.__DBStopDoubaoTTS && window.__DBStopDoubaoTTS();")
	}
}

// MARK: - 处理页面回调事件
func (b *DoubaoBridge) handlePageEvent(raw string) {
	var msg map[string]any
	if err := json.Unmarshal([]byte(raw), &msg); err != nil {
		return
	}
	evType := asStr(msg["type"])
	if evType == "tts_state" {
		playing, _ := msg["playing"].(bool)
		b.ttsMu.Lock()
		cb := b.onTTSPlaying
		b.ttsMu.Unlock()
		if cb != nil {
			cb(playing)
		}
		return
	}

	reqID := asStr(msg["reqId"])
	if reqID == "" {
		return
	}
	b.streamMu.Lock()
	cb, ok := b.activeStreams[reqID]
	b.streamMu.Unlock()
	if !ok {
		return
	}

	switch evType {
	case "meta":
		if cb.OnMeta != nil {
			cb.OnMeta(asStr(msg["conversationId"]), asStr(msg["sectionId"]), asStr(msg["messageId"]))
		}
	case "delta":
		if delta := asStr(msg["text"]); delta != "" {
			b.streamMu.Lock()
			b.streamBuffers[reqID] += delta
			b.streamMu.Unlock()
			if cb.OnDelta != nil {
				cb.OnDelta(delta)
			}
		}
	case "done":
		b.streamMu.Lock()
		full := b.streamBuffers[reqID]
		delete(b.activeStreams, reqID)
		delete(b.streamBuffers, reqID)
		b.streamMu.Unlock()
		if cb.OnComplete != nil {
			cb.OnComplete(full)
		}
	case "error":
		b.failStream(reqID, asInt(msg["code"], -1), asStr(msg["message"]))
	}
}

func (b *DoubaoBridge) log(s string) {
	if b.OnLog != nil {
		b.OnLog(s)
	}
}

func asStr(v any) string {
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}

func asInt(v any, def int) int {
	switch x := v.(type) {
	case float64:
		return int(x)
	case int:
		return x
	case int64:
		return int(x)
	default:
		return def
	}
}

const doubaoBridgeJS = `(() => {
  if (window.__DBMyGoBridgeInstalled) return true;
  window.__DBMyGoBridgeInstalled = true;
  window.__DBStreamControllers = {};

  function postMsg(obj) {
    try {
      if (window.mygo && window.mygo.call) {
        window.mygo.call('BridgeSink.Event', JSON.stringify(obj)).catch(() => {});
      }
    } catch (_) {}
  }

  function getCookie(name) {
    const parts = (document.cookie || '').split(';');
    for (const p of parts) {
      const idx = p.indexOf('=');
      if (idx > 0 && p.slice(0, idx).trim() === name) {
        return decodeURIComponent(p.slice(idx + 1).trim());
      }
    }
    return '';
  }

  window.__DBFetchJSONStr = async (url, method, bodyJsonStr) => {
    try {
      const headers = { 'Accept': 'application/json, text/plain, */*' };
      const csrf = getCookie('passport_csrf_token') || getCookie('passport_csrf_token_default') || '';
      if (csrf && url.includes('/passport/')) {
        headers['x-tt-passport-csrf-token'] = csrf;
      }
      const opts = { method: method || 'GET', credentials: 'include', headers };
      if (bodyJsonStr && method !== 'GET') {
        headers['Content-Type'] = 'application/json';
        opts.body = bodyJsonStr;
      }
      const resp = await fetch(url, opts);
      const text = await resp.text();
      let parsed = null;
      try { parsed = JSON.parse(text); } catch (_) {}
      return JSON.stringify({ status: resp.status, json: parsed, raw: text });
    } catch (e) {
      return JSON.stringify({ status: 0, json: null, error: String((e && e.message) || e) });
    }
  };

  window.__DBAbortStream = (reqId) => {
    const ctrl = window.__DBStreamControllers[reqId];
    if (ctrl) {
      try { ctrl.abort(); } catch (_) {}
      delete window.__DBStreamControllers[reqId];
    }
  };

  function extractTextFromEventData(eventType, rawData) {
    if (!rawData) return { delta: '', meta: null, err: null, fin: false };
    let obj = rawData;
    if (typeof obj === 'string') {
      try { obj = JSON.parse(obj); } catch (_) { return { delta: '', meta: null, err: null, fin: false }; }
    }
    if (eventType === 2003) return { delta: '', meta: null, err: null, fin: true };
    if (eventType === 2005) {
      const msg = (obj.error_detail && obj.error_detail.message) || obj.message || obj.msg || '豆包服务返回错误';
      const code = (obj.error_detail && obj.error_detail.code) || obj.code || -1;
      return { delta: '', meta: null, err: { code, message: String(msg) }, fin: false };
    }
    let meta = null;
    if (obj.conversation_id || obj.section_id || obj.message_id) {
      meta = {
        conversation_id: obj.conversation_id ? String(obj.conversation_id) : null,
        section_id: obj.section_id ? String(obj.section_id) : null,
        message_id: obj.message_id ? String(obj.message_id) : null
      };
    }
    if (obj.message && typeof obj.message.content === 'string') {
      const ct = obj.message.content_type;
      if (ct === undefined || ct === 2001 || ct === 2008 || ct === 2011 || ct === 1 || ct === 10000) {
        try {
          const inner = JSON.parse(obj.message.content);
          if (typeof inner.text === 'string' && inner.text.length > 0)
            return { delta: inner.text, meta, err: null, fin: !!obj.is_finish };
          if (inner.text_block && typeof inner.text_block.text === 'string')
            return { delta: inner.text_block.text, meta, err: null, fin: !!obj.is_finish };
        } catch (_) {
          if (obj.message.content.length > 0 && !obj.message.content.startsWith('{'))
            return { delta: obj.message.content, meta, err: null, fin: !!obj.is_finish };
        }
      }
    }
    if (Array.isArray(obj.blocks)) {
      let piece = '';
      for (const b of obj.blocks) {
        if (!b) continue;
        let c = b.content;
        if (typeof c === 'string') { try { c = JSON.parse(c); } catch (_) {} }
        if (c && typeof c.text === 'string') piece += c.text;
        else if (c && c.text_block && typeof c.text_block.text === 'string') piece += c.text_block.text;
      }
      if (piece) return { delta: piece, meta, err: null, fin: false };
    }
    if (Array.isArray(obj.patch_op)) {
      let piece = '';
      for (const op of obj.patch_op) {
        const pv = op && op.patch_value;
        if (pv && Array.isArray(pv.content_block)) {
          for (const blk of pv.content_block) {
            if (blk && blk.content && blk.content.text_block && typeof blk.content.text_block.text === 'string')
              piece += blk.content.text_block.text;
          }
        }
      }
      if (piece) return { delta: piece, meta, err: null, fin: false };
    }
    return { delta: '', meta, err: null, fin: !!obj.is_finish };
  }

  window.__DBStartStream = async (reqId, promptText, conversationId, sectionId) => {
    window.__DBAbortStream(reqId);
    const ctrl = new AbortController();
    window.__DBStreamControllers[reqId] = ctrl;
    try {
      const localMsgId = (crypto && crypto.randomUUID) ? crypto.randomUUID() : ('lm_' + Date.now());
      const hasConv = !!(conversationId && conversationId !== '0');
      const localConvId = hasConv ? conversationId : ('local_' + Date.now() + Math.floor(Math.random() * 10000));
      const params = new URLSearchParams({
        aid: '497858', device_platform: 'web', language: 'zh', pkg_type: 'release_version',
        real_aid: '497858', region: 'CN', samantha_web: '1', sys_region: 'CN',
        'use-olympus-account': '1', version_code: '20800'
      });
      const body = {
        messages: [{ content: JSON.stringify({ text: promptText }), content_type: 2001, attachments: [], references: [] }],
        completion_option: {
          is_regen: false, with_suggest: false, need_create_conversation: !hasConv,
          launch_stage: 1, is_replace: false, is_delete: false, message_from: 0, event_id: '0'
        },
        conversation_id: hasConv ? conversationId : '0',
        local_conversation_id: localConvId,
        local_message_id: localMsgId
      };
      if (hasConv && sectionId && sectionId !== '0') body.section_id = sectionId;

      const resp = await fetch('https://www.doubao.com/samantha/chat/completion?' + params.toString(), {
        method: 'POST', credentials: 'include', signal: ctrl.signal,
        headers: { 'Content-Type': 'application/json', 'Accept': 'text/event-stream', 'Agw-Js-Conv': 'str' },
        body: JSON.stringify(body)
      });

      const ctype = (resp.headers.get('content-type') || '').toLowerCase();
      if (!resp.ok || ctype.includes('application/json')) {
        const txt = await resp.text();
        let code = resp.status, msg = txt.slice(0, 200);
        try { const j = JSON.parse(txt); code = j.code || code; msg = j.msg || j.message || msg; } catch (_) {}
        postMsg({ type: 'error', reqId, code, message: String(msg) });
        return;
      }

      const reader = resp.body.getReader();
      const decoder = new TextDecoder('utf-8');
      let buffer = '', gotAny = false;
      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        buffer += decoder.decode(value, { stream: true });
        const lines = buffer.split(/\r?\n/);
        buffer = lines.pop() || '';
        for (const rawLine of lines) {
          const line = rawLine.trim();
          if (!line.startsWith('data:')) continue;
          const payloadStr = line.slice(5).trim();
          if (!payloadStr || payloadStr === '[DONE]') continue;
          try {
            const frame = JSON.parse(payloadStr);
            const parsed = extractTextFromEventData(frame.event_type, frame.event_data);
            if (parsed.meta) {
              postMsg({
                type: 'meta', reqId,
                conversationId: parsed.meta.conversation_id || '',
                sectionId: parsed.meta.section_id || '',
                messageId: parsed.meta.message_id || ''
              });
            }
            if (parsed.err) {
              postMsg({ type: 'error', reqId, code: parsed.err.code, message: parsed.err.message });
              return;
            }
            if (parsed.delta) {
              gotAny = true;
              postMsg({ type: 'delta', reqId, text: parsed.delta });
            }
            if (parsed.fin && frame.event_type === 2003) {
              postMsg({ type: 'done', reqId });
              return;
            }
          } catch (_) {}
        }
      }
      if (!gotAny) postMsg({ type: 'error', reqId, code: -2, message: '未收到回复内容，请检查豆包登录状态' });
      else postMsg({ type: 'done', reqId });
    } catch (e) {
      if (e && e.name === 'AbortError') return;
      postMsg({ type: 'error', reqId, code: -1, message: String((e && e.message) || e) });
    } finally {
      delete window.__DBStreamControllers[reqId];
    }
  };

  // 原版豆包神经网络语音流（温柔桃子 AAC 逐句队列播放 + 系统语音兜底）
  let ttsWs = null, ttsQueue = [], ttsAudio = null, ttsStreamDone = false, ttsGotAudio = false;

  function playNextTts() {
    if (!ttsQueue.length) {
      ttsAudio = null;
      if (ttsStreamDone) postMsg({ type: 'tts_state', playing: false });
      return;
    }
    const blobUrl = ttsQueue.shift();
    const audio = new Audio(blobUrl);
    ttsAudio = audio;
    audio.onended = () => { URL.revokeObjectURL(blobUrl); playNextTts(); };
    audio.onerror = () => { URL.revokeObjectURL(blobUrl); playNextTts(); };
    audio.play().catch(() => { URL.revokeObjectURL(blobUrl); playNextTts(); });
  }

  function fallbackSpeech(text) {
    try {
      window.speechSynthesis.cancel();
      const u = new SpeechSynthesisUtterance(text);
      u.lang = 'zh-CN';
      u.onend = () => postMsg({ type: 'tts_state', playing: false });
      u.onerror = () => postMsg({ type: 'tts_state', playing: false });
      window.speechSynthesis.speak(u);
    } catch (_) {
      postMsg({ type: 'tts_state', playing: false });
    }
  }

  window.__DBStopDoubaoTTS = () => {
    if (ttsWs) { try { ttsWs.close(); } catch (_) {} ttsWs = null; }
    if (ttsAudio) { try { ttsAudio.pause(); } catch (_) {} ttsAudio = null; }
    while (ttsQueue.length) { try { URL.revokeObjectURL(ttsQueue.shift()); } catch (_) {} }
    try { window.speechSynthesis.cancel(); } catch (_) {}
    ttsStreamDone = true;
    postMsg({ type: 'tts_state', playing: false });
  };

  window.__DBPlayDoubaoTTS = (text, speakerId) => {
    window.__DBStopDoubaoTTS();
    const clean = String(text || '').trim();
    if (!clean) { postMsg({ type: 'tts_state', playing: false }); return; }
    ttsStreamDone = false;
    ttsGotAudio = false;
    let chunks = [];

    function flush() {
      if (!chunks.length) return;
      const blob = new Blob(chunks, { type: 'audio/aac' });
      chunks = [];
      if (blob.size > 0) {
        ttsGotAudio = true;
        ttsQueue.push(URL.createObjectURL(blob));
        if (!ttsAudio) playNextTts();
      }
    }

    const params = new URLSearchParams({
      speaker: speakerId || 'zh_female_taozi_conversation_v4_wvae_bigtts',
      format: 'aac', speech_rate: '0', pitch: '0',
      aid: '497858', device_platform: 'web', language: 'zh',
      version_code: '20800', samantha_web: '1', 'use-olympus-account': '1',
      region: 'CN', sys_region: 'CN'
    });

    try {
      ttsWs = new WebSocket('wss://ws-samantha.doubao.com/samantha/audio/tts?' + params.toString());
      ttsWs.binaryType = 'arraybuffer';
    } catch (_) {
      fallbackSpeech(clean);
      return;
    }

    ttsWs.onopen = () => {
      postMsg({ type: 'tts_state', playing: true });
      ttsWs.send(JSON.stringify({ event: 'text', text: clean }));
      ttsWs.send(JSON.stringify({ event: 'finish' }));
    };
    ttsWs.onmessage = (ev) => {
      if (typeof ev.data === 'string') {
        try {
          const obj = JSON.parse(ev.data);
          if (obj.event === 'sentence_end') flush();
          else if (obj.event === 'finish') {
            flush();
            ttsStreamDone = true;
            try { ttsWs && ttsWs.close(); } catch (_) {}
            if (!ttsAudio && !ttsQueue.length) postMsg({ type: 'tts_state', playing: false });
          } else if (obj.code && obj.code !== 0) {
            try { ttsWs && ttsWs.close(); } catch (_) {}
            if (!ttsGotAudio) fallbackSpeech(clean);
          }
        } catch (_) {}
      } else if (ev.data instanceof ArrayBuffer) {
        chunks.push(ev.data);
      }
    };
    ttsWs.onerror = () => { if (!ttsGotAudio) fallbackSpeech(clean); };
    ttsWs.onclose = () => {
      flush();
      ttsStreamDone = true;
      if (!ttsGotAudio) fallbackSpeech(clean);
      else if (!ttsAudio && !ttsQueue.length) postMsg({ type: 'tts_state', playing: false });
    };
  };

  return true;
})();`
