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

	procSetWindowsHookExW          = user32.NewProc("SetWindowsHookExW")
	procUnhookWindowsHookEx        = user32.NewProc("UnhookWindowsHookEx")
	procCallNextHookEx             = user32.NewProc("CallNextHookEx")
	procGetMessageW                = user32.NewProc("GetMessageW")
	procPostThreadMessageW         = user32.NewProc("PostThreadMessageW")
	procGetForegroundWindow        = user32.NewProc("GetForegroundWindow")
	procSetForegroundWindow        = user32.NewProc("SetForegroundWindow")
	procWindowFromPoint            = user32.NewProc("WindowFromPoint")
	procGetAncestor                = user32.NewProc("GetAncestor")
	procGetWindowThreadProcessId   = user32.NewProc("GetWindowThreadProcessId")
	procGetDoubleClickTime         = user32.NewProc("GetDoubleClickTime")
	procSendInput                  = user32.NewProc("SendInput")
	procGetWindowLongPtrW          = user32.NewProc("GetWindowLongPtrW")
	procSetWindowLongPtrW          = user32.NewProc("SetWindowLongPtrW")
	procGetWindowRect              = user32.NewProc("GetWindowRect")
	procMonitorFromWindow          = user32.NewProc("MonitorFromWindow")
	procGetMonitorInfoW            = user32.NewProc("GetMonitorInfoW")
	procGetClassNameW              = user32.NewProc("GetClassNameW")
	procGetCursorInfo              = user32.NewProc("GetCursorInfo")
	procLoadCursorW                = user32.NewProc("LoadCursorW")
	procGetClipboardSequenceNumber = user32.NewProc("GetClipboardSequenceNumber")
	procGetAsyncKeyState           = user32.NewProc("GetAsyncKeyState")
	procGetCurrentThreadId         = kernel32.NewProc("GetCurrentThreadId")
	procGetModuleHandleW           = kernel32.NewProc("GetModuleHandleW")
	procOpenProcess                = kernel32.NewProc("OpenProcess")
	procCloseHandle                = kernel32.NewProc("CloseHandle")
	procQueryFullProcessImageNameW = kernel32.NewProc("QueryFullProcessImageNameW")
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
	wsExLayered    = 0x00080000
	wsExNoActivate = 0x08000000
	gaRoot         = 2

	monitorDefaultToNearest = 2

	// Standard Windows cursor IDs
	idcCross    = 32515
	idcSizeNWSE = 32642
	idcSizeNESW = 32643
	idcSizeWE   = 32644
	idcSizeNS   = 32645
	idcSizeAll  = 32646
	idcNo       = 32648
	idcHand     = 32649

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

// 内置截图/录屏/系统浮层进程忽略名单，彻底杜绝划词与截图选区编辑冲突。
var builtInIgnoredProcesses = map[string]bool{
	"screenclippinghost":      true,
	"snippingtool":            true,
	"snipaste":                true,
	"msnip":                   true,
	"pixpin":                  true,
	"sharex":                  true,
	"flameshot":               true,
	"fscapture":               true,
	"picpick":                 true,
	"lightshot":               true,
	"greenshot":               true,
	"screentogif":             true,
	"xnip":                    true,
	"qqscreenshot":            true,
	"captura":                 true,
	"obs64":                   true,
	"shellexperiencehost":     true,
	"startmenuexperiencehost": true,
	"searchhost":              true,
	"lockapp":                 true,
	"dwm":                     true,
	"taskmgr":                 true,
}

var nonTextCursorsOnce sync.Once
var nonTextCursors map[uintptr]bool

