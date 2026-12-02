import Cocoa
import SwiftUI

/// 仿豆包桌面端 AI 划词悬浮工具条：
/// - 直观（图标+文字）与极简（紧凑纯图标）两种外观
/// - 前 4 项技能直接展示，其余技能收纳进「更多」下拉菜单
/// - 右侧内置禁用菜单：在此应用中禁用 / 全局禁用 / 自定义设置
@MainActor
final class FloatingToolbarPanel {
    private var panel: NSPanel?
    private var dismissTimer: Timer?
    private var outsideClickMonitor: Any?
    private var keyMonitor: Any?

    func show(
        near cocoaPoint: NSPoint,
        text: String,
        sourceAppName: String?,
        sourceBundleId: String?,
        primarySkills: [SelectionSkill],
        overflowSkills: [SelectionSkill],
        appearance: ToolbarAppearance,
        autoHideSeconds: Double,
        onSkill: @escaping (SelectionSkill, String) -> Void,
        onDisableForApp: @escaping (String, String) -> Void,
        onDisableGlobally: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        dismiss()

        let view = FloatingToolbarView(
            primarySkills: primarySkills,
            overflowSkills: overflowSkills,
            appearance: appearance,
            sourceAppName: sourceAppName,
            onSelectSkill: { [weak self] skill in
                self?.dismiss()
                onSkill(skill, text)
            },
            onDisableForApp: { [weak self] in
                self?.dismiss()
                if let bid = sourceBundleId, let name = sourceAppName {
                    onDisableForApp(bid, name)
                }
            },
            onDisableGlobally: { [weak self] in
                self?.dismiss()
                onDisableGlobally()
            },
            onOpenSettings: { [weak self] in
                self?.dismiss()
                onOpenSettings()
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let size = NSSize(width: max(fitting.width, 160), height: max(fitting.height, 38))

        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.contentView = hosting

        let screenFrame = NSScreen.screens.first(where: { $0.frame.contains(cocoaPoint) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = cocoaPoint.x - size.width / 2
        var y = cocoaPoint.y + 14
        if y + size.height > screenFrame.maxY - 8 {
            y = cocoaPoint.y - size.height - 16
        }
        x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - size.width - 8))
        y = max(screenFrame.minY + 8, min(y, screenFrame.maxY - size.height - 8))

        p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        self.panel = p

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) {
                Task { @MainActor in self.dismiss() }
            }
        }

        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in self?.dismiss() }
            }
        }

        if autoHideSeconds > 0 {
            dismissTimer = Timer.scheduledTimer(withTimeInterval: autoHideSeconds, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.dismiss() }
            }
        }
    }

    func dismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m); outsideClickMonitor = nil }
        if let k = keyMonitor { NSEvent.removeMonitor(k); keyMonitor = nil }
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct FloatingToolbarView: View {
    let primarySkills: [SelectionSkill]
    let overflowSkills: [SelectionSkill]
    let appearance: ToolbarAppearance
    let sourceAppName: String?
    let onSelectSkill: (SelectionSkill) -> Void
    let onDisableForApp: () -> Void
    let onDisableGlobally: () -> Void
    let onOpenSettings: () -> Void

    @State private var hoveredID: String?

    private let brand = Color(red: 0.16, green: 0.45, blue: 0.98)

    var body: some View {
        HStack(spacing: 2) {
            // 应用微标
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 25, height: 25)
                .padding(.leading, 4)
                .padding(.trailing, 2)

            // 前 4 个主技能
            ForEach(primarySkills) { skill in
                skillButton(skill)
            }

            // 其余技能收纳下拉菜单 + 禁用选项
            Menu {
                if !overflowSkills.isEmpty {
                    ForEach(overflowSkills) { skill in
                        Button {
                            onSelectSkill(skill)
                        } label: {
                            Label(skill.name, systemImage: skill.icon)
                        }
                    }
                    Divider()
                }
                if let appName = sourceAppName, !appName.isEmpty {
                    Button("在「\(appName)」中禁用") {
                        onDisableForApp()
                    }
                }
                Button("全局禁用") {
                    onDisableGlobally()
                }
                Divider()
                Button("自定义设置...") {
                    onOpenSettings()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        Circle().fill(hoveredID == "more" ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { hoveredID = $0 ? "more" : nil }
            .padding(.trailing, 4)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 3)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThickMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                )
        )
        .fixedSize()
    }

    private func skillButton(_ skill: SelectionSkill) -> some View {
        let hovered = (hoveredID == skill.id)
        let isLead = (skill.id == "ask_doubao")
        return Button {
            onSelectSkill(skill)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: skill.icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isLead ? brand : .primary)
                if appearance == .intuitive {
                    Text(skill.name)
                        .font(.system(size: 12, weight: isLead ? .semibold : .medium))
                        .foregroundStyle(isLead ? brand : .primary)
                }
            }
            .padding(.horizontal, appearance == .intuitive ? 8 : 7)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(hovered ? (isLead ? brand.opacity(0.14) : Color.primary.opacity(0.08)) : Color.clear)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(skill.name)
        .onHover { hoveredID = $0 ? skill.id : nil }
    }
}
