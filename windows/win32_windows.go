//go:build windows

package main

import (
	"math"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"github.com/egoist/mygo"
)

var (
	user32   = syscall.NewLazyDLL("user32.dll")
	kernel32 = syscall.NewLazyDLL("kernel32.dll")

	procSetWindowsHookExW            = user32.NewProc("SetWindowsHookExW")
	procUnhookWindowsHookEx          = user32.NewProc("UnhookWindowsHookEx")
	procCallNextHookEx               = user32.NewProc("CallNextHookEx")
	procGetMessageW                  = user32.NewProc("GetMessageW")
	procPostThreadMessageW           = user32.NewProc("PostThreadMessageW")
	procGetForegroundWindow          = user32.NewProc("GetForegroundWindow")
	procSetForegroundWindow          = user32.NewProc("SetForegroundWindow")
	procWindowFromPoint              = user32.NewProc("WindowFromPoint")
	procGetAncestor                  = user32.NewProc("GetAncestor")
	procGetWindowThreadProcessId     = user32.NewProc("GetWindowThreadProcessId")
	procGetDoubleClickTime           = user32.NewProc("GetDoubleClickTime")
	procSendInput                    = user32.NewProc("SendInput")
	procGetWindowLongPtrW            = user32.NewProc("GetWindowLongPtrW")
	procSetWindowLongPtrW            = user32.NewProc("SetWindowLongPtrW")
	procGetWindowRect                = user32.NewProc("GetWindowRect")
	procGetSystemMetrics             = user32.NewProc("GetSystemMetrics")
	procGetClipboardSequenceNumber   = user32.NewProc("GetClipboardSequenceNumber")
	procGetAsyncKeyState             = user32.NewProc("GetAsyncKeyState")
	procGetCurrentThreadId           = kernel32.NewProc("GetCurrentThreadId")
	procGetModuleHandleW             = kernel32.NewProc("GetModuleHandleW")
	procOpenProcess                  = kernel32.NewProc("OpenProcess")
	procCloseHandle                  = kernel32.NewProc("CloseHandle")
	procQueryFullProcessImageNameW   = kernel32.NewProc("QueryFullProcessImageNameW")
)

const (
	whMouseLL      = 14
	wmLButtonDown  = 0x0201
	wmLButtonUp    = 0x0202
	wmRButtonDown  = 0x0204
	wmQuit         = 0x0012
	gwlStyle       = ^uintptr(15) // -16
	gwlExStyle     = ^uintptr(19) // -20
	wsPopup        = 0x80000000
	wsCaption      = 0x00C00000
	wsExTopmost    = 0x00000008
	wsExToolWindow = 0x00000080
	wsExNoActivate = 0x08000000
	gaRoot         = 2

	smCxScreen = 0
	smCyScreen = 1

	inputKeyboard = 1
	keyEventKeyUp = 0x0002
	vkControl     = 0x11
	vkMenu        = 0x12 // Alt
	vkLWin        = 0x5B
	vkRWin        = 0x5C
	vkReturn      = 0x0D
	vkRight       = 0x27
	vkC           = 0x43
	vkV           = 0x56

	processQueryLimitedInformation = 0x1000
)

// 内置截图工具、录屏与系统浮层进程忽略名单，彻底杜绝划词钩子与截图工具冲突。
var builtInIgnoredProcesses = map[string]bool{
	"screenclippinghost":   true,
	"snippingtool":         true,
	"snipaste":             true,
	"pixpin":               true,
	"sharex":               true,
	"flameshot":            true,
	"fscapture":            true,
	"picpick":              true,
	"lightshot":            true,
	"greenshot":            true,
	"screentogif":          true,
	"xnip":                 true,
	"qqscreenshot":         true,
	"captura":              true,
	"obs64":                true,
	"shellexperiencehost":  true,
	"startmenuexperiencehost": true,
	"searchhost":           true,
	"lockapp":              true,
	"dwm":                  true,
	"taskmgr":              true,
}

type winPoint struct {
	X int32
	Y int32
}

type winRect struct {
	Left   int32
	Top    int32
	Right  int32
	Bottom int32
}

type msllHookStruct struct {
	Pt          winPoint
	MouseData   uint32
	Flags       uint32
	Time        uint32
	DwExtraInfo uintptr
}

type winMsg struct {
	Hwnd    uintptr
	Message uint32
	WParam  uintptr
	LParam  uintptr
	Time    uint32
	Pt      winPoint
}

