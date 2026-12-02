import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case selection = "AI 划词"
    case skills = "技能管理"
    case account = "豆包账号"
    case general = "通用"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .selection: return "sparkles"
        case .skills: return "square.grid.2x2"
        case .account: return "person.crop.circle"
        case .general: return "gearshape"
        }
    }
}

/// 极简「去线留白」原生 macOS 设置窗口：
/// - 取消所有嵌套边框、硬分隔线和解释性副文案，依靠留白、温和表面色差和对齐层级本身表达结构
/// - 完整对齐豆包官方「AI 划词」能力：工具栏实时模拟预览、直观/极简外观、前4项展示与排序、自定义技能、禁用应用列表
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var selectedTab: SettingsTab
    @State private var editingSkill: SelectionSkill? = nil
    @State private var showAddSkillSheet: Bool = false
    @State private var showOCRDrawer: Bool = false
    @State private var showLogsDrawer: Bool = false
    @State private var draggingSkillId: String? = nil

    init(model: AppModel, initialTab: SettingsTab = .selection) {
        self.model = model
        _selectedTab = State(initialValue: initialTab)
    }

    private let surface = Color.primary.opacity(0.036)
    private let surfaceRaised = Color(nsColor: .windowBackgroundColor)
    private let accent = Color(red: 0.16, green: 0.45, blue: 0.98)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            detailArea
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 720, idealWidth: 760, minHeight: 560, idealHeight: 600)
        .background(surfaceRaised)
        .sheet(isPresented: $model.showQRLoginSheet, onDismiss: {
            model.onCancelQRLogin?()
        }) {
            QRLoginSheetView(model: model)
        }
        .sheet(isPresented: $showAddSkillSheet) {
            SkillEditorSheet(
                existing: nil,
                onSave: { name, icon, prompt in
                    model.saveCustomSkill(existingId: nil, name: name, icon: icon, promptTemplate: prompt)
                    showAddSkillSheet = false
                },
                onCancel: { showAddSkillSheet = false }
            )
        }
        .sheet(item: $editingSkill) { skill in
            SkillEditorSheet(
                existing: skill,
                onSave: { name, icon, prompt in
                    model.saveCustomSkill(existingId: skill.id, name: name, icon: icon, promptTemplate: prompt)
                    editingSkill = nil
                },
                onCancel: { editingSkill = nil }
            )
        }
    }

    // MARK: - 左侧通透导航栏（无边界硬线，仅柔和材质区分）
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 品牌区：直接使用原生高亮 AppIcon（保留 icns 自带的 macOS squircle 比例与阴影）
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 34, height: 34)

                Text("斗豹划词")
                    .font(.system(size: 14.5, weight: .semibold))
            }
            .padding(.horizontal, 14)
            .padding(.top, 46)
            .padding(.bottom, 20)

            VStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    sidebarRow(tab)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            // 底部账号入口（无多余横线，纯留白分隔）
            sidebarFooter
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
        }
        .frame(width: 196)
        .background(SidebarMaterialBackdrop())
    }

    private func sidebarRow(_ tab: SettingsTab) -> some View {
        let active = (selectedTab == tab)
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.icon)
                    .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? accent : .secondary)
                    .frame(width: 18)
                Text(tab.rawValue)
                    .font(.system(size: 13, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? .primary : .secondary)
                Spacer()
                if tab == .general && !model.isCorePermissionGranted {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                } else if tab == .account && model.userProfile.isLoggedIn && !model.checkedInToday {
                    Circle().fill(accent).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? Color.primary.opacity(0.065) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var sidebarFooter: some View {
        Button {
            selectedTab = .account
            if !model.userProfile.isLoggedIn {
                model.showQRLoginSheet = true
                model.onStartQRLogin?()
            }
        } label: {
            HStack(spacing: 10) {
                avatarCircle(url: model.userProfile.avatarURL, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.userProfile.isLoggedIn ? model.userProfile.nickname : "登录豆包")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if model.userProfile.isLoggedIn {
                        Text(model.checkedInToday ? "已签到" : "去签到")
                            .font(.system(size: 11))
                            .foregroundStyle(model.checkedInToday ? .secondary : accent)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 右侧纯白留白画布
    private var detailArea: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                switch selectedTab {
                case .selection:
                    selectionPage
                case .skills:
                    skillsPage
                case .account:
                    accountPage
                case .general:
                    generalPage
                }
            }
            .padding(.horizontal, 38)
            .padding(.top, 46)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(surfaceRaised)
    }

    // MARK: - Tab 1: AI 划词（实时工具栏预览 + 去线留白控件 + 禁用应用列表）
    private var selectionPage: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .center) {
                Text("AI 划词")
                    .font(.system(size: 22, weight: .semibold))
                Spacer()
                if !model.isCorePermissionGranted {
                    Button {
                        model.requestAccessibility()
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                            Text("开启辅助功能")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.11), in: Capsule())
                        .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
            }

            // 所见即所得：直接展示「划选“你好”弹出悬浮工具栏」的真实交互预览（替代一切文字解释）
            toolbarLivePreview

            // 核心开关：无边框无横线，纯间距对齐
            VStack(spacing: 6) {
                cleanToggleRow("选中文本时显示工具栏", isOn: $model.enabled)

                cleanControlRow("外观") {
                    Picker("", selection: $model.toolbarAppearance) {
                        ForEach(ToolbarAppearance.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                cleanControlRow("自动收起") {
                    HStack(spacing: 10) {
                        Slider(value: $model.toolbarAutoHideSeconds, in: 3...15, step: 1)
                            .frame(width: 112)
                        Text("\(Int(model.toolbarAutoHideSeconds))s")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 24, alignment: .trailing)
                    }
                }

                cleanToggleRow("自动复制选中内容", isOn: $model.autoCopy)
            }

            // 禁用应用列表（对齐豆包原版：disable_app）
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("已禁用的应用")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("添加应用") {
                        pickAppToDisable()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accent)
                    .buttonStyle(.plain)
                }

                if model.disabledApps.isEmpty {
                    Text("无")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    VStack(spacing: 6) {
                        ForEach(model.disabledApps) { entry in
                            HStack(spacing: 10) {
                                appIconImage(bundleId: entry.bundleId)
                                    .frame(width: 20, height: 20)
                                Text(entry.name)
                                    .font(.system(size: 13))
                                Spacer()
                                Button {
                                    model.enableApp(bundleId: entry.bundleId)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    /// 交互式划词工具栏舞台：点击任意技能直接打开原生深色毛玻璃结果小窗预览
    private var toolbarLivePreview: some View {
        VStack(spacing: 18) {
            // 模拟被划选的文本
            Text("你好")
                .font(.system(size: 14))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))

            // 真实悬浮工具栏样式预览（点击即体验）
            HStack(spacing: 3) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
                    .padding(.leading, 4)
                    .padding(.trailing, 2)

                ForEach(model.primaryToolbarSkills) { skill in
                    Button {
                        model.onPreviewSkill?(skill)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: skill.icon)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(skill.id == "ask_doubao" ? accent : .primary)
                            if model.toolbarAppearance == .intuitive {
                                Text(skill.name)
                                    .font(.system(size: 12, weight: skill.id == "ask_doubao" ? .semibold : .regular))
                                    .foregroundStyle(skill.id == "ask_doubao" ? accent : .primary)
                            }
                        }
                        .padding(.horizontal, model.toolbarAppearance == .intuitive ? 8 : 7)
                        .padding(.vertical, 5)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("点击预览「\(skill.name)」")
                }

                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: Color.black.opacity(0.08), radius: 12, y: 4)
            )
            .opacity(model.enabled ? 1.0 : 0.42)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Tab 2: 技能管理（前 4 项工具栏 + 下拉菜单 + 排序 + 自定义技能）
    private var skillsPage: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center) {
                Text("技能管理")
                    .font(.system(size: 22, weight: .semibold))
                Spacer()
                Button {
                    showAddSkillSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("添加技能")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(accent, in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            // 前 4 个显示在工具栏
            skillSection(title: "工具栏（前 4 项）", items: Array(model.skills.prefix(4)))

            // 其余收纳在下拉菜单
            if model.skills.count > 4 {
                skillSection(title: "更多菜单", items: Array(model.skills.dropFirst(4)))
            }
        }
    }

    private func skillSection(title: String, items: [SelectionSkill]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                ForEach(items) { skill in
                    let isDragging = (draggingSkillId == skill.id)
                    HStack(spacing: 12) {
                        // 6 点拖拽把手（支持整行直接拖动排序，可跨分区拖入/拖出工具栏）
                        DragGripDots()
                            .foregroundStyle(.tertiary)

                        Image(systemName: skill.icon)
                            .font(.system(size: 13.5))
                            .foregroundStyle(skill.isEnabled ? accent : .secondary)
                            .frame(width: 20)

                        Text(skill.name)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(skill.isEnabled ? .primary : .secondary)

                        Spacer()

                        if !skill.isBuiltIn {
                            Button {
                                editingSkill = skill
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)

                            Button {
                                model.deleteSkill(id: skill.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                        }

                        Toggle("", isOn: Binding(
                            get: { skill.isEnabled },
                            set: { _ in model.toggleSkill(id: skill.id) }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isDragging ? accent.opacity(0.10) : surface)
                    )
                    .opacity(isDragging ? 0.62 : 1.0)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onDrag {
                        draggingSkillId = skill.id
                        return NSItemProvider(object: skill.id as NSString)
                    }
                    .onDrop(
                        of: [UTType.plainText],
                        delegate: SkillReorderDropDelegate(
                            targetId: skill.id,
                            draggingId: $draggingSkillId,
                            model: model
                        )
                    )
                }
            }
        }
    }

    // MARK: - Tab 3: 豆包账号与每日签到（极简留白）
    private var accountPage: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("豆包账号")
                .font(.system(size: 22, weight: .semibold))

            // 账号主体块
            HStack(spacing: 16) {
                avatarCircle(url: model.userProfile.avatarURL, size: 52)

                if model.userProfile.isLoggedIn {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.userProfile.nickname)
                            .font(.system(size: 16, weight: .semibold))
                        Text("额度 \(model.creditSummary)")
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.onRefreshAccount?()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.05), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Button("退出") {
                        model.onLogoutAccount?()
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                    .buttonStyle(.plain)
                } else {
                    Text("未登录")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("扫码登录") {
                        model.showQRLoginSheet = true
                        model.onStartQRLogin?()
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(accent, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 签到块
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    Text("每日签到")
                        .font(.system(size: 13.5))
                    if model.checkedInToday {
                        Text(model.checkInStatusText)
                            .font(.system(size: 12))
                            .foregroundStyle(.green)
                    } else if model.userProfile.isLoggedIn && !model.checkInStatusText.isEmpty && model.checkInStatusText != "未签到" {
                        Text(model.checkInStatusText)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.onPerformCheckIn?()
                    } label: {
                        if model.isCheckingIn {
                            ProgressView().controlSize(.small).scaleEffect(0.7)
                        } else {
                            Text(model.checkedInToday ? "已签到" : "立即签到")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5)
                    .background(model.checkedInToday ? Color.primary.opacity(0.06) : accent, in: Capsule())
                    .foregroundStyle(model.checkedInToday ? Color.secondary : Color.white)
                    .buttonStyle(.plain)
                    .disabled(model.isCheckingIn || !model.userProfile.isLoggedIn)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                cleanToggleRow("启动时自动签到", isOn: $model.autoCheckInOnLaunch)
            }

            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.engineReady ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(model.engineReady ? "服务已连接" : "连接中")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("安全验证") {
                    model.onOpenVerifyFallback?()
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Tab 4: 通用（唯一必需辅助功能 + 显示位置 + 折叠 OCR & 日志）
    private var generalPage: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("通用")
                .font(.system(size: 22, weight: .semibold))

            // 权限块（无多余说明文案）
            VStack(spacing: 6) {
                HStack {
                    Text("辅助功能")
                        .font(.system(size: 13.5))
                    Spacer()
                    if model.axGranted {
                        HStack(spacing: 5) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text("已开启")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Button("去开启") {
                            model.requestAccessibility()
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(accent, in: Capsule())
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                cleanControlRow("取词模式") {
                    Picker("", selection: $model.extractionMode) {
                        ForEach(ExtractionMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                // 仅当选择「智能 OCR」时自然显现屏幕录制开关，日常保持零干扰
                if model.extractionMode == .smart {
                    HStack {
                        Text("屏幕录制（图片 OCR）")
                            .font(.system(size: 13.5))
                        Spacer()
                        if model.screenGranted {
                            HStack(spacing: 5) {
                                Circle().fill(Color.green).frame(width: 6, height: 6)
                                Text("已开启")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Button("去开启") {
                                model.requestScreenCapture()
                            }
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .foregroundStyle(.primary)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            // 显示位置
            VStack(spacing: 6) {
                cleanToggleRow("菜单栏图标", isOn: $model.showMenuBarIcon)
                cleanToggleRow("程序坞图标", isOn: $model.showDockIcon)
            }

            // 底部轻量操作行
            HStack(spacing: 16) {
                Button("重启应用") { model.relaunchApp() }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)

                Button("访达定位") { model.revealAppInFinder() }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)

                Spacer()

                Button(showLogsDrawer ? "隐藏日志" : "运行日志") {
                    withAnimation(.easeOut(duration: 0.16)) { showLogsDrawer.toggle() }
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            if showLogsDrawer {
                VStack(alignment: .leading, spacing: 6) {
                    if model.logLines.isEmpty {
                        Text("暂无日志").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                    } else {
                        ForEach(Array(model.logLines.suffix(18).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    // MARK: - 极简无边框行构造器
    private func cleanToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13.5))
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func cleanControlRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13.5))
            Spacer()
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func avatarCircle(url: String, size: CGFloat) -> some View {
        Group {
            if let u = URL(string: url), !url.isEmpty {
                AsyncImage(url: u) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Color.primary.opacity(0.07))
                }
            } else {
                ZStack {
                    Circle().fill(Color.primary.opacity(0.07))
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.42))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private func appIconImage(bundleId: String) -> some View {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return AnyView(Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path)).resizable().scaledToFit())
        }
        return AnyView(Image(systemName: "app.fill").foregroundStyle(.secondary))
    }

    private func pickAppToDisable() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let bid = bundle.bundleIdentifier {
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            model.disableApp(bundleId: bid, name: name)
        }
    }
}

// MARK: - 自定义技能编辑弹窗（对齐豆包原版：名称 + 图标 + {selection} 提示词）
private struct SkillEditorSheet: View {
    let existing: SelectionSkill?
    let onSave: (String, String, String) -> Void
    let onCancel: () -> Void

    @State private var name: String = ""
    @State private var icon: String = "sparkles"
    @State private var prompt: String = ""

    private let accent = Color(red: 0.16, green: 0.45, blue: 0.98)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(existing == nil ? "添加技能" : "编辑技能")
                .font(.system(size: 16, weight: .semibold))

            TextField("技能名称", text: $name)
                .textFieldStyle(.roundedBorder)

            // 图标选择行
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                ForEach(SelectionSkill.customIconOptions, id: \.self) { sym in
                    Button {
                        icon = sym
                    } label: {
                        Image(systemName: sym)
                            .font(.system(size: 14))
                            .frame(width: 34, height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(icon == sym ? accent.opacity(0.16) : Color.primary.opacity(0.05))
                            )
                            .foregroundStyle(icon == sym ? accent : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("提示词（使用 {selection} 代表选中文字）")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextEditor(text: $prompt)
                    .font(.system(size: 13))
                    .frame(height: 92)
                    .padding(6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                Button("保存") {
                    onSave(name, icon, prompt)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(canSave ? accent : Color.primary.opacity(0.1), in: Capsule())
                .foregroundStyle(canSave ? .white : .secondary)
                .buttonStyle(.plain)
                .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onAppear {
            if let existing {
                name = existing.name
                icon = existing.icon
                prompt = existing.promptTemplate
            } else {
                prompt = "请帮我分析以下内容：\n{selection}"
            }
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private struct SidebarMaterialBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - 原生扫码登录弹窗
struct QRLoginSheetView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text("扫码登录")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button {
                    model.showQRLoginSheet = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 204, height: 204)
                    .shadow(color: .black.opacity(0.06), radius: 14, y: 4)

                switch model.qrState {
                case .idle, .loading:
                    ProgressView()
                case .ready(_, let base64):
                    if let img = decodeBase64Image(base64) {
                        Image(nsImage: img)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 178, height: 178)
                    }
                case .scanned:
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(.green)
                        Text("请在手机确认")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.black)
                    }
                case .confirmed:
                    ProgressView()
                case .expired(let reason), .failed(let reason):
                    VStack(spacing: 10) {
                        Text(reason)
                            .font(.system(size: 12))
                            .foregroundStyle(.black)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                        Button("刷新") { model.onStartQRLogin?() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
            }

            Text("手机豆包 / 抖音扫一扫")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                Button("刷新") { model.onStartQRLogin?() }
                    .font(.system(size: 12))
                    .buttonStyle(.link)
                Button("安全验证") {
                    model.showQRLoginSheet = false
                    model.onOpenVerifyFallback?()
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .buttonStyle(.link)
            }
        }
        .padding(24)
        .frame(width: 310)
    }

    private func decodeBase64Image(_ raw: String) -> NSImage? {
        let cleaned = raw
            .replacingOccurrences(of: "data:image/png;base64,", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard let data = Data(base64Encoded: cleaned) else { return nil }
        return NSImage(data: data)
    }
}

// MARK: - 6 点拖拽把手图标
private struct DragGripDots: View {
    var body: some View {
        VStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
            }
        }
        .frame(width: 12, height: 16)
    }
}

// MARK: - 实时跨区拖拽排序委托
private struct SkillReorderDropDelegate: DropDelegate {
    let targetId: String
    @Binding var draggingId: String?
    let model: AppModel

    func dropEntered(info: DropInfo) {
        guard let fromId = draggingId, fromId != targetId else { return }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
            model.reorderSkill(fromId: fromId, toId: targetId)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingId = nil
        return true
    }

    func dropExited(info: DropInfo) {}
}
