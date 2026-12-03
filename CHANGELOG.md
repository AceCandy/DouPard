# Changelog

All notable changes to **DouPard (斗豹划词)** will be documented in this file.

## [4.2.4] - 2026-12-03

### Fixed
- **Deep screenshot & annotation compatibility fix (macOS & Windows)**:
  - **macOS**: Added `AXUIElementCopyElementAtPosition` click-target PID check (catches non-activating floating screenshot panels like **MSnip** `top.xy.msnip` and WeChat screenshot overlays even when `frontmostApplication` hasn't changed), active high-layer (`layer >= 18`) overlay detection via `CGWindowListCopyWindowInfo`, non-text system cursor suppression (`crosshair` / resize / hand), and lossless multi-type `NSPasteboardItem` backup/restore so screenshot images on the clipboard are never touched.
  - **Windows**: Upgraded overlay detection to multi-monitor + high-DPI `MonitorFromWindow` / `GetMonitorInfoW`, added window class name filtering (`snip`/`screenshot`/`overlay`/`mask`), and added `GetCursorInfo` suppression for crosshair, move (`IDC_SIZEALL`), resize (`IDC_SIZE*`), and hand cursors so resizing or annotating a screenshot selection is never interrupted by `Ctrl+C`.

## [4.2.3] - 2026-12-03

### Fixed
- **Fixed screenshot tool conflict (Windows & macOS)**:
  - Removed destructive sentinel clipboard writes and `Clipboard.Clear()` on Windows; switched to lossless `GetClipboardSequenceNumber()` detection plus full multi-format `transfer.Data.Snapshot()` backup/restore so screenshot images on the clipboard are never wiped.
  - Added automatic detection and exclusion for screenshot tools (`ScreenClippingHost`, `SnippingTool`, `Snipaste`, `PixPin`, `ShareX`, `Flameshot`, `Xnip`, etc.), borderless fullscreen topmost overlays, modifier-held drags, and drags where another app already wrote to the clipboard during release.
- **Fast single-shot daily check-in**: Prioritized `aid=497858` + `{}` (verified live: `code=0, checked_in=true, continuous_days=N`) ahead of desktop fallback params so daily check-in completes on the first request without `710010702` noise.

## [4.2.2] - 2026-12-03

### Fixed
- Fixed "系统错误" during daily check-in (`每日签到`) on both macOS and Windows:
  - Switched check-in/campaign API calls from Web `aid=497858` to Doubao Desktop `aid=582478` (`pc_version=2.38.20`).
  - Added `/alice/user/launch` + `/alice/ug/campaign/landing/get` discovery to retrieve the user's real `campaign_group_code` and check `chosen_type == 2` (`CompleteCheckinPage`), sending official `DailyCheckIn({ scene: campaignGroupCode || undefined })` payloads and checking `data.checked_in` + `continuous_days`.

## [4.2.1] - 2026-12-03

### Changed
- Rebuilt the **Windows 10/11 (x64)** edition from scratch using **Go + MyGo (v0.11.1)** native Direct3D 11 GPU UI + hidden WebView2 bridge:
  - Reduced Windows distribution package from ~70 MB (C# self-contained .NET 8) down to **~6.6 MB** (single zero-cgo executable, verified live on Windows 11).
  - Seamless hidden titlebar (`TitleBarHidden`), borderless generous-whitespace settings window, drag-and-drop skill reordering, native system tray icon, streaming Markdown result popover (`ui/markdown`), and full Doubao protocol parity (QR login, daily auto check-in, quick translate, SSE chat, neural WebSocket TTS).
  - Eliminated the WPF startup initialization crash that prevented the window and tray from appearing in `v4.2.0`.
- Added real Windows 11 screenshot to README and updated CI to cross-compile Windows with `go tool mygo build`.

## [4.2.0] - 2026-12-03

### Added
- Added native **Windows 10/11 (x64)** desktop edition (`windows/`, C# .NET 8 + WPF + WebView2) with full feature parity:
  - Global `WH_MOUSE_LL` selection monitor (no OS permission prompts required) and UI Automation + clipboard-safe `Ctrl+C` extractor.
  - Non-activating floating toolbar (`WS_EX_NOACTIVATE`) with **直观 / 极简** appearance, top-4 skills + overflow menu, and per-app disable list.
  - Dark native result popover with SSE streaming, pin toggle, replace/insert-below into target window, neural WebSocket TTS (`温柔桃子`), copy, regenerate, and multi-turn follow-up.
  - Borderless Settings UI with drag-and-drop skill reordering, custom `{selection}` skill editor, native QR login, daily auto check-in, system tray icon, and Windows startup toggle.
- Upgraded GitHub Actions workflow to build and publish both `DouPard-macos-arm64.zip` and `DouPard-windows-x64.zip` (with `.sha256` checksums) on every tag release.

## [4.1.0] - 2026-12-02

### Added
- Rebranded application to **斗豹划词 (DouPard)** (`local.doupard.select`).
- Integrated Doubao neural WebSocket TTS (`wss://ws-samantha.doubao.com/samantha/audio/tts`, default voice `zh_female_taozi_conversation_v4_wvae_bigtts`) with sentence-by-sentence AAC playback and high-quality local voice fallback.
- Added drag-and-drop reordering (`DragGripDots` + `SkillReorderDropDelegate`) in **技能管理** with seamless cross-section dragging between the primary 4 toolbar slots and the overflow menu.

### Fixed
- Fixed QR login post-confirmation race condition by navigating the hidden session context natively through `redirect_url` with awaited bridge mounting and multi-attempt profile polling.
- Fixed duplicate "额度" unit label in the account credit summary.

## [4.0.0] - 2026-12-02

### Added
- Redesigned multi-resolution macOS `AppIcon.icns` (`1024×1024`).
- Redesigned Settings UI following a borderless, generous-whitespace macOS aesthetic with a live interactive toolbar preview stage.
- Feature parity with official Doubao AI text selection: **直观 / 极简** toolbar styles, top-4 toolbar + overflow menu skill architecture, custom `{selection}` prompt skills, per-app blacklist, and inline **替换选中 / 插入下方** actions in the native result popover.

## [3.1.0] - 2026-12-02

### Changed
- Minimized permission footprint: removed redundant Input Monitoring permission and made Screen Recording strictly opt-in for image OCR.

## [3.0.0] - 2026-12-02

### Added
- Replaced web-wrapper popup with native dark frosted-glass `NativeResultPanel` (`NSPanel` + SwiftUI) streaming SSE completions with multi-turn follow-up.
- Added native QR login sheet, account profile sync, credit inquiry, and daily check-in (`每日签到`) via headless same-origin protocol bridge.
- Fixed permission status auto-refresh via `DistributedNotificationCenter` (`com.apple.accessibility.api`), App Nap inhibition, and live `SCShareableContent` probing.
