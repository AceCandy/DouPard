package main

import (
	"encoding/base64"
	"fmt"
	"path/filepath"
	"strings"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
)

type settingsTab int

const (
	tabSelection settingsTab = iota
	tabSkills
	tabAccount
	tabGeneral
)

var (
	colBrand       = ui.Hex("#2962FF")
	colSidebarBg   = ui.Hex("#F3F4F6")
	colCanvasBg    = ui.Hex("#FFFFFF")
	colSurface     = ui.Hex("#F6F7F9")
	colSurfaceHov  = ui.Hex("#ECEEF2")
	colTextPrimary = ui.Hex("#1F2329")
	colTextMuted   = ui.Hex("#8F959E")
	colTextSub     = ui.Hex("#646A73")
	colGreen       = ui.Hex("#16A34A")
	colOrange      = ui.Hex("#F59E0B")
)

func (a *App) renderSettings(c *ui.Context) {
	c.SetTheme(ui.LightTheme())
	c.Root().Background(colCanvasBg)

	ui.Row(c).Fill().Children(func() {
		a.renderSidebar(c)
		a.renderDetailCanvas(c)
	})

	if a.showQRSheet {
		a.renderQRModal(c)
	}
	if a.showSkillEditor {
		a.renderSkillEditorModal(c)
	}
}

func (a *App) renderSidebar(c *ui.Context) {
	ui.Column(c).Width(198).FillHeight().Background(colSidebarBg).Padding(18, 12, 16, 12).Children(func() {
		// 品牌区（支持按住拖拽窗口）
		ui.Row(c).FillWidth().Gap(10).AlignItems(ui.Center).Padding(4, 6, 20, 6).DragWindow().Children(func() {
			if appIconImg != nil {
				ui.Image(c, appIconImg).Size(32, 32)
			}
			ui.Text(c, "斗豹划词").FontSize(15).FontWeight(600).TextColor(colTextPrimary)
		})

		// 导航菜单
		ui.Column(c).Gap(4).FillWidth().Children(func() {
			a.sidebarNavItem(c, tabSelection, "AI 划词", svgSparkles, false)
			a.sidebarNavItem(c, tabSkills, "技能管理", svgGrid, false)
			showDot := a.store.Profile.LoggedIn() && !a.store.CheckedIn
			a.sidebarNavItem(c, tabAccount, "豆包账号", svgUser, showDot)
			a.sidebarNavItem(c, tabGeneral, "通用", svgGear, false)
		})

		ui.Spacer(c)

		// 底部账号胶囊
		footer := ui.Row(c).FillWidth().Gap(10).AlignItems(ui.Center).Padding(8, 10).Radius(10).
			Background(ui.RGBA(0, 0, 0, 0.045)).Cursor(ui.CursorPointer).Children(func() {
			ui.Box(c).Size(30, 30).Radius(15).Background(ui.RGBA(0, 0, 0, 0.08)).Center().Children(func() {
				ui.Icon(c, svgUser).Size(15, 15).TextColor(colTextSub)
			})
			ui.Column(c).Gap(1).Grow(1).Children(func() {
				if a.store.Profile.LoggedIn() {
					ui.Text(c, a.store.Profile.Nickname).FontSize(12.5).FontWeight(500).TextColor(colTextPrimary).MaxLines(1)
					hint := "去签到"
					hCol := colBrand
					if a.store.CheckedIn {
						hint = "已签到"
						hCol = colTextMuted
					}
					ui.Text(c, hint).FontSize(11).TextColor(hCol)
				} else {
					ui.Text(c, "登录豆包").FontSize(12.5).FontWeight(500).TextColor(colTextPrimary)
				}
			})
		})
		if footer.Clicked() {
			a.activeTab = tabAccount
			if !a.store.Profile.LoggedIn() {
				a.openQRLogin()
			}
		}
	})
}

