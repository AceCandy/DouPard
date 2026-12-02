# Changelog

All notable changes to **DouPard (斗豹划词)** will be documented in this file.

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