type keybdInput struct {
	WVk         uint16
	WScan       uint16
	DwFlags     uint32
	Time        uint32
	DwExtraInfo uintptr
}

// INPUT struct on amd64 Windows is 40 bytes (4-byte type + 4-byte pad + 32-byte union).
type winInput struct {
	Type uint32
	_    uint32
	Ki   keybdInput
	_    [8]byte
}

type SelectionEvent struct {
	ScreenX     int
	ScreenY     int
	SourceHwnd  uintptr
	ProcessName string
	DisplayName string
	DoubleClick bool
	ClipSeqDown uint32
}

type WinSelectionMonitor struct {
	mu           sync.Mutex
	hookThreadID uint32
	ownPID       uint32

	isDragging      bool
	downPt          winPoint
	downClipSeq     uint32
	downIgnored     bool
	lastUpTick      int64
	lastUpPt        winPoint
	lastTriggerTick int64

	OnSelection       func(SelectionEvent)
	OnGlobalMouseDown func(x, y int)
}

var activeMonitor *WinSelectionMonitor

func NewWinSelectionMonitor() *WinSelectionMonitor {
	return &WinSelectionMonitor{
		ownPID: uint32(os.Getpid()),
	}
}

func (m *WinSelectionMonitor) Start() {
	activeMonitor = m
	go func() {
		runtime.LockOSThread()
		defer runtime.UnlockOSThread()

		tid, _, _ := procGetCurrentThreadId.Call()
		m.mu.Lock()
		m.hookThreadID = uint32(tid)
		m.mu.Unlock()

		mod, _, _ := procGetModuleHandleW.Call(0)
		cb := syscall.NewCallback(lowLevelMouseProc)
		hook, _, _ := procSetWindowsHookExW.Call(whMouseLL, cb, mod, 0)
		if hook == 0 {
			return
		}
		defer procUnhookWindowsHookEx.Call(hook)

		var msg winMsg
		for {
			ret, _, _ := procGetMessageW.Call(uintptr(unsafe.Pointer(&msg)), 0, 0, 0)
			if int32(ret) <= 0 {
				break
			}
		}
	}()
}

func (m *WinSelectionMonitor) Stop() {
	m.mu.Lock()
	tid := m.hookThreadID
	m.hookThreadID = 0
	m.mu.Unlock()
	if tid != 0 {
		procPostThreadMessageW.Call(uintptr(tid), wmQuit, 0, 0)
	}
}

func getClipboardSeq() uint32 {
	r, _, _ := procGetClipboardSequenceNumber.Call()
	return uint32(r)
}

func isModifierHeld() bool {
	for _, vk := range []uintptr{vkControl, vkMenu, vkLWin, vkRWin} {
		state, _, _ := procGetAsyncKeyState.Call(vk)
		if (state & 0x8000) != 0 {
			return true
		}
	}
	return false
}

func rootWindowAt(pt winPoint) uintptr {
	hwnd, _, _ := procWindowFromPoint.Call(packPoint(pt))
	if hwnd == 0 {
		return 0
	}
	root, _, _ := procGetAncestor.Call(hwnd, gaRoot)
	if root != 0 {
		return root
	}
	return hwnd
}

// isFullscreenOverlay 检测无边框置顶全屏遮罩窗（绝大多数截图工具如 Snipaste / PixPin / 微信截图 / Win+Shift+S 均使用此类覆盖层）。
func isFullscreenOverlay(hwnd uintptr) bool {
	if hwnd == 0 {
		return false
	}
	ex, _, _ := procGetWindowLongPtrW.Call(hwnd, gwlExStyle)
	if (ex & wsExTopmost) == 0 {
		return false
	}
	style, _, _ := procGetWindowLongPtrW.Call(hwnd, gwlStyle)
	// 普通有标题栏的置顶应用不算截图遮罩
	if (style & wsCaption) == wsCaption {
		return false
	}
	var rc winRect
	r, _, _ := procGetWindowRect.Call(hwnd, uintptr(unsafe.Pointer(&rc)))
	if r == 0 {
		return false
	}
	sw, _, _ := procGetSystemMetrics.Call(smCxScreen)
	sh, _, _ := procGetSystemMetrics.Call(smCyScreen)
	w := int(rc.Right - rc.Left)
	h := int(rc.Bottom - rc.Top)
	return sw > 0 && sh > 0 && w >= int(sw)*90/100 && h >= int(sh)*90/100
}