func (a *App) sidebarNavItem(c *ui.Context, tab settingsTab, label string, ic *ui.SVG, dot bool) {
	active := a.activeTab == tab
	bg := ui.RGBA(0, 0, 0, 0)
	fg := colTextSub
	icCol := colTextMuted
	weight := 400
	if active {
		bg = ui.RGBA(0, 0, 0, 0.075)
		fg = colTextPrimary
		icCol = colBrand
		weight = 600
	}

	row := ui.Row(c).FillWidth().Gap(9).AlignItems(ui.Center).Padding(8, 12).Radius(8).
		Background(bg).Cursor(ui.CursorPointer).Children(func() {
		ui.Icon(c, ic).Size(15, 15).TextColor(icCol)
		ui.Text(c, label).FontSize(13.5).FontWeight(weight).TextColor(fg)
		ui.Spacer(c)
		if dot {
			ui.Box(c).Size(6, 6).Radius(3).Background(colBrand)
		}
	})
	if row.Hovered() && !active {
		row.Background(ui.RGBA(0, 0, 0, 0.035))
	}
	if row.Clicked() {
		a.activeTab = tab
	}
}

func (a *App) renderDetailCanvas(c *ui.Context) {
	ui.Column(c).Grow(1).FillHeight().Background(colCanvasBg).Children(func() {
		// 顶部隐藏标题栏拖拽条（避开右上角最小化/最大化/关闭按钮，保持通透一体化）
		ui.Box(c).FillWidth().Height(26).DragWindow()

		ui.Scroll(c).Grow(1).FillWidth().Background(colCanvasBg).Children(func() {
			ui.Column(c).FillWidth().Padding(10, 36, 36, 36).Gap(22).Children(func() {
				switch a.activeTab {
				case tabSelection:
					a.renderSelectionPage(c)
				case tabSkills:
					a.renderSkillsPage(c)
				case tabAccount:
					a.renderAccountPage(c)
				case tabGeneral:
					a.renderGeneralPage(c)
				}
			})
		})
	})
}

// MARK: - Tab 1: AI 划词
func (a *App) renderSelectionPage(c *ui.Context) {
	ui.Text(c, "AI 划词").FontSize(22).FontWeight(600).TextColor(colTextPrimary)

	// 交互式划词工具栏舞台（所见即所得，无需多余文字说明）
	ui.Column(c).FillWidth().Background(colSurface).Radius(14).Padding(26, 20).Gap(16).AlignItems(ui.Center).Children(func() {
		ui.Box(c).Background(colBrand.Alpha(0.16)).Radius(4).Padding(3, 8).Children(func() {
			ui.Text(c, "你好").FontSize(14).TextColor(colTextPrimary)
		})

		bar := ui.Row(c).Gap(3).AlignItems(ui.Center).Padding(6, 8).Radius(20).
			Background(colCanvasBg).Shadow(0, 4, 14, 0, ui.RGBA(0, 0, 0, 0.10))
		if !a.store.Enabled {
			bar.Opacity(0.45)
		}
		bar.Children(func() {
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
				btn := ui.Row(c).Gap(4).AlignItems(ui.Center).Padding(5, 8).Radius(13).Cursor(ui.CursorPointer).Tooltip("点击预览「" + skill.Name + "」").Children(func() {
					ui.Icon(c, skillIconSVG(skill.Icon)).Size(13, 13).TextColor(fg)
					if a.store.ToolbarAppearanceIndex == 0 {
						ui.Text(c, skill.Name).FontSize(12.5).FontWeight(weight).TextColor(fg)
					}
				})
				if btn.Hovered() {
					btn.Background(ui.RGBA(0, 0, 0, 0.055))
				}
				if btn.Clicked() {
					pt := mygo.Screen.CursorScreenPoint()
					a.executeSkill(skill, "你好", pt.X, pt.Y, 0)
				}
			}
			ui.Icon(c, svgMore).Size(14, 14).TextColor(colTextMuted).Margin(0, 6, 0, 6)
		})
	})

	// 去线留白控件行
	ui.Column(c).FillWidth().Gap(7).Children(func() {
		a.cleanRow(c, "选中文本时显示工具栏", func() {
			if ui.Switch(c, &a.store.Enabled).Changed() {
				a.store.Save()
				a.refreshTrayMenu()
			}
		})

		a.cleanRow(c, "外观", func() {
			if ui.Segmented(c, &a.store.ToolbarAppearanceIndex, "直观", "极简").Changed() {
				a.store.Save()
			}
		})

		a.cleanRow(c, "自动收起", func() {
			ui.Row(c).Gap(10).AlignItems(ui.Center).Children(func() {
				if ui.Slider(c, &a.store.ToolbarAutoHideSeconds, 3, 15).Step(1).Width(120).Changed() {
					a.store.Save()
				}
				ui.Text(c, fmt.Sprintf("%ds", int(a.store.ToolbarAutoHideSeconds))).FontSize(12.5).TextColor(colTextSub).Width(28)
			})
		})

		a.cleanRow(c, "自动复制选中内容", func() {
			if ui.Switch(c, &a.store.AutoCopy).Changed() {
				a.store.Save()
			}
		})
	})

	// 禁用应用列表
	ui.Column(c).FillWidth().Gap(10).Children(func() {
		ui.Row(c).FillWidth().AlignItems(ui.Center).Children(func() {
			ui.Text(c, "已禁用的应用").FontSize(13).FontWeight(500).TextColor(colTextMuted)
			ui.Spacer(c)
			addBtn := ui.Text(c, "添加应用").FontSize(12.5).FontWeight(500).TextColor(colBrand).Cursor(ui.CursorPointer)
			if addBtn.Clicked() {
				go a.pickAppToDisable()
			}
		})

		if len(a.store.DisabledApps) == 0 {
			ui.Box(c).FillWidth().Background(colSurface).Radius(10).Padding(12, 16).Children(func() {
				ui.Text(c, "无").FontSize(13).TextColor(colTextMuted)
			})
		} else {
			ui.Column(c).FillWidth().Gap(6).Children(func() {
				apps := append([]DisabledApp(nil), a.store.DisabledApps...)
				for _, entry := range apps {
					item := entry
					ui.Row(c).FillWidth().Background(colSurface).Radius(10).Padding(10, 14).AlignItems(ui.Center).Children(func() {
						ui.Text(c, item.DisplayName).FontSize(13).TextColor(colTextPrimary)
						ui.Spacer(c)
						del := ui.Box(c).Size(24, 24).Radius(6).Center().Cursor(ui.CursorPointer).Children(func() {
							ui.Icon(c, svgClose).Size(12, 12).TextColor(colTextMuted)
						})
						if del.Hovered() {
							del.Background(colSurfaceHov)
						}
						if del.Clicked() {
							a.store.EnableApp(item.ProcessName)
						}
					})
				}
			})
		}
	})
}

