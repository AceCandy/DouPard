package main

import (
	"fmt"
	"log"
	"os"
	"strings"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
)

var appQuitting bool

type App struct {
	store   *Store
	bridge  *DoubaoBridge
	monitor *WinSelectionMonitor
	tray    *mygo.Tray

	settingsWin *mygo.Window
	toolbarWin  *mygo.Window
	resultWin   *mygo.Window

	activeTab settingsTab

	// 扫码弹窗状态
	showQRSheet bool
	qrState     QRUpdate
	qrImg       ui.ImageSource

	// 自定义技能编辑弹窗状态
	showSkillEditor bool
	editSkillID     string
	editSkillName   string
	editSkillIcon   string
	editSkillPrompt string

	// 浮条 & 结果小窗状态
	toolbar ToolbarState
	result  ResultState

	didAutoCheckIn bool
}

func main() {
	mygo.App.SetName("DouPard")
	mygo.App.SetVersion("4.2.3")

	if !mygo.App.RequestSingleInstanceLock() {
		return
	}

	app := &App{
		store:   newStore(),
		bridge:  NewDoubaoBridge(),
		monitor: NewWinSelectionMonitor(),
	}

	// 绑定 Go 回调服务给后台隐藏 WebView2（接收 SSE 流式分片和原版 TTS 状态）
	mygo.Bind(&BridgeSink{bridge: app.bridge})

	mygo.App.OnWindowAllClosed(func() {
		// 保持托盘常驻，不随窗口关闭退出
	})
	mygo.App.OnBeforeQuit(func(*mygo.QuitEvent) {
		appQuitting = true
		app.monitor.Stop()
		app.bridge.StopQRLogin()
		app.bridge.StopSpeak()
	})
	mygo.App.OnSecondInstance(func(args []string, _ string) {
		app.showSettings(tabSelection)
	})

	mygo.App.WhenReady(func() {
		initIcons()
		app.setupTray()
		app.createSettingsWindow()
		app.wireBridgeAndMonitor()

		// 默认展示设置窗；若是开机静默自启则留在托盘
		if !mygo.App.WasOpenedAtLogin() && !hasFlag("--minimized") {
			app.settingsWin.Show()
			app.settingsWin.Focus()
		}

		app.bridge.Start()
		app.monitor.Start()
		app.store.Log("斗豹划词 (DouPard · MyGo) 已启动")
	})

	if err := mygo.App.Run(); err != nil {
		log.Fatal(err)
	}
}

func hasFlag(flag string) bool {
	for _, arg := range os.Args[1:] {
		if strings.EqualFold(arg, flag) {
			return true
		}
	}
	return false
}

func (a *App) createSettingsWindow() {
	a.settingsWin = mygo.NewWindow(mygo.WindowOptions{
		Title:          "斗豹划词",
		TitleBarStyle:  mygo.TitleBarHidden,
		TitleBarHeight: 36,
		Width:          760,
		Height:         600,
		MinWidth:       700,
		MinHeight:      540,
		Hidden:         true,
		Content:        ui.View(a.renderSettings),
	})
	a.settingsWin.SetIcon(appIconPNG)
	a.settingsWin.OnClose(func(e *mygo.CloseEvent) {
		if !appQuitting {
			e.PreventDefault()
			a.settingsWin.Hide()
		}
	})
}

func (a *App) showSettings(tab settingsTab) {
	if a.settingsWin == nil {
		return
	}
	a.settingsWin.Update(func() {
		a.activeTab = tab
	})
	a.settingsWin.Show()
	a.settingsWin.Restore()
	a.settingsWin.Focus()
}

func (a *App) setupTray() {
	tray, err := mygo.NewTray(mygo.TrayOptions{
		ID:      "doupard-main",
		Icon:    trayIconPNG,
		ToolTip: "斗豹划词 (DouPard)",
		Menu:    a.buildTrayMenu(),
	})
	if err != nil {
		a.store.Log("托盘创建失败：" + err.Error())
		return
	}
	tray.OnClick(func() {
		a.showSettings(tabSelection)
	})
	a.tray = tray
}