func isNonTextWinCursor() bool {
	nonTextCursorsOnce.Do(func() {
		nonTextCursors = make(map[uintptr]bool)
		for _, id := range []uintptr{idcCross, idcSizeNWSE, idcSizeNESW, idcSizeWE, idcSizeNS, idcSizeAll, idcNo, idcHand} {
			h, _, _ := procLoadCursorW.Call(0, id)
			if h != 0 {
				nonTextCursors[h] = true
			}
		}
	})
	var ci cursorInfo
	ci.CbSize = uint32(unsafe.Sizeof(ci))
	r, _, _ := procGetCursorInfo.Call(uintptr(unsafe.Pointer(&ci)))
	if r == 0 || ci.HCursor == 0 {
		return false
	}
	return nonTextCursors[ci.HCursor]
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

type monitorInfo struct {
	CbSize    uint32
	RcMonitor winRect
	RcWork    winRect
	DwFlags   uint32
}

type cursorInfo struct {
	CbSize      uint32
	Flags       uint32
	HCursor     uintptr
	PtScreenPos winPoint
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

func getWindowClassName(hwnd uintptr) string {
	if hwnd == 0 {
		return ""
	}
	buf := make([]uint16, 128)
	n, _, _ := procGetClassNameW.Call(hwnd, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
	if n == 0 {
		return ""
	}
	return syscall.UTF16ToString(buf[:n])
}

// isScreenshotOverlayWindow 多显示器 + 高 DPI 兼容检测无边框全屏截图遮罩/工具栏（Snipaste / PixPin / 微信截图 / QQ截图 / Win+Shift+S 等）。
func isScreenshotOverlayWindow(hwnd uintptr) bool {
	if hwnd == 0 {
		return false
	}

	clsLower := strings.ToLower(getWindowClassName(hwnd))
	for _, kw := range []string{"snip", "screenshot", "screenclip", "pixpin", "capture", "mask", "overlay"} {
		if strings.Contains(clsLower, kw) {
			return true
		}
	}

	style, _, _ := procGetWindowLongPtrW.Call(hwnd, gwlStyle)
	ex, _, _ := procGetWindowLongPtrW.Call(hwnd, gwlExStyle)

	// 普通带标题栏的主窗口不是截图遮罩
	if (style & wsCaption) == wsCaption {
		return false
	}

	// 置顶工具窗口（截图浮条/标注栏）直接跳过
	if (ex&wsExTopmost) != 0 && (ex&wsExToolWindow) != 0 {
		return true
	}

	// 无标题栏的大面积弹窗/置顶/分层遮罩（按其所在真实显示器尺寸比对，兼容多屏和缩放）
	if (ex&wsExTopmost) == 0 && (style&wsPopup) == 0 && (ex&wsExLayered) == 0 {
		return false
	}

	var rc winRect
	if r, _, _ := procGetWindowRect.Call(hwnd, uintptr(unsafe.Pointer(&rc))); r == 0 {
		return false
	}
	hMon, _, _ := procMonitorFromWindow.Call(hwnd, monitorDefaultToNearest)
	if hMon == 0 {
		return false
	}
	var mi monitorInfo
	mi.CbSize = uint32(unsafe.Sizeof(mi))
	if r, _, _ := procGetMonitorInfoW.Call(hMon, uintptr(unsafe.Pointer(&mi))); r == 0 {
		return false
	}
	monW := int(mi.RcMonitor.Right - mi.RcMonitor.Left)
	monH := int(mi.RcMonitor.Bottom - mi.RcMonitor.Top)
	w := int(rc.Right - rc.Left)
	h := int(rc.Bottom - rc.Top)
	return monW > 0 && monH > 0 && w >= monW*85/100 && h >= monH*85/100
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
	for _, kw := range []string{"snip", "shot", "pixpin", "capture", "xnip"} {
		if strings.Contains(lower, kw) {
			return true
		}
	}
	if isScreenshotOverlayWindow(hwnd) {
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
			if isModifierHeld() || isNonTextWinCursor() || isIgnoredTargetWindow(hwndAtDown, m.ownPID) || isIgnoredTargetWindow(fgAtDown, m.ownPID) {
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
				if isModifierHeld() || isNonTextWinCursor() {
					break
				}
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
								// 若拖选期间剪贴板已变或光标处于非文本形态/截图遮罩出现，立即放弃
								if getClipboardSeq() != ev.ClipSeqDown || isNonTextWinCursor() {
									return
								}
								curFg, _, _ := procGetForegroundWindow.Call()
								if isIgnoredTargetWindow(curFg, m.ownPID) {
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

// ExtractSelectedText 使用 GetClipboardSequenceNumber 无损检测模拟 Ctrl+C，完整保留截图图片等所有剪贴板格式。
func ExtractSelectedText(keepInClipboard bool) string {
	prevData, readErr := mygo.Clipboard.Read()
	hasPrev := readErr == nil && len(prevData.Items()) > 0
	if hasPrev {
		prevData = prevData.Snapshot()
	}
	seqBefore := getClipboardSeq()

	sendCtrlKey(vkC)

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
