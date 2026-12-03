//go:build !windows

package main

type SelectionEvent struct {
	ScreenX     int
	ScreenY     int
	SourceHwnd  uintptr
	ProcessName string
	DisplayName string
	DoubleClick bool
}

type WinSelectionMonitor struct {
	OnSelection       func(SelectionEvent)
	OnGlobalMouseDown func(x, y int)
}

func NewWinSelectionMonitor() *WinSelectionMonitor                  { return &WinSelectionMonitor{} }
func (m *WinSelectionMonitor) Start()                               {}
func (m *WinSelectionMonitor) Stop()                                {}
func MakeWindowNonActivating(hwnd uintptr)                          {}
func ExtractSelectedText(keepInClipboard bool) string               { return "" }
func PasteIntoWindow(targetHwnd uintptr, text string, below bool)   {}
