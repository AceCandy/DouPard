package main

import (
	"fmt"
	"strings"
	"time"
	"unicode"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
	"github.com/egoist/mygo/ui/markdown"
)

type PopoverTurn struct {
	Question  string
	Answer    string
	Streaming bool
}

type ResultState struct {
	skill           SelectionSkill
	selectedText    string
	responseText    string
	turns           []PopoverTurn
	isStreaming     bool
	errorMsg        string
	needsLogin      bool
	isPinned        bool
	isSpeaking      bool
	thumbState      int // 0 none, 1 up, -1 down
	translateTarget string
	followUpInput   string
	toastMsg        string

	convID       string
	sectionID    string
	currentReqID string
	targetHwnd   uintptr

	mdOpts markdown.Options
}

func (r *ResultState) latestAnswer() string {
	for i := len(r.turns) - 1; i >= 0; i-- {
		if strings.TrimSpace(r.turns[i].Answer) != "" {
			return r.turns[i].Answer
		}
	}
	return r.responseText
}

func (a *App) ensureResultWindow() {
	if a.resultWin != nil {
		return
	}
	a.result.translateTarget = "自动"
	a.result.mdOpts = markdown.Options{}

	a.resultWin = mygo.NewWindow(mygo.WindowOptions{
		Title:         "斗豹划词",
		Hidden:        true,
		Frameless:     true,
		Transparent:   true,
		AlwaysOnTop:   true,
		SkipTaskbar:   true,
		DisableResize: true,
		CornerRadius:  16,
		Width:         444,
		Height:        352,
		Content:       ui.View(a.renderResultPopover),
	})

	a.resultWin.OnClose(func(e *mygo.CloseEvent) {
		if !appQuitting {
			e.PreventDefault()
			a.hideResultPopover()
		}
	})
}

func (a *App) presentResult(skill SelectionSkill, text string, dipX, dipY int, targetHwnd uintptr) {
	a.ensureResultWindow()
	a.bridge.StopSpeak()
	if a.result.currentReqID != "" {
		a.bridge.AbortStream(a.result.currentReqID)
	}

	disp := mygo.Screen.DisplayNearestPoint(mygo.Point{X: dipX, Y: dipY})
	wa := disp.WorkArea
	w, h := 444, 352

	x := dipX - int(float64(w)*0.35)
	y := dipY + 18
	if y+h > wa.Y+wa.Height-10 {
		y = dipY - h - 16
	}
	if x < wa.X+10 {
		x = wa.X + 10
	}
	if x+w > wa.X+wa.Width-10 {
		x = wa.X + wa.Width - w - 10
	}
	if y < wa.Y+10 {
		y = wa.Y + 10
	}

	a.resultWin.SetBounds(mygo.Rectangle{X: x, Y: y, Width: w, Height: h})
	a.resultWin.ShowInactive()
	a.runInitialSkill(skill, text, targetHwnd)
}

func (a *App) hideResultPopover() {
	if a.result.currentReqID != "" {
		a.bridge.AbortStream(a.result.currentReqID)
		a.result.currentReqID = ""
	}
	a.bridge.StopSpeak()
	a.result.isSpeaking = false
	if a.resultWin != nil && a.resultWin.IsVisible() {
		a.resultWin.Hide()
	}
}

func (a *App) flashResultToast(msg string) {
	a.resultWin.Update(func() {
		a.result.toastMsg = msg
	})
	time.AfterFunc(1400*time.Millisecond, func() {
		if a.resultWin != nil {
			a.resultWin.Update(func() {
				if a.result.toastMsg == msg {
					a.result.toastMsg = ""
				}
			})
		}
	})
}