func (a *App) buildTrayMenu() *mygo.Menu {
	accLine := "未登录豆包"
	if a.store.Profile.LoggedIn() {
		st := "未签到"
		if a.store.CheckedIn {
			st = "已签到"
		}
		accLine = a.store.Profile.Nickname + " · " + st
	}

	toggleLabel := "启用 AI 划词"
	if a.store.Enabled {
		toggleLabel = "暂停 AI 划词"
	}

	items := []*mygo.MenuItem{
		{Label: accLine, Disabled: true},
		mygo.Separator(),
		{Label: toggleLabel, Click: func(*mygo.MenuItem, *mygo.Window) {
			a.settingsWin.Update(func() {
				a.store.Enabled = !a.store.Enabled
				a.store.Save()
			})
			a.refreshTrayMenu()
		}},
	}

	if a.store.Profile.LoggedIn() {
		ciLabel := "每日签到"
		if a.store.CheckedIn {
			ciLabel = "重新检测签到"
		}
		items = append(items, &mygo.MenuItem{
			Label: ciLabel,
			Click: func(*mygo.MenuItem, *mygo.Window) {
				go a.performCheckIn(false)
			},
		})
	} else {
		items = append(items, &mygo.MenuItem{
			Label: "扫码登录...",
			Click: func(*mygo.MenuItem, *mygo.Window) {
				a.showSettings(tabAccount)
				a.openQRLogin()
			},
		})
	}

	items = append(items,
		mygo.Separator(),
		&mygo.MenuItem{
			Label: "打开设置...",
			Click: func(*mygo.MenuItem, *mygo.Window) {
				a.showSettings(tabSelection)
			},
		},
		&mygo.MenuItem{
			Label: "退出斗豹划词",
			Click: func(*mygo.MenuItem, *mygo.Window) {
				mygo.App.Quit()
			},
		},
	)

	return mygo.NewMenu(items)
}

func (a *App) refreshTrayMenu() {
	if a.tray != nil {
		a.tray.SetMenu(a.buildTrayMenu())
	}
}

func (a *App) wireBridgeAndMonitor() {
	a.bridge.OnLog = func(msg string) {
		a.store.Log(msg)
		if a.settingsWin != nil {
			a.settingsWin.Invalidate()
		}
	}
	a.bridge.OnReady = func() {
		a.settingsWin.Update(func() {
			a.store.EngineReady = true
		})
		go a.refreshAccount(true)
	}

	a.monitor.OnGlobalMouseDown = func(_, _ int) {
		// 使用 MyGo DIP 坐标判断点击是否落在浮条或未置顶小窗之外
		pt := mygo.Screen.CursorScreenPoint()
		if a.toolbarWin != nil && a.toolbarWin.IsVisible() {
			b := a.toolbarWin.Bounds()
			if !pointInRect(pt, b) {
				a.hideToolbar()
			}
		}
		if a.resultWin != nil && a.resultWin.IsVisible() && !a.result.isPinned {
			b := a.resultWin.Bounds()
			if !pointInRect(pt, b) {
				a.hideResultPopover()
			}
		}
	}

	a.monitor.OnSelection = func(ev SelectionEvent) {
		if !a.store.Enabled {
			return
		}
		if a.store.IsAppDisabled(ev.ProcessName) {
			return
		}
		text := ExtractSelectedText(a.store.AutoCopy)
		if strings.TrimSpace(text) == "" {
			return
		}
		a.store.Log(fmt.Sprintf("捕获划选内容（%d 字）", len([]rune(text))))
		a.showToolbar(ev, text)
	}
}

func pointInRect(p mygo.Point, r mygo.Rectangle) bool {
	return p.X >= r.X && p.X <= r.X+r.Width && p.Y >= r.Y && p.Y <= r.Y+r.Height
}

func (a *App) executeSkill(skill SelectionSkill, text string, dipX, dipY int, targetHwnd uintptr) {
	switch skill.Behavior {
	case BehaviorCopy:
		mygo.Clipboard.WriteText(text)
		a.store.Log(fmt.Sprintf("已复制 %d 字", len([]rune(text))))
	case BehaviorSpeak:
		a.speakText(text)
		a.store.Log(fmt.Sprintf("豆包朗读 %d 字", len([]rune(text))))
	default:
		a.presentResult(skill, text, dipX, dipY, targetHwnd)
	}
}

