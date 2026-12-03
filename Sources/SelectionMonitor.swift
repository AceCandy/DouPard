import Cocoa
import CoreGraphics
import ApplicationServices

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

/// 全局鼠标选中监听 —— 捕获外部应用中的拖选与双击/三击选词，
/// 并内置 4 层截图/遮罩防冲突检测（覆盖 MSnip / Snipaste / PixPin / 微信截图 / 系统截屏等），
/// 确保截图框选、二次调整选区、标注操作绝不会被 Cmd+C 打断。
final class SelectionMonitor {
    private var globalMonitor: Any?
    private var isDragging = false
    private var downIgnored = false
    private var startCocoaPoint: NSPoint = .zero
    private var endCocoaPoint: NSPoint = .zero
    private var lastTriggerTime: TimeInterval = 0
    private var downPasteboardCount: Int = 0
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// 截图/录屏工具关键词（覆盖 MSnip top.xy.msnip、Snipaste、PixPin、Xnip、CleanShot、Shottr、iShot、系统截屏等）
    private static let screenshotKeywords = [
        "snip", "shot", "capture", "pixpin", "xnip", "skitch", "flameshot", "monosnap", "截屏", "截图"
    ]

    /// 系统常驻或透明手势穿透层（不视为截图遮罩）
    private static let passthroughOverlayOwners: Set<String> = [
        "window server", "dock", "程序坞", "control center", "控制中心",
        "systemuiserver", "spotlight", "notification center", "通知中心",
        "macstroke", "wetype", "微信输入法", "sogou", "doupard", "斗豹划词"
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
        if NSApp.isActive { return }

        let pt = NSEvent.mouseLocation

        switch event.type {
        case .leftMouseDown:
            if shouldSuppressAt(cocoaPoint: pt, modifiers: event.modifierFlags) {
                isDragging = false
                downIgnored = true
                return
            }
            isDragging = true
            downIgnored = false
            startCocoaPoint = pt
            endCocoaPoint = pt
            downPasteboardCount = NSPasteboard.general.changeCount

        case .leftMouseDragged:
            guard isDragging && !downIgnored else { return }
            endCocoaPoint = pt

        case .leftMouseUp:
            let wasDragging = isDragging && !downIgnored
            isDragging = false
            downIgnored = false
            endCocoaPoint = pt

            guard wasDragging || event.clickCount >= 2 else { return }

            let dx = abs(endCocoaPoint.x - startCocoaPoint.x)
            let dy = abs(endCocoaPoint.y - startCocoaPoint.y)
            let dist = hypot(dx, dy)
            let isDoubleOrTripleClick = event.clickCount >= 2

            // 过滤普通单击与微小抖动
            guard (wasDragging && dist > 10) || isDoubleOrTripleClick else { return }

            // 松手时再次检测截图遮罩、光标形态与目标进程，防止选区调整/标注被打断
            if shouldSuppressAt(cocoaPoint: endCocoaPoint, modifiers: event.modifierFlags) {
                return
            }

            // 防抖：250ms 内不重复触发（例如三击会紧跟双击）
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastTriggerTime > 0.25 else { return }
            lastTriggerTime = now

            let frontApp = NSWorkspace.shared.frontmostApplication
            let cgRect = makeCGRect(from: startCocoaPoint, to: endCocoaPoint, isClick: isDoubleOrTripleClick)
            let capturedDownCount = downPasteboardCount
            let capturedEndPoint = endCocoaPoint
            let result = SelectionEvent(
                cursorCocoaPoint: endCocoaPoint,
                cgScreenRect: cgRect,
                isClickSelection: isDoubleOrTripleClick,
                sourceAppName: frontApp?.localizedName,
                sourceBundleId: frontApp?.bundleIdentifier,
                sourcePID: frontApp?.processIdentifier
            )

            // 延迟 90ms 待目标应用更新选区；若期间剪贴板已变化或出现截图遮罩则立即跳过
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                guard let self else { return }
                if NSPasteboard.general.changeCount != capturedDownCount {
                    return
                }
                if self.hasActiveScreenshotOverlay(near: capturedEndPoint) {
                    return
                }
                self.onSelectionFinished?(result)
            }

        default:
            break
        }
    }

    // MARK: - 4 层截图与非文本拖拽防冲突检测
    private func shouldSuppressAt(cocoaPoint: NSPoint, modifiers: NSEvent.ModifierFlags) -> Bool {
        // 1. 按住 Command / Control / Option 拖拽通常用于框选/快捷键/绘图
        if !modifiers.intersection([.command, .control, .option]).isEmpty {
            return true
        }

        // 2. 非文本光标（十字准星、抓手、缩放双向箭头）直接放行，绝不发 Cmd+C
        if isNonTextSystemCursor() {
            return true
        }

        // 3. 前台应用本身是截图工具
        let frontApp = NSWorkspace.shared.frontmostApplication
        if isScreenshotApp(frontApp) {
            return true
        }

        // 4. 检测鼠标实际落点所属进程（覆盖 MSnip / 微信截图等不抢前台焦点的悬浮面板！）
        let cgPt = cocoaToCGPoint(cocoaPoint)
        if let pidUnderCursor = pidAtScreenPoint(cgPt) {
            if pidUnderCursor == ownPID {
                return true
            }
            if let appUnderCursor = NSRunningApplication(processIdentifier: pidUnderCursor) {
                if isScreenshotApp(appUnderCursor) {
                    return true
                }
                // 鼠标落在非前台应用的独立悬浮层上（如 MSnip / 微信截图遮罩），绝不发送 Cmd+C
                if let frontPID = frontApp?.processIdentifier, pidUnderCursor != frontPID {
                    return true
                }
            }
        }

        // 5. 检查屏幕上是否存在活跃的高层级截图遮罩窗口（layer >= 18）
        if hasActiveScreenshotOverlay(near: cocoaPoint) {
            return true
        }

        return false
    }

    private func isScreenshotApp(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        let bid = (app.bundleIdentifier ?? "").lowercased()
        let name = (app.localizedName ?? "").lowercased()
        return Self.screenshotKeywords.contains { bid.contains($0) || name.contains($0) }
    }

    private func isNonTextSystemCursor() -> Bool {
        guard let curData = NSCursor.currentSystem?.image.tiffRepresentation else { return false }
        let nonTextCursors: [NSCursor] = [
            .crosshair, .openHand, .closedHand,
            .resizeLeftRight, .resizeUpDown,
            .resizeLeft, .resizeRight, .resizeUp, .resizeDown
        ]
        for c in nonTextCursors {
            if c.image.tiffRepresentation == curData {
                return true
            }
        }
        return false
    }

    private func pidAtScreenPoint(_ cgPoint: CGPoint) -> pid_t? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var element: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(systemWide, Float(cgPoint.x), Float(cgPoint.y), &element)
        guard err == .success, let el = element else { return nil }
        var pid: pid_t = 0
        if AXUIElementGetPid(el, &pid) == .success && pid > 0 {
            return pid
        }
        return nil
    }

    private func hasActiveScreenshotOverlay(near cocoaPoint: NSPoint) -> Bool {
        let cgPt = cocoaToCGPoint(cocoaPoint)
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        for w in list {
            let layer = w["kCGWindowLayer"] as? Int ?? 0
            // 只看悬浮/遮罩高层级窗口（排除底层普通窗口和系统极高穿透层如 MacStroke/输入法）
            guard layer >= 18 && layer < 2_000_000_000 else { continue }

            let alpha = w["kCGWindowAlpha"] as? Double ?? 1.0
            guard alpha > 0.01 else { continue }

            let owner = (w["kCGWindowOwnerName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ownerLower = owner.lowercased()
            if ownerLower.isEmpty || Self.passthroughOverlayOwners.contains(ownerLower) {
                continue
            }

            guard let bDict = w["kCGWindowBounds"] as? [String: Any],
                  let x = bDict["X"] as? Double,
                  let y = bDict["Y"] as? Double,
                  let width = bDict["Width"] as? Double,
                  let height = bDict["Height"] as? Double else {
                continue
            }

            // 忽略折叠隐藏的极细条（如 MSnip 空闲时 Height=2）
            guard width >= 120 && height >= 80 else { continue }

            // 规则 A：任何截图软件当前展开了可见高层级窗口（如 MSnip 截图/标注中）
            if Self.screenshotKeywords.contains(where: { ownerLower.contains($0) }) {
                return true
            }

            // 规则 B：任意非系统应用在当前鼠标位置上方覆盖了大面积高层级遮罩（如微信/QQ/飞书/钉钉截图选区层）
            let rect = CGRect(x: x, y: y, width: width, height: height)
            if width >= 300 && height >= 200 && rect.contains(cgPt) {
                return true
            }
        }
        return false
    }

    private func cocoaToCGPoint(_ cocoaPoint: NSPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900
        return CGPoint(x: cocoaPoint.x, y: primaryHeight - cocoaPoint.y)
    }

    /// 将 Cocoa 全局坐标（左下角原点）准确转换为 CG/ScreenCaptureKit 逻辑坐标（左上角原点），
    /// 并对单行水平拖选补充足够的垂直高度，避免 OCR 裁切不到文字。
    private func makeCGRect(from p1: NSPoint, to p2: NSPoint, isClick: Bool) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900

        if isClick {
            let cgX = p2.x - 120
            let cgY = (primaryHeight - p2.y) - 28
            return CGRect(x: cgX, y: cgY, width: 240, height: 56)
        }

        let minX = min(p1.x, p2.x)
        let maxX = max(p1.x, p2.x)
        let minCocoaY = min(p1.y, p2.y)
        let maxCocoaY = max(p1.y, p2.y)

        var cgX = minX - 8
        var cgY = (primaryHeight - maxCocoaY) - 10
        var width = (maxX - minX) + 16
        var height = (maxCocoaY - minCocoaY) + 20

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
