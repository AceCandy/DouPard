//go:build windows

package main

import (
	"fmt"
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
	procGetWindowThreadProcessId   = user32.NewProc("GetWindowThreadProcessId")
	procGetDoubleClickTime         = user32.NewProc("GetDoubleClickTime")
	procSendInput                  = user32.NewProc("SendInput")
	procGetWindowLongPtrW          = user32.NewProc("GetWindowLongPtrW")
	procSetWindowLongPtrW          = user32.NewProc("SetWindowLongPtrW")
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
	gwlExStyle     = ^uintptr(19) // -20
	wsExToolWindow = 0x00000080
	wsExNoActivate = 0x08000000

	inputKeyboard = 1
	keyEventKeyUp = 0x0002
	vkControl     = 0x11
	vkReturn      = 0x0D
	vkRight       = 0x27
	vkC           = 0x43
	vkV           = 0x56

	processQueryLimitedInformation = 0x1000
)

type winPoint struct {
	X int32
	Y int32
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
}

type WinSelectionMonitor struct {
	mu           sync.Mutex
	hookThreadID uint32
	ownPID       uint32

	isDragging      bool
	downPt          winPoint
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
			if !isPointInOwnProcess(pt, m.ownPID) {
				m.isDragging = true
				m.downPt = pt
			} else {
				m.isDragging = false
			}

		case wmLButtonUp:
			if m.isDragging {
				m.isDragging = false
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
					procName, pid := getWindowProcessInfo(fg)
					if pid != m.ownPID {
						ev := SelectionEvent{
							ScreenX:     int(pt.X),
							ScreenY:     int(pt.Y),
							SourceHwnd:  fg,
							ProcessName: procName,
							DisplayName: procName,
							DoubleClick: isDouble,
						}
						if m.OnSelection != nil {
							go func() {
								time.Sleep(75 * time.Millisecond)
								m.OnSelection(ev)
							}()
						}
					}
				}
			}
		}
	}
	ret, _, _ := procCallNextHookEx.Call(0, uintptr(nCode), wParam, lParam)
	return ret
}

func packPoint(pt winPoint) uintptr {
	return uintptr(uint32(pt.X)) | (uintptr(uint32(pt.Y)) << 32)
}

func isPointInOwnProcess(pt winPoint, ownPID uint32) bool {
	hwnd, _, _ := procWindowFromPoint.Call(packPoint(pt))
	if hwnd == 0 {
		return false
	}
	var pid uint32
	procGetWindowThreadProcessId.Call(hwnd, uintptr(unsafe.Pointer(&pid)))
	return pid == ownPID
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

// ExtractSelectedText 安全模拟 Ctrl+C 读取任意应用选中文本，并在读取后自动恢复原剪贴板。
func ExtractSelectedText(keepInClipboard bool) string {
	saved := mygo.Clipboard.ReadText()
	sentinel := fmt.Sprintf("__DOUPARD_PROBE_%d__", time.Now().UnixNano())
	mygo.Clipboard.WriteText(sentinel)

	sendCtrlKey(vkC)
	time.Sleep(115 * time.Millisecond)

	cur := mygo.Clipboard.ReadText()
	copied := ""
	if cur != "" && cur != sentinel {
		copied = strings.TrimSpace(cur)
	}

	if !keepInClipboard {
		if saved != "" {
			mygo.Clipboard.WriteText(saved)
		} else {
			mygo.Clipboard.Clear()
		}
	}
	return copied
}

// PasteIntoWindow 将结果回填到原前台窗口（替换当前选中文本，或插入到选区下方）。
func PasteIntoWindow(targetHwnd uintptr, text string, insertBelow bool) {
	if text == "" {
		return
	}
	saved := mygo.Clipboard.ReadText()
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

	if saved != "" {
		mygo.Clipboard.WriteText(saved)
	}
}