// MARK: - Tab 2: 技能管理（直接支持拖拽与跨区排序）
func (a *App) renderSkillsPage(c *ui.Context) {
	ui.Row(c).FillWidth().AlignItems(ui.Center).Children(func() {
		ui.Text(c, "技能管理").FontSize(22).FontWeight(600).TextColor(colTextPrimary)
		ui.Spacer(c)
		addBtn := ui.Row(c).Gap(5).AlignItems(ui.Center).Padding(7, 14).Radius(16).
			Background(colBrand).Cursor(ui.CursorPointer).Children(func() {
			ui.Text(c, "+ 添加技能").FontSize(12.5).FontWeight(500).TextColor(colCanvasBg)
		})
		if addBtn.Clicked() {
			a.openSkillEditor(nil)
		}
	})

	primaryCount := min(4, len(a.store.Skills))
	a.renderSkillGroup(c, "工具栏（前 4 项）", a.store.Skills[:primaryCount])
	if len(a.store.Skills) > 4 {
		a.renderSkillGroup(c, "更多菜单", a.store.Skills[4:])
	}
}

func (a *App) renderSkillGroup(c *ui.Context, title string, items []SelectionSkill) {
	ui.Column(c).FillWidth().Gap(8).Children(func() {
		ui.Text(c, title).FontSize(12.5).FontWeight(500).TextColor(colTextMuted)
		ui.Column(c).FillWidth().Gap(6).Children(func() {
			for i := range items {
				sk := items[i]
				enabledVal := sk.Enabled
				row := ui.Row(c).FillWidth().Gap(11).AlignItems(ui.Center).
					Padding(10, 14).Radius(10).Background(colSurface).
					Cursor(ui.CursorPointer).Drag(sk.ID)

				if _, over := ui.DragOver[string](row); over {
					row.Border(1.5, colBrand)
				}
				if fromID, dropped := ui.Drop[string](row); dropped && fromID != sk.ID {
					a.store.ReorderSkill(fromID, sk.ID)
				}
				if row.Dragging() {
					row.Opacity(0.55)
				}

				row.Children(func() {
					ui.Icon(c, svgGrip).Size(12, 16).TextColor(colTextMuted)

					icCol := colTextMuted
					txtCol := colTextMuted
					if sk.Enabled {
						icCol = colBrand
						txtCol = colTextPrimary
					}
					ui.Icon(c, skillIconSVG(sk.Icon)).Size(15, 15).TextColor(icCol)
					ui.Text(c, sk.Name).FontSize(13.5).FontWeight(500).TextColor(txtCol)

					ui.Spacer(c)

					if !sk.BuiltIn {
						editBtn := ui.Box(c).Size(26, 26).Radius(6).Center().Cursor(ui.CursorPointer).Tooltip("编辑").Children(func() {
							ui.Icon(c, svgPencil).Size(13, 13).TextColor(colTextSub)
						})
						if editBtn.Hovered() {
							editBtn.Background(colSurfaceHov)
						}
						if editBtn.Clicked() {
							copySkill := sk
							a.openSkillEditor(&copySkill)
						}

						delBtn := ui.Box(c).Size(26, 26).Radius(6).Center().Cursor(ui.CursorPointer).Tooltip("删除").Children(func() {
							ui.Icon(c, svgTrash).Size(13, 13).TextColor(colTextSub)
						})
						if delBtn.Hovered() {
							delBtn.Background(colSurfaceHov)
						}
						if delBtn.Clicked() {
							a.store.DeleteSkill(sk.ID)
						}
					}

					if ui.Switch(c, &enabledVal).Changed() {
						a.store.ToggleSkill(sk.ID)
					}
				})
			}
		})
	})
}