func (a *App) runInitialSkill(skill SelectionSkill, text string, targetHwnd uintptr) {
	if a.result.currentReqID != "" {
		a.bridge.AbortStream(a.result.currentReqID)
	}
	reqID := fmt.Sprintf("req_%d", time.Now().UnixNano())

	a.resultWin.Update(func() {
		a.result.skill = skill
		a.result.selectedText = text
		a.result.responseText = ""
		a.result.turns = nil
		a.result.errorMsg = ""
		a.result.needsLogin = false
		a.result.isStreaming = true
		a.result.isSpeaking = false
		a.result.thumbState = 0
		a.result.toastMsg = ""
		a.result.convID = ""
		a.result.sectionID = ""
		a.result.currentReqID = reqID
		a.result.targetHwnd = targetHwnd
	})

	if skill.Behavior == BehaviorTranslate || skill.ID == "translate" {
		targetCode := 1
		switch a.result.translateTarget {
		case "中文":
			targetCode = 1
		case "英文":
			targetCode = 2
		default:
			if containsHan(text) {
				targetCode = 2
			} else {
				targetCode = 1
			}
		}
		go func() {
			translated, errMsg := a.bridge.QuickTranslate(text, targetCode)
			if translated != "" {
				a.resultWin.Update(func() {
					if a.result.currentReqID != reqID {
						return
					}
					a.result.responseText = translated
					a.result.isStreaming = false
					a.result.currentReqID = ""
				})
				return
			}
			if strings.Contains(errMsg, "登录") {
				a.resultWin.Update(func() {
					if a.result.currentReqID != reqID {
						return
					}
					a.result.isStreaming = false
					a.result.currentReqID = ""
					a.result.needsLogin = true
					a.result.errorMsg = "请先登录豆包账号"
				})
				return
			}
			a.startStreamForSkill(reqID, skill, text)
		}()
		return
	}

	a.startStreamForSkill(reqID, skill, text)
}

func (a *App) startStreamForSkill(reqID string, skill SelectionSkill, text string) {
	prompt := skill.BuildPrompt(text, a.result.translateTarget)
	a.store.Log(fmt.Sprintf("小窗发起「%s」（%d 字）", skill.Name, len([]rune(text))))

	a.bridge.StartStream(reqID, prompt, "", "", StreamCallbacks{
		OnDelta: func(chunk string) {
			a.resultWin.Update(func() {
				if a.result.currentReqID != reqID {
					return
				}
				a.result.responseText += chunk
			})
		},
		OnMeta: func(convID, sectionID, _ string) {
			a.resultWin.Update(func() {
				if a.result.currentReqID != reqID {
					return
				}
				if convID != "" {
					a.result.convID = convID
				}
				if sectionID != "" {
					a.result.sectionID = sectionID
				}
			})
		},
		OnComplete: func(_ string) {
			a.resultWin.Update(func() {
				if a.result.currentReqID != reqID {
					return
				}
				a.result.isStreaming = false
				a.result.currentReqID = ""
			})
		},
		OnError: func(code int, msg string) {
			a.resultWin.Update(func() {
				if a.result.currentReqID != reqID {
					return
				}
				a.result.isStreaming = false
				a.result.currentReqID = ""
				loginErr := code == 710012001 || code == 401 || strings.Contains(msg, "登录")
				a.result.needsLogin = loginErr
				if loginErr {
					a.result.errorMsg = "请先登录豆包账号"
				} else {
					a.result.errorMsg = msg
				}
			})
		},
	})
}

