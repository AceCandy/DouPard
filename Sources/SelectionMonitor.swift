import Cocoa
import CoreGraphics

struct SelectionEvent {
    /// 鼠标松开时的 Cocoa 全局坐标（左下角为原点，用于定位浮条）
    let cursorCocoaPoint: NSPoint
    /// 经过坐标翻转与最小高度补偿后的 CG 屏幕区域（左上角为原点，单位逻辑点，用于截图 OCR）
    let cgScreenRect: CGRect
    /// 是否由双击/三击选词触发（而非拖选）
    let isClickSelection: Bool
    /// 划词发生时的前台应用信息（用于黑名单判断与一键替换/插入回填）
    let sourceAppName: String?
    let sourceBundleId: String?
    let sourcePID: pid_t?
}

/// 全局鼠标选中监听 —— 捕获外部应用中的拖选与双击/三击选词。
final class SelectionMonitor {
    private var globalMonitor: Any?
    private var isDragging = false
    private var startCocoaPoint: NSPoint = .zero
    private var endCocoaPoint: NSPoint = .zero
    private var lastTriggerTime: TimeInterval = 0
    private var downPasteboardCount: Int = 0

    /// 内置截图与录屏工具忽略列表，避免拖选截图框时误触发划词或干扰剪贴板
    private static let ignoredBundleKeywords = [
        "screencapture", "snipaste", "pixpin", "xnip", "cleanshot",
        "shottr", "ishot", "flameshot", "lightshot", "monosnap", "skitch"
    ]

    var onSelectionFinished: ((SelectionEvent) -> Void)?

    func start() {
        guard globalMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.handle(event)
        }
    }

    private func handle(_ event: NSEvent) {
        // 忽略本应用处于前台时的鼠标操作，避免在设置页或豆包面板里拖选误触发
        if NSApp.isActive { return }

        let pt = NSEvent.mouseLocation

        switch event.type {
        case .leftMouseDown:
            isDragging = true
            startCocoaPoint = pt
            endCocoaPoint = pt
            downPasteboardCount = NSPasteboard.general.changeCount

        case .leftMouseDragged:
            guard isDragging else { return }
            endCocoaPoint = pt

        case .leftMouseUp:
            let wasDragging = isDragging
            isDragging = false
            endCocoaPoint = pt

            let dx = abs(endCocoaPoint.x - startCocoaPoint.x)
            let dy = abs(endCocoaPoint.y - startCocoaPoint.y)
            let dist = hypot(dx, dy)
            let isDoubleOrTripleClick = event.clickCount >= 2

            // 过滤普通单击与微小抖动
            guard (wasDragging && dist > 10) || isDoubleOrTripleClick else { return }

            // 若当前前台为截图/录屏工具则跳过
            let frontApp = NSWorkspace.shared.frontmostApplication
            let bidLower = (frontApp?.bundleIdentifier ?? "").lowercased()
            let nameLower = (frontApp?.localizedName ?? "").lowercased()
            if Self.ignoredBundleKeywords.contains(where: { bidLower.contains($0) || nameLower.contains($0) }) {
                return
            }

            // 防抖：250ms 内不重复触发（例如三击会紧跟双击）
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastTriggerTime > 0.25 else { return }
            lastTriggerTime = now

            let cgRect = makeCGRect(from: startCocoaPoint, to: endCocoaPoint, isClick: isDoubleOrTripleClick)
            let capturedDownCount = downPasteboardCount
            let result = SelectionEvent(
                cursorCocoaPoint: endCocoaPoint,
                cgScreenRect: cgRect,
                isClickSelection: isDoubleOrTripleClick,
                sourceAppName: frontApp?.localizedName,
                sourceBundleId: frontApp?.bundleIdentifier,
                sourcePID: frontApp?.processIdentifier
            )
            // 稍微延迟 85ms，让目标应用完成选区状态更新；若期间剪贴板已变化（例如截图完成写入图片），直接跳过
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.085) { [weak self] in
                if NSPasteboard.general.changeCount != capturedDownCount {
                    return
                }
                self?.onSelectionFinished?(result)
            }

        default:
            break
        }
    }

    /// 将 Cocoa 全局坐标（左下角原点）准确转换为 CG/ScreenCaptureKit 逻辑坐标（左上角原点），
    /// 并对单行水平拖选补充足够的垂直高度，避免 OCR 裁切不到文字。
    private func makeCGRect(from p1: NSPoint, to p2: NSPoint, isClick: Bool) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900

        if isClick {
            // 双击选词：以光标为中心取一个 240x56 的局部区域供 OCR 兜底
            let cgX = p2.x - 120
            let cgY = (primaryHeight - p2.y) - 28
            return CGRect(x: cgX, y: cgY, width: 240, height: 56)
        }

        let minX = min(p1.x, p2.x)
        let maxX = max(p1.x, p2.x)
        let minCocoaY = min(p1.y, p2.y)
        let maxCocoaY = max(p1.y, p2.y)

        // Cocoa maxY 对应 CG top (minY)
        var cgX = minX - 8
        var cgY = (primaryHeight - maxCocoaY) - 10
        var width = (maxX - minX) + 16
        var height = (maxCocoaY - minCocoaY) + 20

        // 单行水平划选时高度往往只有几个像素，补足到至少 48pt
        if height < 48 {
            let extra = (48 - height) / 2
            cgY -= extra
            height = 48
        }
        if width < 40 {
            let extra = (40 - width) / 2
            cgX -= extra
            width = 40
        }
        return CGRect(x: cgX, y: cgY, width: width, height: height)
    }

    func stop() {
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
            globalMonitor = nil
        }
    }
}