func isIgnoredTargetWindow(hwnd uintptr, ownPID uint32) bool {
	if hwnd == 0 {
		return false
	}
	procName, pid := getWindowProcessInfo(hwnd)
	if pid == ownPID {
		return true
	}
	lower := strings.ToLower(procName)
	if builtInIgnoredProcesses[lower] {
		return true
	}
	if strings.Contains(lower, "snip") || strings.Contains(lower, "screenshot") || strings.Contains(lower, "pixpin") {
		return true
	}
	if isFullscreenOverlay(hwnd) {
		return true
	}
	return false
}

func lowLevelMouseProc(nCode int, wParam uintptr, lParam uintptr) uintptr {
	m := activeMonitor
	if nCode >= 0 && m != nil {
		info := (*msllHookStruct)(unsafe.Pointer(lParam))
		pt := info.Pt

		if wParam == wmLButtonDown || wParam == wmRButtonDown {
			if m.OnGlobalMouseDown != nil {
				go m.OnGlobalMouseDown(int(pt.X), int(pt.Y))
			}
		}

		switch wParam {
		case wmLButtonDown:
			hwndAtDown := rootWindowAt(pt)
			fgAtDown, _, _ := procGetForegroundWindow.Call()
			if isModifierHeld() || isIgnoredTargetWindow(hwndAtDown, m.ownPID) || isIgnoredTargetWindow(fgAtDown, m.ownPID) {
				m.isDragging = false
				m.downIgnored = true
			} else {
				m.isDragging = true
				m.downIgnored = false
				m.downPt = pt
				m.downClipSeq = getClipboardSeq()
			}

		case wmLButtonUp:
			if m.isDragging && !m.downIgnored {
				m.isDragging = false
				if isModifierHeld() {
					break
				}
				// 检查松开鼠标时命中的窗口，避免松手落在截图遮罩/自身窗口上
				hwndAtUp := rootWindowAt(pt)
				if isIgnoredTargetWindow(hwndAtUp, m.ownPID) {
					break
				}

				now := time.Now().UnixMilli()
				dx := float64(pt.X - m.downPt.X)
				dy := float64(pt.Y - m.downPt.Y)
				dist := math.Hypot(dx, dy)

				dblRaw, _, _ := procGetDoubleClickTime.Call()
				dblMs := int64(dblRaw)
				if dblMs < 300 {
					dblMs = 450
				}
				isDouble := (now-m.lastUpTick) <= dblMs &&
					math.Abs(float64(pt.X-m.lastUpPt.X)) <= 6 &&
					math.Abs(float64(pt.Y-m.lastUpPt.Y)) <= 6

				m.lastUpTick = now
				m.lastUpPt = pt

				if (dist > 10 || isDouble) && (now-m.lastTriggerTick) > 260 {
					m.lastTriggerTick = now
					fg, _, _ := procGetForegroundWindow.Call()
					if isIgnoredTargetWindow(fg, m.ownPID) {
						break
					}
					procName, pid := getWindowProcessInfo(fg)
					if pid != m.ownPID {
						ev := SelectionEvent{
							ScreenX:     int(pt.X),
							ScreenY:     int(pt.Y),
							SourceHwnd:  fg,
							ProcessName: procName,
							DisplayName: procName,
							DoubleClick: isDouble,
							ClipSeqDown: m.downClipSeq,
						}
						if m.OnSelection != nil {
							go func() {
								time.Sleep(85 * time.Millisecond)
								// 若拖选期间或松手瞬间剪贴板已被其他工具（如截图软件）写入，立即跳过，绝不干扰！
								if getClipboardSeq() != ev.ClipSeqDown {
									return
								}
								m.OnSelection(ev)
							}()
						}
					}
				}
			}
			m.isDragging = false
			m.downIgnored = false
		}
	}
	ret, _, _ := procCallNextHookEx.Call(0, uintptr(nCode), wParam, lParam)
	return ret
}

func packPoint(pt winPoint) uintptr {
	return uintptr(uint32(pt.X)) | (uintptr(uint32(pt.Y)) << 32)
}

func getWindowProcessInfo(hwnd uintptr) (string, uint32) {
	if hwnd == 0 {
		return "", 0
	}
	var pid uint32
	procGetWindowThreadProcessId.Call(hwnd, uintptr(unsafe.Pointer(&pid)))
	if pid == 0 {
		return "", 0
	}
	hProc, _, _ := procOpenProcess.Call(processQueryLimitedInformation, 0, uintptr(pid))
	if hProc == 0 {
		return "", pid
	}
	defer procCloseHandle.Call(hProc)

	buf := make([]uint16, 512)
	size := uint32(len(buf))
	r, _, _ := procQueryFullProcessImageNameW.Call(
		hProc, 0,
		uintptr(unsafe.Pointer(&buf[0])),
		uintptr(unsafe.Pointer(&size)),
	)
	if r == 0 || size == 0 {
		return "", pid
	}
	fullPath := syscall.UTF16ToString(buf[:size])
	base := filepath.Base(fullPath)
	return strings.TrimSuffix(base, filepath.Ext(base)), pid
}