// MARK: - Tab 3: 豆包账号与每日签到
func (a *App) renderAccountPage(c *ui.Context) {
	ui.Text(c, "豆包账号").FontSize(22).FontWeight(600).TextColor(colTextPrimary)

	ui.Row(c).FillWidth().Gap(16).AlignItems(ui.Center).Padding(18, 18).Radius(14).Background(colSurface).Children(func() {
		ui.Box(c).Size(50, 50).Radius(25).Background(ui.RGBA(0, 0, 0, 0.08)).Center().Children(func() {
			ui.Icon(c, svgUser).Size(22, 22).TextColor(colTextSub)
		})

		if a.store.Profile.LoggedIn() {
			ui.Column(c).Gap(4).Children(func() {
				ui.Text(c, a.store.Profile.Nickname).FontSize(16).FontWeight(600).TextColor(colTextPrimary)
				ui.Text(c, "额度 "+a.store.CreditSummary).FontSize(12.5).TextColor(colTextMuted)
			})
			ui.Spacer(c)

			refBtn := ui.Box(c).Size(30, 30).Radius(15).Background(ui.RGBA(0, 0, 0, 0.06)).Center().Cursor(ui.CursorPointer).Tooltip("刷新").Children(func() {
				ui.Icon(c, svgRefresh).Size(14, 14).TextColor(colTextSub)
			})
			if refBtn.Clicked() {
				go a.refreshAccount(false)
			}

			outBtn := ui.Box(c).Padding(6, 13).Radius(14).Background(ui.RGBA(0, 0, 0, 0.06)).Cursor(ui.CursorPointer).Children(func() {
				ui.Text(c, "退出").FontSize(12.5).TextColor(colTextSub)
			})
			if outBtn.Clicked() {
				go a.logoutAccount()
			}
		} else {
			ui.Text(c, "未登录").FontSize(15).FontWeight(500).TextColor(colTextMuted)
			ui.Spacer(c)
			loginBtn := ui.Box(c).Padding(7, 16).Radius(16).Background(colBrand).Cursor(ui.CursorPointer).Children(func() {
				ui.Text(c, "扫码登录").FontSize(13).FontWeight(500).TextColor(colCanvasBg)
			})
			if loginBtn.Clicked() {
				a.openQRLogin()
			}
		}
	})

	ui.Column(c).FillWidth().Gap(7).Children(func() {
		ui.Row(c).FillWidth().Background(colSurface).Radius(10).Padding(12, 16).AlignItems(ui.Center).Children(func() {
			ui.Text(c, "每日签到").FontSize(13.5).TextColor(colTextPrimary)
			if a.store.CheckedIn {
				ui.Text(c, a.store.CheckInMsg).FontSize(12).TextColor(colGreen).Margin(0, 0, 0, 12)
			} else if a.store.CheckInMsg != "" && a.store.CheckInMsg != "未签到" {
				ui.Text(c, a.store.CheckInMsg).FontSize(12).TextColor(colTextMuted).Margin(0, 0, 0, 12)
			}
			ui.Spacer(c)

			btnLabel := "立即签到"
			btnBg := colBrand
			btnFg := colCanvasBg
			if a.store.CheckingIn {
				btnLabel = "签到中..."
				btnBg = colSurfaceHov
				btnFg = colTextMuted
			} else if a.store.CheckedIn {
				btnLabel = "已签到"
				btnBg = colSurfaceHov
				btnFg = colTextSub
			} else if !a.store.Profile.LoggedIn() {
				btnBg = colSurfaceHov
				btnFg = colTextMuted
			}
			ciBtn := ui.Box(c).Padding(5, 13).Radius(14).Background(btnBg).Cursor(ui.CursorPointer).Children(func() {
				ui.Text(c, btnLabel).FontSize(12.5).FontWeight(500).TextColor(btnFg)
			})
			if ciBtn.Clicked() && !a.store.CheckingIn && a.store.Profile.LoggedIn() {
				go a.performCheckIn(false)
			}
		})

		a.cleanRow(c, "启动时自动签到", func() {
			if ui.Switch(c, &a.store.AutoCheckInOnLaunch).Changed() {
				a.store.Save()
			}
		})
	})

	ui.Row(c).FillWidth().Padding(0, 4).AlignItems(ui.Center).Children(func() {
		dotCol := colOrange
		statusLabel := "连接中"
		if a.store.EngineReady {
			dotCol = colGreen
			statusLabel = "服务已连接"
		}
		ui.Box(c).Size(7, 7).Radius(3.5).Background(dotCol)
		ui.Text(c, statusLabel).FontSize(12).TextColor(colTextMuted).Margin(0, 0, 0, 7)
		ui.Spacer(c)
		vf := ui.Text(c, "安全验证").FontSize(12).TextColor(colTextMuted).Cursor(ui.CursorPointer)
		if vf.Clicked() {
			a.openVerifyFallback()
		}
	})
}