func (a *App) runFollowUp(question string) {
	if a.result.isStreaming || strings.TrimSpace(question) == "" {
		return
	}
	if a.result.currentReqID != "" {
		a.bridge.AbortStream(a.result.currentReqID)
	}
	reqID := fmt.Sprintf("fu_%d", time.Now().UnixNano())

	turnIdx := len(a.result.turns)
	a.result.turns = append(a.result.turns, PopoverTurn{
		Question:  question,
		Streaming: true,
	})
	a.result.isStreaming = true
	a.result.currentReqID = reqID
	a.result.errorMsg = ""

	actualPrompt := question
	if a.result.convID == "" {
		actualPrompt = fmt.Sprintf("背景原文：%s\n上文回复：%s\n\n继续提问：%s", a.result.selectedText, a.result.responseText, question)
	}

	a.bridge.StartStream(reqID, actualPrompt, a.result.convID, a.result.sectionID, StreamCallbacks{
		OnDelta: func(chunk string) {
			a.resultWin.Update(func() {
				if a.result.currentReqID != reqID || turnIdx >= len(a.result.turns) {
					return
				}
				a.result.turns[turnIdx].Answer += chunk
			})
		},
		OnMeta: func(convID, sectionID, _ string) {
			a.resultWin.Update(func() {
				if a.result.currentReqID != reqID {
					return
				}
				if convID != "" {
					a.result.convID = convID
				}
				if sectionID != "" {
					a.result.sectionID = sectionID
				}
			})
		},
		OnComplete: func(_ string) {
			a.resultWin.Update(func() {
				if a.result.currentReqID != reqID {
					return
				}
				if turnIdx < len(a.result.turns) {
					a.result.turns[turnIdx].Streaming = false
				}
				a.result.isStreaming = false
				a.result.currentReqID = ""
			})
		},
		OnError: func(_ int, msg string) {
			a.resultWin.Update(func() {
				if a.result.currentReqID != reqID {
					return
				}
				if turnIdx < len(a.result.turns) {
					a.result.turns[turnIdx].Streaming = false
					a.result.turns[turnIdx].Answer = "请求失败：" + msg
				}
				a.result.isStreaming = false
				a.result.currentReqID = ""
			})
		},
	})
}

