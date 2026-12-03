package main

import (
	"time"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
)

type ToolbarState struct {
	text        string
	processName string
	displayName string
	sourceHwnd  uintptr
	anchorX     int
	anchorY     int
	hideTimer   *time.Timer
}

func (a *App) ensureToolbarWindow() {
	if a.toolbarWin != nil {
		return
	}
	a.toolbarWin = mygo.NewWindow(mygo.WindowOptions{
		Title:         "DouPard Toolbar",
		Hidden:        true,
		Frameless:     true,
		Transparent:   true,
		AlwaysOnTop:   true,
		SkipTaskbar:   true,
		DisableResize: true,
		CornerRadius:  20,
		Width:         340,
		Height:        44,
		Content:       ui.View(a.renderToolbar),
	})
	a.toolbarWin.OnClose(func(e *mygo.CloseEvent) {
		if !appQuitting {
			e.PreventDefault()
			a.hideToolbar()
		}
	})
	mygo.RunOnMain(func() {
		MakeWindowNonActivating(a.toolbarWin.NativeHandle())
	})
}

func (a *App) showToolbar(ev SelectionEvent, text string) {
	a.ensureToolbarWindow()

	a.toolbarWin.Update(func() {
		a.toolbar.text = text
		a.toolbar.processName = ev.ProcessName
		a.toolbar.displayName = ev.DisplayName
		a.toolbar.sourceHwnd = ev.SourceHwnd
		a.toolbar.anchorX = ev.ScreenX
		a.toolbar.anchorY = ev.ScreenY
	})

	// 动态估算宽度（直观模式 vs 极简模式）
	primary := a.store.PrimaryToolbarSkills()
	w := 76
	if a.store.ToolbarAppearanceIndex == 0 {
		for _, sk := range primary {
			w += 34 + len([]rune(sk.Name))*13
		}
	} else {
		w += len(primary) * 34
	}
	if w < 160 {
		w = 160
	}
	h := 44

	// 使用 MyGo 屏幕 API 计算 DIP 位置并钳制到当前显示器工作区
	curPt := mygo.Screen.CursorScreenPoint()
	disp := mygo.Screen.DisplayNearestPoint(curPt)
	wa := disp.WorkArea

	x := curPt.X - w/2
	y := curPt.Y - h - 14
	if y < wa.Y+8 {
		y = curPt.Y + 20
	}
	if x < wa.X+8 {
		x = wa.X + 8
	}
	if x+w > wa.X+wa.Width-8 {
		x = wa.X + wa.Width - w - 8
	}
	if y+h > wa.Y+wa.Height-8 {
		y = wa.Y + wa.Height - h - 8
	}

	a.toolbarWin.SetBounds(mygo.Rectangle{X: x, Y: y, Width: w, Height: h})
	mygo.RunOnMain(func() {
		MakeWindowNonActivating(a.toolbarWin.NativeHandle())
	})
	a.toolbarWin.ShowInactive()

	if a.toolbar.hideTimer != nil {
		a.toolbar.hideTimer.Stop()
	}
	if sec := a.store.ToolbarAutoHideSeconds; sec > 0 {
		a.toolbar.hideTimer = time.AfterFunc(time.Duration(sec*float64(time.Second)), func() {
			a.hideToolbar()
		})
	}
}

func (a *App) hideToolbar() {
	if a.toolbar.hideTimer != nil {
		a.toolbar.hideTimer.Stop()
		a.toolbar.hideTimer = nil
	}
	if a.toolbarWin != nil && a.toolbarWin.IsVisible() {
		a.toolbarWin.Hide()
	}
}

func (a *App) renderToolbar(c *ui.Context) {
	c.SetTheme(ui.LightTheme())
	c.Root().Background(ui.Transparent)

	ui.Row(c).Fill().Padding(5, 8).Radius(20).
		Background(ui.RGBA(255, 255, 255, 0.97)).
		Border(0.8, ui.RGBA(0, 0, 0, 0.10)).
		Gap(2).AlignItems(ui.Center).Children(func() {

		if appIconImg != nil {
			ui.Image(c, appIconImg).Size(22, 22).Margin(0, 4, 0, 2)
		}

		for _, sk := range a.store.PrimaryToolbarSkills() {
			skill := sk
			isLead := skill.ID == "ask_doubao"
			fg := colTextPrimary
			weight := 400
			if isLead {
				fg = colBrand
				weight = 600
			}
			btn := ui.Row(c).Gap(4).AlignItems(ui.Center).Padding(5, 8).Radius(14).
				Cursor(ui.CursorPointer).Tooltip(skill.Name).Children(func() {
				ui.Icon(c, skillIconSVG(skill.Icon)).Size(13, 13).TextColor(fg)
				if a.store.ToolbarAppearanceIndex == 0 {
					ui.Text(c, skill.Name).FontSize(12.5).FontWeight(weight).TextColor(fg)
				}
			})
			if btn.Hovered() {
				if isLead {
					btn.Background(colBrand.Alpha(0.14))
				} else {
					btn.Background(ui.RGBA(0, 0, 0, 0.06))
				}
			}
			if btn.Clicked() {
				txt := a.toolbar.text
				hwnd := a.toolbar.sourceHwnd
				pt := mygo.Screen.CursorScreenPoint()
				a.hideToolbar()
				a.executeSkill(skill, txt, pt.X, pt.Y, hwnd)
			}
		}

		// 更多下拉菜单（收纳其余技能 + 禁用此应用 / 全局禁用 / 自定义设置）
		moreBtn := ui.Box(c).Size(26, 26).Radius(13).Center().Cursor(ui.CursorPointer).Menu(func(m *ui.Menu) {
			overflow := a.store.OverflowToolbarSkills()
			for _, sk := range overflow {
				skill := sk
				if m.Item(skill.Name).Chosen() {
					txt := a.toolbar.text
					hwnd := a.toolbar.sourceHwnd
					pt := mygo.Screen.CursorScreenPoint()
					a.hideToolbar()
					a.executeSkill(skill, txt, pt.X, pt.Y, hwnd)
				}
			}
			if len(overflow) > 0 {
				m.Separator()
			}
			if a.toolbar.processName != "" {
				label := a.toolbar.displayName
				if label == "" {
					label = a.toolbar.processName
				}
				if m.Item("在「" + label + "」中禁用").Chosen() {
					proc := a.toolbar.processName
					a.hideToolbar()
					a.settingsWin.Update(func() {
						a.store.DisableApp(proc, label)
					})
				}
			}
			if m.Item("全局禁用").Chosen() {
				a.hideToolbar()
				a.settingsWin.Update(func() {
					a.store.Enabled = false
					a.store.Save()
				})
				a.refreshTrayMenu()
			}
			m.Separator()
			if m.Item("自定义设置...").Chosen() {
				a.hideToolbar()
				a.showSettings(tabSelection)
			}
		}).Children(func() {
			ui.Icon(c, svgMore).Size(14, 14).TextColor(colTextSub)
		})
		if moreBtn.Hovered() {
			moreBtn.Background(ui.RGBA(0, 0, 0, 0.07))
		}
	})
}