// MARK: - Tab 4: 通用
func (a *App) renderGeneralPage(c *ui.Context) {
	ui.Text(c, "通用").FontSize(22).FontWeight(600).TextColor(colTextPrimary)

	ui.Column(c).FillWidth().Gap(7).Children(func() {
		openAtLogin := mygo.App.OpenAtLogin()
		a.cleanRow(c, "开机自动启动", func() {
			if ui.Switch(c, &openAtLogin).Changed() {
				_ = mygo.App.SetOpenAtLogin(openAtLogin)
			}
		})

		a.cleanRow(c, "全局划词状态", func() {
			ui.Row(c).Gap(6).AlignItems(ui.Center).Children(func() {
				ui.Box(c).Size(7, 7).Radius(3.5).Background(colGreen)
				ui.Text(c, "就绪").FontSize(12.5).TextColor(colTextSub)
			})
		})
	})

	ui.Column(c).FillWidth().Gap(8).Children(func() {
		ui.Row(c).FillWidth().AlignItems(ui.Center).Children(func() {
			ui.Text(c, "运行日志").FontSize(12.5).FontWeight(500).TextColor(colTextMuted)
			ui.Spacer(c)
			clr := ui.Text(c, "清空").FontSize(12).TextColor(colTextMuted).Cursor(ui.CursorPointer)
			if clr.Clicked() {
				a.store.ClearLogs()
			}
		})

		logs := a.store.LogsSnapshot()
		ui.Scroll(c).FillWidth().Height(190).Background(colSurface).Radius(10).Padding(12, 14).Children(func() {
			ui.Column(c).FillWidth().Gap(4).Children(func() {
				if len(logs) == 0 {
					ui.Text(c, "暂无日志").FontSize(11.5).TextColor(colTextMuted)
				} else {
					start := 0
					if len(logs) > 35 {
						start = len(logs) - 35
					}
					for _, line := range logs[start:] {
						ui.Text(c, line).FontSize(11.5).TextColor(colTextSub)
					}
				}
			})
		})
	})
}

