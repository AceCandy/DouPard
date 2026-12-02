import Cocoa
import SwiftUI

/// 主设置窗口 —— 托管 SwiftUI 的 SettingsView，保证窗口美观、按钮可点、必定前置显示。
@MainActor
final class MainWindowController: NSWindowController {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "斗豹划词"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.minSize = NSSize(width: 720, height: 560)
        win.isReleasedWhenClosed = false
        win.center()

        let hosting = NSHostingController(rootView: SettingsView(model: model))
        win.contentViewController = hosting

        super.init(window: win)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showForeground() {
        model.refreshPermissions(forceScreenProbe: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