func (a *App) speakText(text string) {
	a.bridge.StartSpeak(text, func(playing bool) {
		if a.resultWin != nil {
			a.resultWin.Update(func() {
				a.result.isSpeaking = playing
			})
		}
	})
}

func (a *App) openQRLogin() {
	a.settingsWin.Update(func() {
		a.showQRSheet = true
		a.qrImg = nil
		a.qrState = QRUpdate{Kind: QRLoading}
	})
	a.startQRFlow()
}

func (a *App) closeQRLogin() {
	a.bridge.StopQRLogin()
	a.settingsWin.Update(func() {
		a.showQRSheet = false
	})
	go a.refreshAccount(true)
}

func (a *App) startQRFlow() {
	a.bridge.StartQRLogin(
		func(u QRUpdate) {
			var decoded ui.ImageSource
			if u.Kind == QRReady && u.ImageBase64 != "" {
				decoded = decodeBase64PNG(u.ImageBase64)
			}
			a.settingsWin.Update(func() {
				a.qrState = u
				if decoded != nil {
					a.qrImg = decoded
				}
			})
		},
		func(profile UserProfile) {
			a.settingsWin.Update(func() {
				a.store.Profile = profile
				a.showQRSheet = false
				a.qrState = QRUpdate{Kind: QRIdle}
			})
			a.refreshTrayMenu()
			go a.refreshAccount(true)
		},
	)
}

func (a *App) openVerifyFallback() {
	a.bridge.OpenVerifyFallback(func(profile UserProfile) {
		a.settingsWin.Update(func() {
			a.store.Profile = profile
		})
		a.refreshTrayMenu()
		go a.refreshAccount(true)
	})
}

func (a *App) refreshAccount(triggerAutoCheckIn bool) {
	profile := a.bridge.FetchAccountInfo()
	a.settingsWin.Update(func() {
		a.store.Profile = profile
	})
	a.refreshTrayMenu()

	if profile.LoggedIn() {
		credit, checked := a.bridge.FetchCreditSummary()
		a.settingsWin.Update(func() {
			a.store.CreditSummary = credit
			if checked != nil && *checked {
				a.store.MarkCheckedIn("今日已完成签到 ✓")
			}
		})
		a.refreshTrayMenu()

		if triggerAutoCheckIn && a.store.AutoCheckInOnLaunch && !a.store.CheckedIn && !a.didAutoCheckIn {
			a.didAutoCheckIn = true
			a.performCheckIn(true)
		}
	} else {
		a.settingsWin.Update(func() {
			a.store.CreditSummary = "—"
		})
	}
}

func (a *App) performCheckIn(silent bool) {
	if a.store.CheckingIn {
		return
	}
	if !a.store.Profile.LoggedIn() {
		if !silent {
			a.openQRLogin()
		}
		return
	}
	a.settingsWin.Update(func() {
		a.store.CheckingIn = true
	})

	res := a.bridge.PerformDailyCheckIn()
	a.settingsWin.Update(func() {
		a.store.CheckingIn = false
		if res.Success {
			a.store.MarkCheckedIn(res.Message)
			a.store.Log("豆包签到：" + res.Message)
		} else {
			a.store.CheckInMsg = res.Message
			a.store.Log("豆包签到提示：" + res.Message)
		}
	})
	a.refreshTrayMenu()

	if res.Success {
		if credit, _ := a.bridge.FetchCreditSummary(); credit != "—" {
			a.settingsWin.Update(func() {
				a.store.CreditSummary = credit
			})
		}
	}
}

func (a *App) logoutAccount() {
	a.bridge.Logout()
	a.settingsWin.Update(func() {
		a.store.Profile = UserProfile{}
		a.store.CreditSummary = "—"
		a.store.CheckedIn = false
		a.store.CheckInMsg = "未签到"
	})
	a.refreshTrayMenu()
}