func (a *App) cleanRow(c *ui.Context, title string, right func()) {
	ui.Row(c).FillWidth().Background(colSurface).Radius(10).Padding(11, 16).AlignItems(ui.Center).Children(func() {
		ui.Text(c, title).FontSize(13.5).TextColor(colTextPrimary)
		ui.Spacer(c)
		right()
	})
}

// MARK: - 原生扫码登录弹窗 Overlay
func (a *App) renderQRModal(c *ui.Context) {
	ui.Overlay(c, func() {
		backdrop := ui.Box(c).Fill().Background(ui.RGBA(0, 0, 0, 0.32)).Center()
		backdrop.Children(func() {
			card := ui.Column(c).Width(316).Background(colCanvasBg).Radius(16).Padding(22, 22).Gap(16).
				AlignItems(ui.Center).Shadow(0, 12, 32, 0, ui.RGBA(0, 0, 0, 0.22))
			card.Children(func() {
				ui.Row(c).FillWidth().AlignItems(ui.Center).Children(func() {
					ui.Text(c, "扫码登录").FontSize(16).FontWeight(600).TextColor(colTextPrimary)
					ui.Spacer(c)
					closeBtn := ui.Box(c).Size(24, 24).Radius(6).Center().Cursor(ui.CursorPointer).Children(func() {
						ui.Icon(c, svgClose).Size(13, 13).TextColor(colTextMuted)
					})
					if closeBtn.Clicked() {
						a.closeQRLogin()
					}
				})

				ui.Box(c).Size(204, 204).Radius(16).Background(colCanvasBg).Border(1, ui.RGBA(0, 0, 0, 0.08)).Center().Children(func() {
					switch a.qrState.Kind {
					case QRIdle, QRLoading:
						ui.Text(c, "正在获取二维码...").FontSize(12.5).TextColor(colTextMuted)
					case QRReady:
						if a.qrImg != nil {
							ui.Image(c, a.qrImg).Size(178, 178)
						} else {
							ui.Text(c, "二维码加载中...").FontSize(12.5).TextColor(colTextMuted)
						}
					case QRScanned:
						ui.Column(c).Gap(8).AlignItems(ui.Center).Children(func() {
							ui.Icon(c, svgCheck).Size(32, 32).TextColor(colGreen)
							ui.Text(c, "已扫码，请在手机确认").FontSize(13).FontWeight(500).TextColor(colTextPrimary)
						})
					case QRConfirmed:
						ui.Text(c, "登录成功，正在同步账号...").FontSize(12.5).TextColor(colTextPrimary)
					case QRExpired, QRFailed:
						ui.Column(c).Gap(10).AlignItems(ui.Center).Padding(0, 14).Children(func() {
							msg := a.qrState.Message
							if msg == "" {
								msg = "二维码已失效"
							}
							ui.Text(c, msg).FontSize(12).TextColor(colTextSub).TextAlign(ui.Center)
							if ui.PrimaryButton(c, "刷新").Clicked() {
								a.startQRFlow()
							}
						})
					}
				})

				ui.Text(c, "手机豆包 / 抖音扫一扫").FontSize(12).TextColor(colTextMuted)

				ui.Row(c).Gap(18).AlignItems(ui.Center).Children(func() {
					ref := ui.Text(c, "刷新").FontSize(12).TextColor(colBrand).Cursor(ui.CursorPointer)
					if ref.Clicked() {
						a.startQRFlow()
					}
					vf := ui.Text(c, "安全验证").FontSize(12).TextColor(colTextMuted).Cursor(ui.CursorPointer)
					if vf.Clicked() {
						a.closeQRLogin()
						a.openVerifyFallback()
					}
				})
			})
		})
	})
}

