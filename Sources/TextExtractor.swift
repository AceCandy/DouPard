import Cocoa
import ApplicationServices
import CoreGraphics

enum ExtractedSource: String {
    case accessibility = "辅助功能"
    case clipboard = "剪贴板"
    case ocr = "截图 OCR"
}

struct ExtractionResult {
    let text: String
    let source: ExtractedSource
    let image: CGImage?
}

/// 智能三级文本提取器：
/// 1. 原生 Accessibility (AXSelectedText) —— 零延迟、不碰剪贴板
/// 2. 模拟 Cmd+C 安全读取（自动备份并恢复剪贴板，兼容 Chrome / Electron / PDF）
/// 3. ScreenCaptureKit + Vision OCR 兜底（兼容图片 / 不可选中文本）
@MainActor
enum TextExtractor {

    static func extract(event: SelectionEvent, mode: ExtractionMode, keepInClipboard: Bool) async -> ExtractionResult? {
        // 1 & 2: 文本级提取（smart 或 textOnly）
        if mode == .smart || mode == .textOnly {
            if AXIsProcessTrusted() {
                // Tier 1: 直接读 AXSelectedText
                if let axText = readAXSelectedText(), !axText.isEmpty {
                    if keepInClipboard {
                        copyToClipboard(axText)
                    }
                    return ExtractionResult(text: axText, source: .accessibility, image: nil)
                }

                // Tier 2: 模拟 Cmd+C 读 Electron / 浏览器 / PDF 选区
                if let clipText = await readViaSimulatedCopy(keepInClipboard: keepInClipboard), !clipText.isEmpty {
                    return ExtractionResult(text: clipText, source: .clipboard, image: nil)
                }
            }
        }

        // 3: OCR 兜底（smart 模式且有屏幕录制权限）
        if mode == .smart {
            // 纯双击若未通过文本读取到内容，避免误把屏幕大片无关区域拿去 OCR；拖选则执行 OCR
            if event.isClickSelection { return nil }
            guard CGPreflightScreenCaptureAccess() else { return nil }

            guard let img = await ScreenCapture.captureRegion(event.cgScreenRect) else { return nil }
            let lines = await OCREngine.recognize(image: img)
            let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { return nil }
            if keepInClipboard {
                copyToClipboard(joined)
            }
            return ExtractionResult(text: joined, source: .ocr, image: img)
        }

        return nil
    }

    // MARK: - Tier 1: Accessibility API
    private static func readAXSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObj)
        guard focusErr == .success, let focused = focusedObj else { return nil }
        let elem = focused as! AXUIElement

        var selectedObj: CFTypeRef?
        let selErr = AXUIElementCopyAttributeValue(elem, kAXSelectedTextAttribute as CFString, &selectedObj)
        if selErr == .success, let str = selectedObj as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    // MARK: - Tier 2: 安全模拟 Cmd+C
    private static func readViaSimulatedCopy(keepInClipboard: Bool) async -> String? {
        let pb = NSPasteboard.general
        let prevCount = pb.changeCount
        let prevString = pb.string(forType: .string)

        // 发送 Cmd+C（keyCode 8 = 'c'）
        guard let src = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: false) else {
            return nil
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)

        // 等待目标应用写入剪贴板（最多等 140ms）
        for _ in 0..<7 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if pb.changeCount != prevCount { break }
        }

        guard pb.changeCount != prevCount else { return nil }
        let copied = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)

        // 若用户未开启「自动保留剪贴板」，则恢复原先的文本剪贴板
        if !keepInClipboard, let prev = prevString {
            pb.clearContents()
            pb.setString(prev, forType: .string)
        }

        return (copied?.isEmpty == false) ? copied : nil
    }

    private static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