func MakeWindowNonActivating(hwnd uintptr) {
	if hwnd == 0 {
		return
	}
	ex, _, _ := procGetWindowLongPtrW.Call(hwnd, gwlExStyle)
	ex |= wsExNoActivate | wsExToolWindow
	procSetWindowLongPtrW.Call(hwnd, gwlExStyle, ex)
}

func sendCtrlKey(vk uint16) {
	inputs := []winInput{
		{Type: inputKeyboard, Ki: keybdInput{WVk: vkControl}},
		{Type: inputKeyboard, Ki: keybdInput{WVk: vk}},
		{Type: inputKeyboard, Ki: keybdInput{WVk: vk, DwFlags: keyEventKeyUp}},
		{Type: inputKeyboard, Ki: keybdInput{WVk: vkControl, DwFlags: keyEventKeyUp}},
	}
	procSendInput.Call(
		uintptr(len(inputs)),
		uintptr(unsafe.Pointer(&inputs[0])),
		unsafe.Sizeof(inputs[0]),
	)
}

func sendSingleKey(vk uint16) {
	inputs := []winInput{
		{Type: inputKeyboard, Ki: keybdInput{WVk: vk}},
		{Type: inputKeyboard, Ki: keybdInput{WVk: vk, DwFlags: keyEventKeyUp}},
	}
	procSendInput.Call(
		uintptr(len(inputs)),
		uintptr(unsafe.Pointer(&inputs[0])),
		unsafe.Sizeof(inputs[0]),
	)
}

// ExtractSelectedText 使用 GetClipboardSequenceNumber 无损检测模拟 Ctrl+C：
// 1) 不再写入 sentinel 占位文本，也不会清空剪贴板，彻底保护截图图片/文件等剪贴板数据；
// 2) 若 Ctrl+C 未产生新选区，原剪贴板纹丝不动；
// 3) 若产生新选区且未勾选「自动复制」，通过 transfer.Data 完整恢复原先的剪贴板（含图片与文本）。
func ExtractSelectedText(keepInClipboard bool) string {
	// 备份原剪贴板多格式数据（支持图片/HTML/纯文本），使用 Snapshot 保留真实字节
	prevData, readErr := mygo.Clipboard.Read()
	hasPrev := readErr == nil && len(prevData.Items()) > 0
	if hasPrev {
		prevData = prevData.Snapshot()
	}
	seqBefore := getClipboardSeq()

	sendCtrlKey(vkC)

	// 最长等待 120ms，每 20ms 检查序列号是否变化
	changed := false
	for i := 0; i < 6; i++ {
		time.Sleep(20 * time.Millisecond)
		if getClipboardSeq() != seqBefore {
			changed = true
			break
		}
	}
	if !changed {
		return ""
	}

	copied := strings.TrimSpace(mygo.Clipboard.ReadText())
	if !keepInClipboard && hasPrev {
		_ = mygo.Clipboard.Write(prevData)
	}
	return copied
}

// PasteIntoWindow 将结果回填到原前台窗口（替换当前选中文本，或插入到选区下方）。
func PasteIntoWindow(targetHwnd uintptr, text string, insertBelow bool) {
	if text == "" {
		return
	}
	prevData, readErr := mygo.Clipboard.Read()
	hasPrev := readErr == nil && len(prevData.Items()) > 0
	if hasPrev {
		prevData = prevData.Snapshot()
	}
	mygo.Clipboard.WriteText(text)

	if targetHwnd != 0 {
		procSetForegroundWindow.Call(targetHwnd)
	}
	time.Sleep(130 * time.Millisecond)

	if insertBelow {
		sendSingleKey(vkRight)
		time.Sleep(25 * time.Millisecond)
		sendSingleKey(vkReturn)
		time.Sleep(25 * time.Millisecond)
	}
	sendCtrlKey(vkV)
	time.Sleep(240 * time.Millisecond)

	if hasPrev {
		_ = mygo.Clipboard.Write(prevData)
	}
}