func (a *App) renderResultPopover(c *ui.Context) {
	c.SetTheme(ui.DarkTheme())
	c.Root().Background(ui.Transparent)

	cardBg := ui.RGBA(31, 33, 39, 0.95)
	borderCol := ui.RGBA(255, 255, 255, 0.13)
	textLight := ui.RGBA(255, 255, 255, 0.94)
	textMuted := ui.RGBA(255, 255, 255, 0.56)
	accentCol := ui.Hex("#3B82F6")

	ui.Column(c).Fill().Background(cardBg).Radius(16).Border(1, borderCol).Children(func() {
		// 顶部标题栏（整栏可拖动窗口）
		ui.Column(c).FillWidth().Padding(8, 14, 8, 14).Gap(6).DragWindow().Children(func() {
			// 居中双横条拖拽指示器
			ui.Column(c).FillWidth().AlignItems(ui.Center).Gap(2.5).Children(func() {
				ui.Box(c).Size(24, 2).Radius(1).Background(ui.RGBA(255, 255, 255, 0.28))
				ui.Box(c).Size(24, 2).Radius(1).Background(ui.RGBA(255, 255, 255, 0.28))
			})

			ui.Row(c).FillWidth().AlignItems(ui.Center).Gap(9).Children(func() {
				if appIconImg != nil {
					ui.Image(c, appIconImg).Size(24, 24)
				}
				ui.Text(c, a.result.skill.PopoverTitle()).FontSize(14).FontWeight(600).TextColor(textLight)
				if a.result.isStreaming {
					ui.Text(c, "生成中...").FontSize(11.5).TextColor(textMuted)
				}

				ui.Spacer(c)

				if a.result.skill.Behavior == BehaviorTranslate || a.result.skill.ID == "translate" {
					langOpts := []string{"自动", "中文", "英文"}
					if ui.Select(c, &a.result.translateTarget, langOpts).Width(68).Changed() {
						a.runInitialSkill(a.result.skill, a.result.selectedText, a.result.targetHwnd)
					}
				}

				pinCol := textMuted
				pinBg := ui.Transparent
				if a.result.isPinned {
					pinCol = accentCol
					pinBg = accentCol.Alpha(0.18)
				}
				pinBtn := ui.Box(c).Size(26, 26).Radius(6).Background(pinBg).Center().Cursor(ui.CursorPointer).Tooltip("置顶").Children(func() {
					ui.Icon(c, svgPin).Size(14, 14).TextColor(pinCol)
				})
				if pinBtn.Clicked() {
					a.result.isPinned = !a.result.isPinned
					if a.result.isPinned {
						a.flashResultToast("已置顶")
					} else {
						a.flashResultToast("取消置顶")
					}
				}

				clsBtn := ui.Box(c).Size(26, 26).Radius(6).Center().Cursor(ui.CursorPointer).Tooltip("关闭 (Esc)").Children(func() {
					ui.Icon(c, svgClose).Size(13, 13).TextColor(textMuted)
				})
				if clsBtn.Hovered() {
					clsBtn.Background(ui.RGBA(255, 255, 255, 0.10))
				}
				if clsBtn.Clicked() {
					a.hideResultPopover()
				}
			})
		})

		// 正文滚动区
		ui.Scroll(c).Grow(1).FillWidth().Padding(4, 16, 8, 16).Children(func() {
			ui.Column(c).FillWidth().Gap(12).Children(func() {
				// 划选原文引用条
				if a.result.selectedText != "" {
					ui.Row(c).FillWidth().Gap(9).Children(func() {
						ui.Box(c).Width(2.5).MinHeight(18).Radius(1.5).Background(ui.RGBA(255, 255, 255, 0.28))
						ui.Text(c, a.result.selectedText).FontSize(12.5).TextColor(textMuted).MaxLines(3).Grow(1)
					})
				}

				// 主回答内容（支持流式 Markdown 渲染！）
				if a.result.errorMsg != "" {
					ui.Column(c).FillWidth().Gap(10).Padding(12, 12).Radius(10).Background(ui.RGBA(255, 255, 255, 0.06)).Children(func() {
						ui.Text(c, a.result.errorMsg).FontSize(13).TextColor(textLight)
						ui.Row(c).Gap(8).Children(func() {
							if a.result.needsLogin {
								if ui.PrimaryButton(c, "去扫码登录").Clicked() {
									a.showSettings(tabAccount)
									a.openQRLogin()
								}
							}
							if ui.Button(c, "重试").Clicked() {
								a.runInitialSkill(a.result.skill, a.result.selectedText, a.result.targetHwnd)
							}
						})
					})
				} else if a.result.responseText == "" && a.result.isStreaming {
					ui.Text(c, "豆包正在思考...").FontSize(13.5).TextColor(textMuted)
				} else {
					if a.result.isStreaming {
						markdown.Stream(c, a.result.responseText, &a.result.mdOpts)
					} else {
						markdown.View(c, a.result.responseText, &a.result.mdOpts)
					}
				}

				// 多轮继续提问
				for i := range a.result.turns {
					t := a.result.turns[i]
					ui.Column(c).FillWidth().Gap(8).Margin(4, 0, 0, 0).Children(func() {
						ui.Row(c).FillWidth().Gap(9).Children(func() {
							ui.Box(c).Width(2.5).MinHeight(16).Radius(1.5).Background(accentCol.Alpha(0.8))
							ui.Text(c, t.Question).FontSize(12.5).FontWeight(500).TextColor(ui.RGBA(255, 255, 255, 0.72)).Grow(1)
						})
						if t.Answer == "" && t.Streaming {
							ui.Text(c, "正在思考...").FontSize(13).TextColor(textMuted)
						} else if t.Streaming {
							markdown.Stream(c, t.Answer, &a.result.mdOpts)
						} else {
							markdown.View(c, t.Answer, &a.result.mdOpts)
						}
					})
				}

				// 图标操作栏（对照原版图一：替换选中 | 插入下方 | 朗读 复制 重生成 | 赞 踩）
				if !a.result.isStreaming && a.result.latestAnswer() != "" {
					ui.Row(c).FillWidth().Gap(6).AlignItems(ui.Center).Margin(4, 0, 2, 0).Children(func() {
						if a.darkIconBtn(c, svgReplace, "替换选中文本", false) {
							txt := a.result.latestAnswer()
							hwnd := a.result.targetHwnd
							go PasteIntoWindow(hwnd, txt, false)
							a.flashResultToast("已替换")
						}
						if a.darkIconBtn(c, svgInsert, "插入到下方", false) {
							txt := a.result.latestAnswer()
							hwnd := a.result.targetHwnd
							go PasteIntoWindow(hwnd, txt, true)
							a.flashResultToast("已插入")
						}

						ui.Box(c).Size(1, 12).Background(ui.RGBA(255, 255, 255, 0.15)).Margin(0, 3)

						if a.darkIconBtn(c, svgSpeaker, "朗读", a.result.isSpeaking) {
							if a.result.isSpeaking {
								a.bridge.StopSpeak()
							} else {
								a.speakText(a.result.latestAnswer())
							}
						}
						if a.darkIconBtn(c, svgCopy, "复制", false) {
							mygo.Clipboard.WriteText(a.result.latestAnswer())
							a.flashResultToast("已复制")
						}
						if a.darkIconBtn(c, svgRefresh, "重新生成", false) {
							a.runInitialSkill(a.result.skill, a.result.selectedText, a.result.targetHwnd)
						}

						ui.Box(c).Size(1, 12).Background(ui.RGBA(255, 255, 255, 0.15)).Margin(0, 3)

						if a.darkIconBtn(c, svgThumbUp, "赞", a.result.thumbState == 1) {
							if a.result.thumbState == 1 {
								a.result.thumbState = 0
							} else {
								a.result.thumbState = 1
							}
						}
						if a.darkIconBtn(c, svgThumbDown, "踩", a.result.thumbState == -1) {
							if a.result.thumbState == -1 {
								a.result.thumbState = 0
							} else {
								a.result.thumbState = -1
							}
						}

						ui.Spacer(c)
						if a.result.toastMsg != "" {
							ui.Text(c, a.result.toastMsg).FontSize(11.5).TextColor(ui.Hex("#4ADE80"))
						}
					})
				}
			})
		})

		// 底部「继续提问」圆角输入框
		ui.Row(c).FillWidth().Padding(6, 14, 12, 14).Children(func() {
			ui.Row(c).FillWidth().Gap(8).AlignItems(ui.Center).Padding(5, 7, 5, 12).Radius(14).
				Background(ui.RGBA(255, 255, 255, 0.08)).Children(func() {
				inp := ui.TextInput(c, &a.result.followUpInput).Placeholder("继续提问").Grow(1)
				canSend := strings.TrimSpace(a.result.followUpInput) != "" && !a.result.isStreaming
				if inp.Submitted() && canSend {
					q := strings.TrimSpace(a.result.followUpInput)
					a.result.followUpInput = ""
					a.runFollowUp(q)
				}

				sendBg := ui.RGBA(255, 255, 255, 0.16)
				sendFg := ui.RGBA(255, 255, 255, 0.45)
				if canSend {
					sendBg = accentCol
					sendFg = ui.Hex("#FFFFFF")
				}
				sendBtn := ui.Box(c).Size(26, 26).Radius(13).Background(sendBg).Center().Cursor(ui.CursorPointer).Children(func() {
					ui.Icon(c, svgArrowUp).Size(13, 13).TextColor(sendFg)
				})
				if sendBtn.Clicked() && canSend {
					q := strings.TrimSpace(a.result.followUpInput)
					a.result.followUpInput = ""
					a.runFollowUp(q)
				}
			})
		})
	})
}

func (a *App) darkIconBtn(c *ui.Context, ic *ui.SVG, tip string, active bool) bool {
	fg := ui.RGBA(255, 255, 255, 0.68)
	if active {
		fg = ui.Hex("#3B82F6")
	}
	btn := ui.Box(c).Size(26, 26).Radius(6).Center().Cursor(ui.CursorPointer).Tooltip(tip).Children(func() {
		ui.Icon(c, ic).Size(14, 14).TextColor(fg)
	})
	if btn.Hovered() {
		btn.Background(ui.RGBA(255, 255, 255, 0.11))
	}
	return btn.Clicked()
}

func containsHan(s string) bool {
	for _, r := range s {
		if unicode.Is(unicode.Han, r) {
			return true
		}
	}
	return false
}
