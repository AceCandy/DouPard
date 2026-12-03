import Foundation
import AppKit
import WebKit

struct DoubaoCheckInResult {
    let success: Bool
    let alreadyCheckedIn: Bool
    let message: String
    let rewardText: String?
}

struct DoubaoStreamCallbacks {
    var onDelta: (String) -> Void
    var onMeta: (_ conversationId: String?, _ sectionId: String?, _ messageId: String?) -> Void
    var onComplete: (_ fullText: String) -> Void
    var onError: (_ code: Int, _ message: String) -> Void
}

struct DoubaoTTSCallbacks {
    var onAudioChunk: (Data) -> Void
    var onFinish: () -> Void
    var onError: (String) -> Void
}

/// 隐藏在后台的豆包协议与签名传输引擎。
/// 界面层 100% 原生 SwiftUI；本引擎仅维护不可见的 doubao.com 同源上下文，
/// 自动复用字节官方 bd-ticket-guard / msToken / X-Bogus 签名器与持久化 Cookie，绝不向用户展示网页壳。
@MainActor
final class DoubaoAPIBridge: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private let webView: WKWebView
    private var hiddenWindow: NSWindow?
    private var fallbackWindow: NSWindow?

    private(set) var isReady: Bool = false
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []
    private var navigationWaiters: [CheckedContinuation<Void, Never>] = []

    private var activeStreams: [String: DoubaoStreamCallbacks] = [:]
    private var streamBuffers: [String: String] = [:]
    private var activeTTS: [String: DoubaoTTSCallbacks] = [:]
    private var qrPollTask: Task<Void, Never>?

    var onReadyChanged: ((Bool) -> Void)?
    var onLog: ((String) -> Void)?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false

        let ucc = WKUserContentController()
        config.userContentController = ucc

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        self.webView = wv

        super.init()

        ucc.add(self, name: "doubaoStream")
        wv.navigationDelegate = self

        // 挂载到离屏不可见窗口中，保证 WebKit 计时器与同源 fetch 签名脚本正常执行，不被系统挂起
        let win = NSWindow(
            contentRect: NSRect(x: -16000, y: -16000, width: 900, height: 640),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.alphaValue = 0.0
        win.ignoresMouseEvents = true
        win.contentView = wv
        win.orderBack(nil)
        self.hiddenWindow = win
    }

    func bootstrap() {
        onLog?("正在后台静默初始化豆包协议引擎...")
        if let url = URL(string: "https://www.doubao.com/chat/") {
            webView.load(URLRequest(url: url))
        }
    }

    func waitUntilReady(timeoutSeconds: Double = 10.0) async {
        if isReady { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                await withCheckedContinuation { cont in
                    if self.isReady {
                        cont.resume()
                    } else {
                        self.readyWaiters.append(cont)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            }
            _ = await group.next()
            group.cancelAll()
        }
    }

    /// 让后台 WebView 完整导航到目标 URL 并等待页面加载完成 + 桥接脚本重新挂载（避免重载竞态与跨子域 CORS 拦截）
    private func navigateAndWait(url: URL, timeoutSeconds: Double = 10.0) async {
        webView.load(URLRequest(url: url))
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                await withCheckedContinuation { cont in
                    self.navigationWaiters.append(cont)
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            }
            _ = await group.next()
            group.cancelAll()
        }
        await ensureBridgeHelpersInstalled()
    }

    // MARK: - WKNavigationDelegate
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let host = webView.url?.host ?? ""
        guard host.contains("doubao.com") else { return }

        // 等待页面风控/签名脚本完成挂载（约 0.6s）后安装桥接并唤醒等待者
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.ensureBridgeHelpersInstalled()

                let navWaiters = self.navigationWaiters
                self.navigationWaiters.removeAll()
                navWaiters.forEach { $0.resume() }

                if !self.isReady {
                    self.isReady = true
                    self.onReadyChanged?(true)
                    self.onLog?("豆包后台协议引擎已就绪")
                    let waiters = self.readyWaiters
                    self.readyWaiters.removeAll()
                    waiters.forEach { $0.resume() }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        onLog?("协议引擎加载异常：\(error.localizedDescription)")
        let navWaiters = navigationWaiters
        navigationWaiters.removeAll()
        navWaiters.forEach { $0.resume() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        onLog?("协议引擎网络连接异常：\(error.localizedDescription)")
        let navWaiters = navigationWaiters
        navigationWaiters.removeAll()
        navWaiters.forEach { $0.resume() }
    }

    // MARK: - 注入轻量同源通信脚本（支持 await 确保函数挂载完成后再调用）
    private func ensureBridgeHelpersInstalled() async {
        _ = try? await webView.evaluateJavaScript(Self.bridgeHelperScript)
    }

    private func installBridgeHelpers() {
        webView.evaluateJavaScript(Self.bridgeHelperScript, completionHandler: nil)
    }

    private static let bridgeHelperScript: String = #"""
        (() => {
          if (window.__DBNativeBridgeInstalled) return true;
          window.__DBNativeBridgeInstalled = true;
          window.__DBStreamControllers = {};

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

          window.__DBGetCSRF = () => getCookie('passport_csrf_token') || getCookie('passport_csrf_token_default') || '';

          window.__DBFetchJSON = async (url, method, bodyObj, extraHeaders) => {
            const headers = Object.assign({
              'Accept': 'application/json, text/plain, */*'
            }, extraHeaders || {});
            const csrf = window.__DBGetCSRF();
            if (csrf && url.includes('/passport/')) {
              headers['x-tt-passport-csrf-token'] = csrf;
            }
            const opts = {
              method: method || 'GET',
              credentials: 'include',
              headers
            };
            if (bodyObj !== null && bodyObj !== undefined && method !== 'GET') {
              headers['Content-Type'] = headers['Content-Type'] || 'application/json';
              opts.body = typeof bodyObj === 'string' ? bodyObj : JSON.stringify(bodyObj);
            }
            const resp = await fetch(url, opts);
            const text = await resp.text();
            try {
              return { status: resp.status, json: JSON.parse(text), raw: text };
            } catch (_) {
              return { status: resp.status, json: null, raw: text };
            }
          };

          window.__DBFetchJSONStr = async (url, method, bodyJsonStr, headersJsonStr) => {
            try {
              const bodyObj = bodyJsonStr ? JSON.parse(bodyJsonStr) : null;
              const extraHeaders = headersJsonStr ? JSON.parse(headersJsonStr) : {};
              const r = await window.__DBFetchJSON(url, method, bodyObj, extraHeaders);
              return JSON.stringify(r);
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

          function postMsg(payload) {
            try {
              window.webkit.messageHandlers.doubaoStream.postMessage(payload);
            } catch (_) {}
          }

          function extractTextFromEventData(eventType, rawData) {
            if (!rawData) return { delta: '', replaceAll: false, meta: null, err: null, fin: false };
            let obj = rawData;
            if (typeof obj === 'string') {
              try { obj = JSON.parse(obj); } catch (_) { return { delta: '', replaceAll: false, meta: null, err: null, fin: false }; }
            }

            if (eventType === 2003) {
              return { delta: '', replaceAll: false, meta: null, err: null, fin: true };
            }
            if (eventType === 2005) {
              const msg = (obj.error_detail && obj.error_detail.message) || obj.message || obj.msg || '豆包服务返回错误';
              const code = (obj.error_detail && obj.error_detail.code) || obj.code || -1;
              return { delta: '', replaceAll: false, meta: null, err: { code, message: String(msg) }, fin: false };
            }

            let meta = null;
            if (obj.conversation_id || obj.section_id || obj.message_id) {
              meta = {
                conversation_id: obj.conversation_id ? String(obj.conversation_id) : null,
                section_id: obj.section_id ? String(obj.section_id) : null,
                message_id: obj.message_id ? String(obj.message_id) : null
              };
            }

            // 1. 兼容 event_type === 2001 (CMPL) 标准消息包
            if (obj.message && typeof obj.message.content === 'string') {
              const ct = obj.message.content_type;
              // 仅提取主回答文本（跳过推荐问题 2002、搜索卡片 2007 等）
              if (ct === undefined || ct === 2001 || ct === 2008 || ct === 2011 || ct === 1 || ct === 10000) {
                try {
                  const inner = JSON.parse(obj.message.content);
                  if (typeof inner.text === 'string' && inner.text.length > 0) {
                    return { delta: inner.text, replaceAll: false, meta, err: null, fin: !!obj.is_finish };
                  }
                  if (inner.text_block && typeof inner.text_block.text === 'string') {
                    return { delta: inner.text_block.text, replaceAll: false, meta, err: null, fin: !!obj.is_finish };
                  }
                } catch (_) {
                  if (obj.message.content.length > 0 && !obj.message.content.startsWith('{')) {
                    return { delta: obj.message.content, replaceAll: false, meta, err: null, fin: !!obj.is_finish };
                  }
                }
              }
            }

            // 2. 兼容 event_type === 2022 (BLOCKLIST) 或 patch_op
            if (Array.isArray(obj.blocks)) {
              let piece = '';
              for (const b of obj.blocks) {
                if (!b) continue;
                let c = b.content;
                if (typeof c === 'string') {
                  try { c = JSON.parse(c); } catch (_) {}
                }
                if (c && typeof c.text === 'string') piece += c.text;
                else if (c && c.text_block && typeof c.text_block.text === 'string') piece += c.text_block.text;
              }
              if (piece) {
                return { delta: piece, replaceAll: false, meta, err: null, fin: false };
              }
            }

            if (Array.isArray(obj.patch_op)) {
              let piece = '';
              for (const op of obj.patch_op) {
                const pv = op && op.patch_value;
                if (!pv) continue;
                if (Array.isArray(pv.content_block)) {
                  for (const blk of pv.content_block) {
                    if (blk && blk.content && blk.content.text_block && typeof blk.content.text_block.text === 'string') {
                      piece += blk.content.text_block.text;
                    }
                  }
                }
              }
              if (piece) {
                return { delta: piece, replaceAll: false, meta, err: null, fin: false };
              }
            }

            return { delta: '', replaceAll: false, meta, err: null, fin: !!obj.is_finish };
          }

          window.__DBStartStream = async (reqId, promptText, conversationId, sectionId) => {
            window.__DBAbortStream(reqId);
            const ctrl = new AbortController();
            window.__DBStreamControllers[reqId] = ctrl;

            try {
              const localMsgId = (crypto && crypto.randomUUID) ? crypto.randomUUID() : ('lm_' + Date.now() + '_' + Math.random().toString(16).slice(2));
              const hasConv = !!(conversationId && conversationId !== '0');
              const localConvId = hasConv ? conversationId : ('local_' + Date.now() + Math.floor(Math.random() * 10000));

              const params = new URLSearchParams({
                aid: '497858',
                device_platform: 'web',
                language: 'zh',
                pkg_type: 'release_version',
                real_aid: '497858',
                region: 'CN',
                samantha_web: '1',
                sys_region: 'CN',
                'use-olympus-account': '1',
                version_code: '20800'
              });

              const body = {
                messages: [
                  {
                    content: JSON.stringify({ text: promptText }),
                    content_type: 2001,
                    attachments: [],
                    references: []
                  }
                ],
                completion_option: {
                  is_regen: false,
                  with_suggest: false,
                  need_create_conversation: !hasConv,
                  launch_stage: 1,
                  is_replace: false,
                  is_delete: false,
                  message_from: 0,
                  event_id: '0'
                },
                conversation_id: hasConv ? conversationId : '0',
                local_conversation_id: localConvId,
                local_message_id: localMsgId
              };
              if (hasConv && sectionId && sectionId !== '0') {
                body.section_id = sectionId;
              }

              const resp = await fetch('https://www.doubao.com/samantha/chat/completion?' + params.toString(), {
                method: 'POST',
                credentials: 'include',
                signal: ctrl.signal,
                headers: {
                  'Content-Type': 'application/json',
                  'Accept': 'text/event-stream',
                  'Agw-Js-Conv': 'str'
                },
                body: JSON.stringify(body)
              });

              const ctype = (resp.headers.get('content-type') || '').toLowerCase();
              if (!resp.ok || ctype.includes('application/json')) {
                const txt = await resp.text();
                let code = resp.status;
                let msg = txt.slice(0, 200);
                try {
                  const j = JSON.parse(txt);
                  code = j.code || (j.error && j.error.code) || code;
                  msg = j.msg || j.message || (j.error && j.error.message) || msg;
                } catch (_) {}
                postMsg({ type: 'error', reqId, code, message: String(msg) });
                delete window.__DBStreamControllers[reqId];
                return;
              }

              const reader = resp.body.getReader();
              const decoder = new TextDecoder('utf-8');
              let buffer = '';
              let gotAnyText = false;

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
                    const et = frame.event_type;
                    const ed = frame.event_data;
                    const parsed = extractTextFromEventData(et, ed);
                    if (parsed.meta) {
                      postMsg({
                        type: 'meta',
                        reqId,
                        conversationId: parsed.meta.conversation_id || '',
                        sectionId: parsed.meta.section_id || '',
                        messageId: parsed.meta.message_id || ''
                      });
                    }
                    if (parsed.err) {
                      postMsg({ type: 'error', reqId, code: parsed.err.code, message: parsed.err.message });
                      delete window.__DBStreamControllers[reqId];
                      return;
                    }
                    if (parsed.delta) {
                      gotAnyText = true;
                      postMsg({ type: 'delta', reqId, text: parsed.delta });
                    }
                    if (parsed.fin && et === 2003) {
                      postMsg({ type: 'done', reqId });
                      delete window.__DBStreamControllers[reqId];
                      return;
                    }
                  } catch (_) {}
                }
              }

              if (!gotAnyText) {
                postMsg({ type: 'error', reqId, code: -2, message: '未收到回复内容，请检查豆包登录状态后重试' });
              } else {
                postMsg({ type: 'done', reqId });
              }
            } catch (e) {
              if (e && e.name === 'AbortError') return;
              postMsg({ type: 'error', reqId, code: -1, message: String((e && e.message) || e) });
            } finally {
              delete window.__DBStreamControllers[reqId];
            }
          };

          // ── 原版豆包神经网络语音朗读 (wss://ws-samantha.doubao.com/samantha/audio/tts) ──
          window.__DBTTSMap = window.__DBTTSMap || {};

          function uint8ToBase64(bytes) {
            let binary = '';
            const chunk = 0x8000;
            for (let i = 0; i < bytes.length; i += chunk) {
              binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
            }
            return btoa(binary);
          }

          window.__DBStopTTS = (reqId) => {
            const ws = window.__DBTTSMap[reqId];
            if (ws) {
              try { ws.close(); } catch (_) {}
              delete window.__DBTTSMap[reqId];
            }
          };

          window.__DBStartTTS = (reqId, text, speakerId) => {
            window.__DBStopTTS(reqId);
            const cleanText = String(text || '').trim();
            if (!cleanText) {
              postMsg({ type: 'tts_error', reqId, message: '空文本' });
              return;
            }
            const params = new URLSearchParams({
              speaker: speakerId || 'zh_female_taozi_conversation_v4_wvae_bigtts',
              format: 'aac',
              speech_rate: '0',
              pitch: '0',
              aid: '497858',
              device_platform: 'web',
              language: 'zh',
              version_code: '20800',
              samantha_web: '1',
              'use-olympus-account': '1',
              region: 'CN',
              sys_region: 'CN'
            });
            const wsUrl = 'wss://ws-samantha.doubao.com/samantha/audio/tts?' + params.toString();
            let ws;
            try {
              ws = new WebSocket(wsUrl);
            } catch (e) {
              postMsg({ type: 'tts_error', reqId, message: String((e && e.message) || e) });
              return;
            }
            ws.binaryType = 'arraybuffer';
            window.__DBTTSMap[reqId] = ws;

            let sentenceChunks = [];
            let sentAny = false;
            let finished = false;

            function flushSentence() {
              if (!sentenceChunks.length) return;
              let total = 0;
              for (const c of sentenceChunks) total += c.length;
              const merged = new Uint8Array(total);
              let off = 0;
              for (const c of sentenceChunks) {
                merged.set(c, off);
                off += c.length;
              }
              sentenceChunks = [];
              if (merged.length > 0) {
                sentAny = true;
                postMsg({ type: 'tts_chunk', reqId, base64: uint8ToBase64(merged) });
              }
            }

            ws.onopen = () => {
              try {
                ws.send(JSON.stringify({ event: 'text', text: cleanText }));
                ws.send(JSON.stringify({ event: 'finish' }));
              } catch (e) {
                if (!finished) {
                  finished = true;
                  postMsg({ type: 'tts_error', reqId, message: String((e && e.message) || e) });
                }
              }
            };

            ws.onmessage = (ev) => {
              if (finished) return;
              if (typeof ev.data === 'string') {
                try {
                  const obj = JSON.parse(ev.data);
                  if (obj.event === 'sentence_end') {
                    flushSentence();
                  } else if (obj.event === 'finish') {
                    flushSentence();
                    finished = true;
                    delete window.__DBTTSMap[reqId];
                    try { ws.close(); } catch (_) {}
                    postMsg({ type: 'tts_done', reqId });
                  } else if (obj.code && obj.code !== 0 && obj.message) {
                    finished = true;
                    delete window.__DBTTSMap[reqId];
                    try { ws.close(); } catch (_) {}
                    postMsg({ type: 'tts_error', reqId, message: String(obj.message) });
                  }
                } catch (_) {}
              } else if (ev.data instanceof ArrayBuffer) {
                sentenceChunks.push(new Uint8Array(ev.data));
              }
            };

            ws.onerror = () => {
              if (!finished) {
                finished = true;
                delete window.__DBTTSMap[reqId];
                postMsg({ type: 'tts_error', reqId, message: '豆包语音连接失败' });
              }
            };

            ws.onclose = () => {
              delete window.__DBTTSMap[reqId];
              if (!finished) {
                flushSentence();
                finished = true;
                if (sentAny) {
                  postMsg({ type: 'tts_done', reqId });
                } else {
                  postMsg({ type: 'tts_error', reqId, message: '语音连接提前关闭' });
                }
              }
            };
          };

          return true;
        })();
        """#

    // MARK: - 通用 JS 异步求值（以 JSON 字符串跨越 WebKit 边界，避免 WKWebView 桥接任意 Dictionary 抛 Unsupported type 错误）
    private func callFetchJSON(
        url: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        extraHeaders: [String: String]? = nil
    ) async -> [String: Any]? {
        await waitUntilReady()
        await ensureBridgeHelpersInstalled()

        let bodyStr: String
        if let body, let d = try? JSONSerialization.data(withJSONObject: body), let s = String(data: d, encoding: .utf8) {
            bodyStr = s
        } else {
            bodyStr = ""
        }
        let headerStr: String
        if let extraHeaders, let d = try? JSONSerialization.data(withJSONObject: extraHeaders), let s = String(data: d, encoding: .utf8) {
            headerStr = s
        } else {
            headerStr = "{}"
        }

        let args: [String: Any] = [
            "url": url,
            "method": method,
            "bodyStr": bodyStr,
            "headerStr": headerStr
        ]

        let js = """
        return await window.__DBFetchJSONStr(url, method, bodyStr, headerStr);
        """

        do {
            let result = try await webView.callAsyncJavaScript(js, arguments: args, in: nil, contentWorld: .page)
            guard let jsonStr = result as? String,
                  let data = jsonStr.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            return obj
        } catch {
            onLog?("接口调用失败(\(url))：\(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - 1. 账号信息查询
    func fetchAccountInfo() async -> DoubaoUserProfile {
        let url = "https://www.doubao.com/passport/account/info/v2/?aid=497858&account_sdk_source=web&device_platform=web&language=zh&sdk_version=2.2.11-doubao.0"
        guard let res = await callFetchJSON(url: url, method: "GET"),
              let json = res["json"] as? [String: Any],
              let data = json["data"] as? [String: Any] else {
            return DoubaoUserProfile()
        }

        let uid = (data["user_id_str"] as? String) ?? (data["user_id"].map { "\($0)" } ?? "")
        guard !uid.isEmpty, uid != "0" else {
            return DoubaoUserProfile()
        }
        let name = (data["name"] as? String) ?? (data["screen_name"] as? String) ?? "豆包用户"
        let avatar = (data["avatar_url"] as? String) ?? ""
        return DoubaoUserProfile(userId: uid, nickname: name, avatarURL: avatar)
    }

    // MARK: - 2. 原生二维码扫码登录（无网页壳）
    func startQRLogin(
        onState: @escaping @MainActor (QRLoginState) -> Void,
        onLoggedIn: @escaping @MainActor (DoubaoUserProfile) -> Void
    ) {
        stopQRLogin()
        onState(.loading)

        qrPollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.waitUntilReady()

            let qrURL = "https://www.doubao.com/passport/web/get_qrcode/?aid=497858&account_sdk_source=web&language=zh&next=https%3A%2F%2Fwww.doubao.com%2Fchat%2F"
            let qrRes = await self.callFetchJSON(url: qrURL, method: "GET")
            guard let res = qrRes,
                  let json = res["json"] as? [String: Any],
                  let data = json["data"] as? [String: Any],
                  let errCode = data["error_code"] as? Int, errCode == 0,
                  let token = data["token"] as? String,
                  let qrcode = data["qrcode"] as? String else {
                let desc = ((qrRes?["json"] as? [String: Any])?["data"] as? [String: Any])?["description"] as? String ?? "获取登录二维码失败"
                onState(.failed(desc))
                return
            }

            self.onLog?("已获取豆包登录二维码，等待手机扫码...")
            onState(.ready(token: token, imageBase64: qrcode))

            // 轮询扫码结果（最长 120 秒）
            for _ in 0..<80 {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if Task.isCancelled { return }

                let checkURL = "https://www.doubao.com/passport/web/check_qrconnect/?aid=497858&account_sdk_source=web&language=zh&next=https%3A%2F%2Fwww.doubao.com%2Fchat%2F&token=\(token)"
                guard let pollRes = await self.callFetchJSON(url: checkURL, method: "GET"),
                      let pollJson = pollRes["json"] as? [String: Any],
                      let pollData = pollJson["data"] as? [String: Any] else {
                    continue
                }

                let pErr = pollData["error_code"] as? Int ?? 0
                if pErr != 0 {
                    if pErr == 2035 || pErr == 1105 {
                        let desc = pollData["description"] as? String ?? "触发风控校验(\(pErr))"
                        onState(.failed("\(desc)，请点下方「验证登录」"))
                        return
                    }
                    continue
                }

                let status = (pollData["status"] as? String ?? "").lowercased()
                switch status {
                case "scanned":
                    onState(.scanned)
                case "confirmed", "login":
                    onState(.confirmed)
                    self.onLog?("扫码已确认，正在建立豆包登录态...")

                    // 1. 直接让后台 WebView 导航跟随 redirect_url（原生完整执行 302 SSO 跳转与 Set-Cookie，避免跨子域 CORS 拦截）
                    if let redirect = pollData["redirect_url"] as? String,
                       !redirect.isEmpty,
                       let redirectURL = URL(string: redirect) {
                        await self.navigateAndWait(url: redirectURL, timeoutSeconds: 8.0)
                    }

                    // 2. 若当前未停留在 www.doubao.com，则导航回主域并等待页面和桥接脚本完全就绪
                    if !(self.webView.url?.host?.contains("www.doubao.com") ?? false),
                       let chatURL = URL(string: "https://www.doubao.com/chat/") {
                        await self.navigateAndWait(url: chatURL, timeoutSeconds: 8.0)
                    }

                    // 3. 轮询获取账号信息（最多重试 8 次，彻底消除 Cookie 落盘与页面重载竞态）
                    for attempt in 1...8 {
                        if Task.isCancelled { return }
                        let profile = await self.fetchAccountInfo()
                        if profile.isLoggedIn {
                            self.onLog?("豆包登录成功：\(profile.nickname)")
                            onLoggedIn(profile)
                            return
                        }
                        if attempt == 3, let chatURL = URL(string: "https://www.doubao.com/chat/") {
                            await self.navigateAndWait(url: chatURL, timeoutSeconds: 8.0)
                        } else {
                            try? await Task.sleep(nanoseconds: 750_000_000)
                        }
                    }

                    onState(.failed("登录态同步超时，请关闭弹窗或点刷新查看账号状态"))
                    return
                case "expired":
                    onState(.expired("二维码已过期，请点击刷新"))
                    return
                case "refused":
                    onState(.expired("手机端已取消登录，请重新扫码"))
                    return
                default:
                    break
                }
            }
            onState(.expired("二维码已超时，请点击刷新"))
        }
    }

    func stopQRLogin() {
        qrPollTask?.cancel()
        qrPollTask = nil
    }

    func logout() async {
        _ = await callFetchJSON(
            url: "https://www.doubao.com/passport/web/logout/?aid=497858&account_sdk_source=web",
            method: "GET"
        )
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies()
        for cookie in cookies where cookie.domain.contains("doubao.com") {
            await store.deleteCookie(cookie)
        }
        onLog?("已退出豆包账号并清理本地会话")
        bootstrap()
    }

    /// 兜底：仅当风控触发滑块验证码时，允许用户手动点击打开验证窗完成验证，完成后自动隐藏。
    func openVerifyFallbackWindow(onDone: @escaping @MainActor (DoubaoUserProfile) -> Void) {
        if let existing = fallbackWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "豆包安全验证"
        win.center()
        win.isReleasedWhenClosed = false

        let container = NSView(frame: win.contentLayoutRect)
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
        win.contentView = container

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.fallbackWindow = win

        // 轮询登录成功后自动收回后台
        Task { @MainActor [weak self] in
            guard let self else { return }
            for _ in 0..<90 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if !(self.fallbackWindow?.isVisible ?? false) { break }
                let p = await self.fetchAccountInfo()
                if p.isLoggedIn {
                    self.reattachWebViewToHiddenWindow()
                    onDone(p)
                    return
                }
            }
            self.reattachWebViewToHiddenWindow()
        }
    }

    private func reattachWebViewToHiddenWindow() {
        fallbackWindow?.orderOut(nil)
        fallbackWindow = nil
        if let hidden = hiddenWindow {
            webView.removeFromSuperview()
            webView.frame = hidden.contentLayoutRect
            hidden.contentView = webView
            hidden.orderBack(nil)
        }
    }

    private static let doubaoPCQuery = "aid=582478&device_platform=web&language=zh&pc_version=2.38.20&pkg_type=release_version&real_aid=582478&region=CN&samantha_web=1&sys_region=CN&use-olympus-account=1&version_code=20800"
    private static let doubaoWebQuery = "aid=497858&device_platform=web&language=zh&pc_version=2.38.20&pkg_type=release_version&real_aid=497858&region=CN&samantha_web=1&sys_region=CN&use-olympus-account=1&version_code=20800"

    // MARK: - 3. 每日签到与额度查询（对齐豆包桌面端 doubao_pc aid=582478 协议）
    func fetchCreditSummary() async -> (creditText: String, checkedIn: Bool?) {
        let creditURL = "https://www.doubao.com/commerce/benefit_supply/credit/get_credit_num_optional_tasks?\(Self.doubaoPCQuery)"
        guard let res = await callFetchJSON(url: creditURL, method: "POST", body: ["need_tasks": true]),
              let json = res["json"] as? [String: Any],
              let data = json["data"] as? [String: Any] else {
            return ("—", nil)
        }

        var creditText = "—"
        if let creditInfo = data["credit_info"] as? [String: Any] {
            if let total = creditInfo["total_credit"] ?? creditInfo["remain_credit"] ?? creditInfo["credit_num"] ?? creditInfo["available_credit"] {
                creditText = "\(total)"
            }
        }

        var checkedIn: Bool? = nil
        if let tasks = data["optional_tasks"] as? [[String: Any]] {
            for t in tasks {
                let code = (t["task_key"] as? String ?? "") + (t["title"] as? String ?? "")
                if code.contains("checkin") || code.contains("签到") {
                    if let status = t["status"] as? Int {
                        checkedIn = (status == 2 || status == 3)
                    }
                }
            }
        }
        return (creditText, checkedIn)
    }

    private func discoverCampaignGroupCode() async -> (groupCode: String, alreadyCheckedIn: Bool) {
        var groupCode = ""
        var alreadyDone = false

        let launchURL = "https://www.doubao.com/alice/user/launch?\(Self.doubaoPCQuery)"
        if let res = await callFetchJSON(url: launchURL, method: "POST", body: [:]),
           let json = res["json"] as? [String: Any],
           let data = json["data"] as? [String: Any] {
            let basic = data["basic"] as? [String: Any]
            let containers: [[String: Any]?] = [
                basic?["ug_campaign_info"] as? [String: Any],
                data["ug_campaign_info"] as? [String: Any],
                basic?["activity_entry"] as? [String: Any],
                data["activity_entry"] as? [String: Any]
            ]
            for c in containers {
                if let code = (c?["campaign_group_code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
                    groupCode = code
                    break
                }
            }
        }

        let landingURL = "https://www.doubao.com/alice/ug/campaign/landing/get?\(Self.doubaoPCQuery)"
        if let res = await callFetchJSON(url: landingURL, method: "POST", body: [:]),
           let json = res["json"] as? [String: Any],
           let data = json["data"] as? [String: Any] {
            let chosenType = (data["chosen_type"] as? Int) ?? 0
            onLog?("签到活动探测：chosen_type=\(chosenType), group=\(groupCode)")
            if chosenType == 2 {
                alreadyDone = true
            }
            if groupCode.isEmpty,
               let ep = data["extra_params"] as? [String: Any],
               let code = (ep["campaign_group_code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
                groupCode = code
            }
        }

        return (groupCode, alreadyDone)
    }

    func performDailyCheckIn() async -> DoubaoCheckInResult {
        let discovered = await discoverCampaignGroupCode()
        if discovered.alreadyCheckedIn {
            return DoubaoCheckInResult(success: true, alreadyCheckedIn: true, message: "今日已完成签到 ✓", rewardText: nil)
        }

        // 按官方 s2-ug-sidebar-landing-popup (bYR.is) 协议构造：scene = campaignGroupCode（或省略）
        var payloads: [[String: Any]] = []
        if !discovered.groupCode.isEmpty {
            payloads.append(["scene": discovered.groupCode])
        }
        payloads.append([:])
        for known in ["pc_incentive_task_mvp_v3", "pc_incentive_task_mvp_v2", "pc_incentive_task_mvp_v1"] {
            if known != discovered.groupCode {
                payloads.append(["scene": known])
            }
        }

        var lastMsg = ""
        for query in [Self.doubaoPCQuery, Self.doubaoWebQuery] {
            let checkInURL = "https://www.doubao.com/alice/ug/campaign/landing/checkin?\(query)"
            for body in payloads {
                guard let res = await callFetchJSON(url: checkInURL, method: "POST", body: body),
                      let json = res["json"] as? [String: Any] else {
                    continue
                }

                let code = (json["code"] as? Int) ?? (json["status_code"] as? Int) ?? -1
                let msg = (json["msg"] as? String) ?? (json["message"] as? String) ?? ""
                let data = json["data"] as? [String: Any]
                let checkedIn = (data?["checked_in"] as? Bool) ?? false
                let days = (data?["continuous_days"] as? Int) ?? 0
                onLog?("签到接口返回：code=\(code) checked_in=\(checkedIn) days=\(days) msg=\(msg)")
                if !msg.isEmpty { lastMsg = msg }

                if code == 710012001 || msg.contains("登录") {
                    return DoubaoCheckInResult(success: false, alreadyCheckedIn: false, message: "请先登录豆包账号", rewardText: nil)
                }

                if (code == 0 || code == 200) && (checkedIn || data != nil) {
                    let amount = data?["reward_amount"] ?? data?["amount"] ?? data?["credit"]
                    let rewardStr = amount.map { "+\($0) 额度" }
                    let successText = days > 0 ? "签到成功 ✓（已连续 \(days) 天）" : (rewardStr != nil ? "签到成功，获得 \(rewardStr!)" : "今日签到成功 ✓")
                    return DoubaoCheckInResult(
                        success: true,
                        alreadyCheckedIn: false,
                        message: successText,
                        rewardText: rewardStr
                    )
                }

                if msg.contains("已签到") || msg.contains("重复") || msg.lowercased().contains("already") {
                    return DoubaoCheckInResult(
                        success: true,
                        alreadyCheckedIn: true,
                        message: "今日已完成签到 ✓",
                        rewardText: nil
                    )
                }
            }
        }

        // 兜底检查 V3 激励任务列表并尝试领取可领签到奖励
        let v3Group = discovered.groupCode.isEmpty ? "pc_incentive_task_mvp_v3" : discovered.groupCode
        let v3URL = "https://www.doubao.com/alice/ug/campaign/v3/detail/?\(Self.doubaoPCQuery)"
        if let v3Res = await callFetchJSON(url: v3URL, method: "POST", body: ["campaign_group_code": v3Group]),
           let v3Json = v3Res["json"] as? [String: Any],
           let v3Data = v3Json["data"] as? [String: Any],
           let tasks = v3Data["tasks"] as? [[String: Any]] {
            for item in tasks {
                let title = (item["title"] as? String) ?? ""
                let itemCode = (item["campaign_code"] as? String) ?? (item["campaign_item_code"] as? String) ?? ""
                let taskId = (item["task_id"] as? String) ?? ""
                if title.contains("签到") || itemCode.lowercased().contains("checkin") || itemCode.lowercased().contains("signin") {
                    let claimURL = "https://www.doubao.com/alice/ug/campaign/item/reward/claim/?\(Self.doubaoPCQuery)"
                    let claimBody: [String: Any] = [
                        "task_id": taskId,
                        "campaign_group_code": v3Group,
                        "campaign_item_code": itemCode
                    ]
                    if let claimRes = await callFetchJSON(url: claimURL, method: "POST", body: claimBody),
                       let claimJson = claimRes["json"] as? [String: Any] {
                        let cCode = (claimJson["code"] as? Int) ?? -1
                        let cMsg = (claimJson["msg"] as? String) ?? ""
                        if cCode == 0 {
                            return DoubaoCheckInResult(success: true, alreadyCheckedIn: false, message: "每日签到奖励领取成功 ✓", rewardText: nil)
                        } else if cMsg.contains("已") {
                            return DoubaoCheckInResult(success: true, alreadyCheckedIn: true, message: "今日已完成签到 ✓", rewardText: nil)
                        }
                    }
                }
            }
        }

        let cleanErr = (lastMsg.isEmpty || lastMsg == "系统错误") ? "当前账号暂未命中签到活动（或需在豆包桌面端触发一次）" : lastMsg
        return DoubaoCheckInResult(success: false, alreadyCheckedIn: false, message: cleanErr, rewardText: nil)
    }

    // MARK: - 4. 快速翻译与 SSE 流式问答（供图一原生结果小窗使用）
    func quickTranslate(text: String, targetLangCode: Int = 1) async -> (text: String?, error: String?) {
        let url = "https://www.doubao.com/samantha/plugin/translate?aid=582478&version_code=20800&device_platform=web&language=zh"
        let body: [String: Any] = [
            "raw_text": text,
            "target_lang": targetLangCode,
            "source_lang": 0
        ]
        guard let res = await callFetchJSON(url: url, method: "POST", body: body),
              let json = res["json"] as? [String: Any] else {
            return (nil, "网络请求失败")
        }
        let code = (json["code"] as? Int) ?? -1
        if code == 0, let data = json["data"] as? [String: Any] {
            if let translated = (data["translated_text"] as? String) ?? (data["target_text"] as? String) ?? (data["result"] as? String) {
                return (translated, nil)
            }
        }
        let msg = (json["msg"] as? String) ?? (json["message"] as? String) ?? "翻译接口返回错误(\(code))"
        return (nil, msg)
    }

    func startStreamCompletion(
        requestId: String,
        prompt: String,
        conversationId: String?,
        sectionId: String?,
        callbacks: DoubaoStreamCallbacks
    ) {
        activeStreams[requestId] = callbacks
        streamBuffers[requestId] = ""

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.waitUntilReady()
            await self.ensureBridgeHelpersInstalled()

            let args: [String: Any] = [
                "reqId": requestId,
                "promptText": prompt,
                "conversationId": conversationId ?? "0",
                "sectionId": sectionId ?? "0"
            ]
            let js = "window.__DBStartStream(reqId, promptText, conversationId, sectionId);"
            do {
                _ = try await self.webView.callAsyncJavaScript(js, arguments: args, in: nil, contentWorld: .page)
            } catch {
                if let cb = self.activeStreams.removeValue(forKey: requestId) {
                    self.streamBuffers.removeValue(forKey: requestId)
                    cb.onError(-1, "启动流式请求失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func abortStream(requestId: String) {
        activeStreams.removeValue(forKey: requestId)
        streamBuffers.removeValue(forKey: requestId)
        let escaped = requestId.replacingOccurrences(of: "'", with: "")
        webView.evaluateJavaScript("window.__DBAbortStream && window.__DBAbortStream('\(escaped)');", completionHandler: nil)
    }

    // MARK: - 5. 原版豆包神经网络 TTS（温柔桃子）
    func startTTS(
        requestId: String,
        text: String,
        speakerId: String = "zh_female_taozi_conversation_v4_wvae_bigtts",
        callbacks: DoubaoTTSCallbacks
    ) {
        activeTTS[requestId] = callbacks
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.waitUntilReady()
            await self.ensureBridgeHelpersInstalled()

            let args: [String: Any] = [
                "reqId": requestId,
                "text": text,
                "speakerId": speakerId
            ]
            let js = "window.__DBStartTTS(reqId, text, speakerId);"
            do {
                _ = try await self.webView.callAsyncJavaScript(js, arguments: args, in: nil, contentWorld: .page)
            } catch {
                if let cb = self.activeTTS.removeValue(forKey: requestId) {
                    cb.onError("启动豆包朗读失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func stopTTS(requestId: String) {
        activeTTS.removeValue(forKey: requestId)
        let escaped = requestId.replacingOccurrences(of: "'", with: "")
        webView.evaluateJavaScript("window.__DBStopTTS && window.__DBStopTTS('\(escaped)');", completionHandler: nil)
    }

    // MARK: - WKScriptMessageHandler (接收流式分片与神经网络音频分片)
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "doubaoStream",
              let dict = message.body as? [String: Any],
              let type = dict["type"] as? String,
              let reqId = dict["reqId"] as? String else {
            return
        }

        // 神经网络语音事件
        if type == "tts_chunk" || type == "tts_done" || type == "tts_error" {
            guard let cb = activeTTS[reqId] else { return }
            switch type {
            case "tts_chunk":
                if let b64 = dict["base64"] as? String, let data = Data(base64Encoded: b64), !data.isEmpty {
                    cb.onAudioChunk(data)
                }
            case "tts_done":
                activeTTS.removeValue(forKey: reqId)
                cb.onFinish()
            case "tts_error":
                let msg = (dict["message"] as? String) ?? "豆包语音异常"
                activeTTS.removeValue(forKey: reqId)
                cb.onError(msg)
            default:
                break
            }
            return
        }

        guard let cb = activeStreams[reqId] else { return }

        switch type {
        case "meta":
            let cid = dict["conversationId"] as? String
            let sid = dict["sectionId"] as? String
            let mid = dict["messageId"] as? String
            cb.onMeta(
                (cid?.isEmpty == false) ? cid : nil,
                (sid?.isEmpty == false) ? sid : nil,
                (mid?.isEmpty == false) ? mid : nil
            )
        case "delta":
            if let text = dict["text"] as? String, !text.isEmpty {
                streamBuffers[reqId, default: ""] += text
                cb.onDelta(text)
            }
        case "done":
            let full = streamBuffers.removeValue(forKey: reqId) ?? ""
            activeStreams.removeValue(forKey: reqId)
            cb.onComplete(full)
        case "error":
            let code = (dict["code"] as? Int) ?? -1
            let msg = (dict["message"] as? String) ?? "未知错误"
            streamBuffers.removeValue(forKey: reqId)
            activeStreams.removeValue(forKey: reqId)
            cb.onError(code, msg)
        default:
            break
        }
    }
}
