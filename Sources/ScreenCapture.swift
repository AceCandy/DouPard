import Cocoa
import CoreGraphics
import ScreenCaptureKit

/// 屏幕截取 —— 使用 macOS 14+ ScreenCaptureKit，正确处理多屏与 Retina 坐标缩放。
@MainActor
enum ScreenCapture {

    /// 截取指定 CG 全局逻辑坐标所在的显示器区域，返回裁剪后的 CGImage
    static func captureRegion(_ cgRect: CGRect) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            // 优先匹配包含选区中心点的显示器
            let center = CGPoint(x: cgRect.midX, y: cgRect.midY)
            guard let display = content.displays.first(where: { $0.frame.contains(center) }) ?? content.displays.first else {
                return nil
            }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()

            // 计算物理像素缩放因子（Retina 为 2x）
            let backingScale: CGFloat = {
                if let match = NSScreen.screens.first(where: {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.displayID
                }) {
                    return match.backingScaleFactor
                }
                return NSScreen.main?.backingScaleFactor ?? 2.0
            }()

            // 计算相对于该显示器的局部区域（逻辑点）
            let localRect = CGRect(
                x: cgRect.minX - display.frame.minX,
                y: cgRect.minY - display.frame.minY,
                width: cgRect.width,
                height: cgRect.height
            ).intersection(CGRect(origin: .zero, size: display.frame.size))

            guard localRect.width >= 4, localRect.height >= 4 else { return nil }

            config.sourceRect = localRect
            config.width = max(1, Int(localRect.width * backingScale))
            config.height = max(1, Int(localRect.height * backingScale))
            config.showsCursor = false

            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            return nil
        }
    }
}