// MARK: - 自定义技能编辑弹窗 Overlay
func (a *App) renderSkillEditorModal(c *ui.Context) {
	ui.Overlay(c, func() {
		ui.Box(c).Fill().Background(ui.RGBA(0, 0, 0, 0.32)).Center().Children(func() {
			ui.Column(c).Width(370).Background(colCanvasBg).Radius(16).Padding(22, 22).Gap(14).
				Shadow(0, 12, 32, 0, ui.RGBA(0, 0, 0, 0.22)).Children(func() {
				title := "添加技能"
				if a.editSkillID != "" {
					title = "编辑技能"
				}
				ui.Text(c, title).FontSize(16).FontWeight(600).TextColor(colTextPrimary)

				ui.TextInput(c, &a.editSkillName).Placeholder("技能名称").FillWidth()

				ui.Row(c).Gap(6).Wrap().FillWidth().Children(func() {
					for _, key := range customIconKeys {
						k := key
						sel := a.editSkillIcon == k
						bg := colSurface
						fg := colTextSub
						if sel {
							bg = colBrand.Alpha(0.16)
							fg = colBrand
						}
						b := ui.Box(c).Size(32, 32).Radius(8).Background(bg).Center().Cursor(ui.CursorPointer).Children(func() {
							ui.Icon(c, skillIconSVG(k)).Size(15, 15).TextColor(fg)
						})
						if b.Clicked() {
							a.editSkillIcon = k
						}
					}
				})

				ui.Column(c).FillWidth().Gap(6).Children(func() {
					ui.Text(c, "提示词（使用 {selection} 代表选中文字）").FontSize(12).TextColor(colTextMuted)
					ui.TextArea(c, &a.editSkillPrompt).FillWidth().Height(96)
				})

				ui.Row(c).FillWidth().Justify(ui.End).Gap(10).Children(func() {
					if ui.Button(c, "取消").Clicked() {
						a.showSkillEditor = false
					}
					canSave := strings.TrimSpace(a.editSkillName) != "" && strings.TrimSpace(a.editSkillPrompt) != ""
					if ui.PrimaryButton(c, "保存").Disabled(!canSave).Clicked() {
						a.store.SaveCustomSkill(a.editSkillID, a.editSkillName, a.editSkillIcon, a.editSkillPrompt)
						a.showSkillEditor = false
					}
				})
			})
		})
	})
}

func (a *App) openSkillEditor(existing *SelectionSkill) {
	if existing != nil {
		a.editSkillID = existing.ID
		a.editSkillName = existing.Name
		a.editSkillIcon = existing.Icon
		a.editSkillPrompt = existing.PromptTemplate
	} else {
		a.editSkillID = ""
		a.editSkillName = ""
		a.editSkillIcon = "sparkles"
		a.editSkillPrompt = "请帮我分析以下内容：\n{selection}"
	}
	a.showSkillEditor = true
}

func (a *App) pickAppToDisable() {
	paths, err := mygo.Dialog.Open(mygo.OpenDialogOptions{
		Parent: a.settingsWin,
		Title:  "选择要禁用划词的应用程序",
		Filters: []mygo.FileFilter{
			{Name: "应用程序", Extensions: []string{"exe"}},
		},
	})
	if err != nil || len(paths) == 0 {
		return
	}
	base := filepath.Base(paths[0])
	proc := strings.TrimSuffix(base, filepath.Ext(base))
	a.settingsWin.Update(func() {
		a.store.DisableApp(proc, proc)
	})
}

func decodeBase64PNG(raw string) ui.ImageSource {
	cleaned := strings.ReplaceAll(raw, "data:image/png;base64,", "")
	cleaned = strings.ReplaceAll(cleaned, "\n", "")
	cleaned = strings.ReplaceAll(cleaned, "\r", "")
	data, err := base64.StdEncoding.DecodeString(cleaned)
	if err != nil {
		return nil
	}
	img, err := ui.DecodeImage(data)
	if err != nil {
		return nil
	}
	return img
}
