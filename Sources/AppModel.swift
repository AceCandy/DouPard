import SwiftUI
import AppKit
import CoreGraphics
import ApplicationServices
import ScreenCaptureKit

enum ExtractionMode: String, CaseIterable, Identifiable {
    case textOnly = "textOnly"
    case smart = "smart"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .textOnly: return "选中文本"
        case .smart: return "智能 OCR"
        }
    }
}

enum ToolbarAppearance: String, CaseIterable, Identifiable, Codable {
    case intuitive = "intuitive"
    case minimal = "minimal"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .intuitive: return "直观"
        case .minimal: return "极简"
        }
    }
}

enum SkillBehavior: String, Codable, Equatable {
    case aiPrompt
    case translate
    case speak
    case copy
}

struct SelectionSkill: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var icon: String
    var promptTemplate: String
    var behavior: SkillBehavior
    var isEnabled: Bool
    var isBuiltIn: Bool

    var popoverTitle: String {
        switch id {
        case "ask_doubao": return "这里是我的回答"
        case "translate": return "这里是我的翻译"
        case "explain": return "这里是我的解释"
        case "summarize": return "这里是我的总结"
        case "search": return "AI 搜索结果"
        case "polish": return "这里是我的润色"
        default: return name
        }
    }

    func buildPrompt(for text: String, targetLang: String = "自动") -> String {
        if id == "translate" || behavior == .translate {
            if targetLang == "英文" {
                return "请将以下内容翻译为地道自然的英文，仅输出译文：\n\n\(text)"
            } else if targetLang == "中文" {
                return "请将以下内容翻译为流畅准确的中文，仅输出译文：\n\n\(text)"
            }
            return "请将以下内容准确翻译为中文（若原文已是中文则翻译为英文），保持原意流畅自然，直接输出译文：\n\n\(text)"
        }
        if promptTemplate.contains("{selection}") {
            return promptTemplate.replacingOccurrences(of: "{selection}", with: text)
        }
        if promptTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return "\(promptTemplate)\n\n\(text)"
    }

    static let builtInDefaults: [SelectionSkill] = [
        SelectionSkill(
            id: "ask_doubao",
            name: "问问豆包",
            icon: "sparkles",
            promptTemplate: "{selection}",
            behavior: .aiPrompt,
            isEnabled: true,
            isBuiltIn: true
        ),
        SelectionSkill(
            id: "translate",
            name: "翻译",
            icon: "character.book.closed",
            promptTemplate: "请将以下内容准确翻译为中文（若原文已是中文则翻译为英文）：\n\n{selection}",
            behavior: .translate,
            isEnabled: true,
            isBuiltIn: true
        ),
        SelectionSkill(
            id: "explain",
            name: "解释",
            icon: "lightbulb",
            promptTemplate: "请用清晰简洁的中文解释以下内容的含义、要点与语境：\n\n{selection}",
            behavior: .aiPrompt,
            isEnabled: true,
            isBuiltIn: true
        ),
        SelectionSkill(
            id: "summarize",
            name: "总结",
            icon: "text.alignleft",
            promptTemplate: "请简明扼要地总结以下内容的核心要点：\n\n{selection}",
            behavior: .aiPrompt,
            isEnabled: true,
            isBuiltIn: true
        ),
        SelectionSkill(
            id: "search",
            name: "AI 搜索",
            icon: "globe",
            promptTemplate: "请结合最新背景信息，全面检索并梳理以下主题的核心事实、来源与关键结论：\n\n{selection}",
            behavior: .aiPrompt,
            isEnabled: true,
            isBuiltIn: true
        ),
        SelectionSkill(
            id: "polish",
            name: "润色",
            icon: "wand.and.stars",
            promptTemplate: "请帮我润色优化以下文字，使其表达更流畅自然，直接给出润色结果：\n\n{selection}",
            behavior: .aiPrompt,
            isEnabled: true,
            isBuiltIn: true
        ),
        SelectionSkill(
            id: "read",
            name: "朗读",
            icon: "speaker.wave.2",
            promptTemplate: "",
            behavior: .speak,
            isEnabled: true,
            isBuiltIn: true
        ),
        SelectionSkill(
            id: "copy",
            name: "复制",
            icon: "doc.on.doc",
            promptTemplate: "",
            behavior: .copy,
            isEnabled: true,
            isBuiltIn: true
        )
    ]

    static let customIconOptions: [String] = [
        "sparkles", "pencil.and.outline", "doc.text", "magnifyingglass",
        "chevron.left.forwardslash.chevron.right", "bolt", "book", "bubble.left",
        "checkmark.seal", "list.bullet", "globe", "lightbulb"
    ]
}

struct DisabledAppEntry: Identifiable, Codable, Equatable {
    var id: String { bundleId }
    let bundleId: String
    let name: String
}

struct DoubaoUserProfile: Equatable {
    var userId: String = ""
    var nickname: String = ""
    var avatarURL: String = ""
    var isLoggedIn: Bool { !userId.isEmpty }
}

enum QRLoginState: Equatable {
    case idle
    case loading
    case ready(token: String, imageBase64: String)
    case scanned
    case confirmed
    case expired(String)
    case failed(String)
}

/// 应用状态中枢 —— 完整对齐豆包官方「AI 划词」能力集 + 原生账号签到 + 实时权限检测。
@MainActor
final class AppModel: ObservableObject {
    // ── 核心开关与行为 ──
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "ds_enabled")
            onEnabledChanged?(enabled)
        }
    }
    @Published var toolbarAppearance: ToolbarAppearance {
        didSet { UserDefaults.standard.set(toolbarAppearance.rawValue, forKey: "ds_toolbarAppearance") }
    }
    @Published var autoCopy: Bool {
        didSet { UserDefaults.standard.set(autoCopy, forKey: "ds_autoCopy") }
    }
    @Published var autoCheckInOnLaunch: Bool {
        didSet { UserDefaults.standard.set(autoCheckInOnLaunch, forKey: "ds_autoCheckIn") }
    }
    @Published var extractionMode: ExtractionMode {
        didSet { UserDefaults.standard.set(extractionMode.rawValue, forKey: "ds_extractionMode") }
    }
    @Published var showMenuBarIcon: Bool {
        didSet {
            UserDefaults.standard.set(showMenuBarIcon, forKey: "ds_showMenuBarIcon")
            onMenuBarVisibilityChanged?(showMenuBarIcon)
        }
    }
    @Published var showDockIcon: Bool {
        didSet {
            UserDefaults.standard.set(showDockIcon, forKey: "ds_showDockIcon")
            onDockVisibilityChanged?(showDockIcon)
        }
    }
    @Published var toolbarAutoHideSeconds: Double {
        didSet { UserDefaults.standard.set(toolbarAutoHideSeconds, forKey: "ds_toolbarAutoHide") }
    }

    // ── AI 划词技能管理（排序 + 前 4 项工具栏展示 + 其余收纳下拉 + 自定义技能）──
    @Published var skills: [SelectionSkill] {
        didSet { persistSkills() }
    }

    // ── 禁用此功能的应用黑名单 ──
    @Published var disabledApps: [DisabledAppEntry] {
        didSet { persistDisabledApps() }
    }

    // ── 系统权限（唯一必需：辅助功能；可选扩展：屏幕录制 OCR）──
    @Published var axGranted: Bool = false
    @Published var screenGranted: Bool = false
    @Published var lastPermissionCheckTime: String = ""

    // ── 豆包原生账号与签到状态 ──
    @Published var engineReady: Bool = false
    @Published var userProfile: DoubaoUserProfile = DoubaoUserProfile()
    @Published var creditSummary: String = "—"
    @Published var checkInStatusText: String = "未签到"
    @Published var checkedInToday: Bool = false
    @Published var isCheckingIn: Bool = false
    @Published var qrState: QRLoginState = .idle
    @Published var showQRLoginSheet: Bool = false

    // ── 运行状态与日志 ──
    @Published var statusText: String = "已就绪"
    @Published var lastSelectedPreview: String = ""
    @Published var logLines: [String] = []

    // ── 外部动作回调 ──
    var onStartQRLogin: (() -> Void)?
    var onCancelQRLogin: (() -> Void)?
    var onLogoutAccount: (() -> Void)?
    var onRefreshAccount: (() -> Void)?
    var onPerformCheckIn: (() -> Void)?
    var onOpenVerifyFallback: (() -> Void)?
    var onPreviewSkill: ((SelectionSkill) -> Void)?
    var onPermissionsChanged: ((Bool) -> Void)?
    var onEnabledChanged: ((Bool) -> Void)?
    var onMenuBarVisibilityChanged: ((Bool) -> Void)?
    var onDockVisibilityChanged: ((Bool) -> Void)?

    private var permTimer: Timer?
    private var appNapActivity: NSObjectProtocol?
    private var screenProbeInFlight = false
    private var lastScreenProbeTime: Date = .distantPast

    var isCorePermissionGranted: Bool { axGranted }

    var enabledSkills: [SelectionSkill] {
        skills.filter { $0.isEnabled }
    }

    /// 前 4 个已启用技能直接显示在划词工具栏上（对齐官方豆包规则）
    var primaryToolbarSkills: [SelectionSkill] {
        Array(enabledSkills.prefix(4))
    }

    /// 其余已启用技能自动收纳到工具栏「更多」下拉菜单
    var overflowToolbarSkills: [SelectionSkill] {
        Array(enabledSkills.dropFirst(4))
    }

    init() {
        let ud = UserDefaults.standard
        self.enabled = ud.object(forKey: "ds_enabled") as? Bool ?? true
        self.autoCopy = ud.object(forKey: "ds_autoCopy") as? Bool ?? false
        self.autoCheckInOnLaunch = ud.object(forKey: "ds_autoCheckIn") as? Bool ?? true
        self.showMenuBarIcon = ud.object(forKey: "ds_showMenuBarIcon") as? Bool ?? true
        self.showDockIcon = ud.object(forKey: "ds_showDockIcon") as? Bool ?? true
        self.toolbarAutoHideSeconds = ud.object(forKey: "ds_toolbarAutoHide") as? Double ?? 6.0

        if let appStr = ud.string(forKey: "ds_toolbarAppearance"),
           let app = ToolbarAppearance(rawValue: appStr) {
            self.toolbarAppearance = app
        } else {
            self.toolbarAppearance = .intuitive
        }

        if let modeStr = ud.string(forKey: "ds_extractionMode"),
           let mode = ExtractionMode(rawValue: modeStr) {
            self.extractionMode = mode
        } else {
            self.extractionMode = .textOnly
        }

        if let data = ud.data(forKey: "ds_skills_v4"),
           let decoded = try? JSONDecoder().decode([SelectionSkill].self, from: data),
           !decoded.isEmpty {
            self.skills = decoded
        } else {
            self.skills = SelectionSkill.builtInDefaults
        }

        if let data = ud.data(forKey: "ds_disabled_apps_v4"),
           let decoded = try? JSONDecoder().decode([DisabledAppEntry].self, from: data) {
            self.disabledApps = decoded
        } else {
            self.disabledApps = []
        }

        let todayKey = Self.todayDateString()
        if ud.string(forKey: "ds_last_checkin_day") == todayKey {
            self.checkedInToday = true
            self.checkInStatusText = "今日已签到"
        }

        appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Maintain global selection monitor and realtime accessibility permission observation"
        )

        refreshPermissions(forceScreenProbe: false)

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissions(forceScreenProbe: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.permTimer = timer

        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                Task { @MainActor in
                    self?.refreshPermissions(forceScreenProbe: false)
                }
            }
        }

        for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshPermissions(forceScreenProbe: true)
                }
            }
        }
    }

    // MARK: - 技能管理
    private func persistSkills() {
        if let data = try? JSONEncoder().encode(skills) {
            UserDefaults.standard.set(data, forKey: "ds_skills_v4")
        }
    }

    func toggleSkill(id: String) {
        guard let idx = skills.firstIndex(where: { $0.id == id }) else { return }
        if skills[idx].isEnabled && enabledSkills.count <= 1 { return }
        skills[idx].isEnabled.toggle()
    }

    func moveSkill(id: String, offset: Int) {
        guard let idx = skills.firstIndex(where: { $0.id == id }) else { return }
        let dest = idx + offset
        guard skills.indices.contains(dest) else { return }
        let item = skills.remove(at: idx)
        skills.insert(item, at: dest)
    }

    func reorderSkill(fromId: String, toId: String) {
        guard fromId != toId,
              let fromIndex = skills.firstIndex(where: { $0.id == fromId }),
              let toIndex = skills.firstIndex(where: { $0.id == toId }) else {
            return
        }
        let moved = skills.remove(at: fromIndex)
        skills.insert(moved, at: toIndex)
    }

    func saveCustomSkill(existingId: String?, name: String, icon: String, promptTemplate: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = promptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedPrompt.isEmpty else { return }

        if let existingId, let idx = skills.firstIndex(where: { $0.id == existingId }) {
            skills[idx].name = trimmedName
            skills[idx].icon = icon
            skills[idx].promptTemplate = trimmedPrompt
        } else {
            let newSkill = SelectionSkill(
                id: "custom_" + UUID().uuidString.prefix(8),
                name: trimmedName,
                icon: icon,
                promptTemplate: trimmedPrompt,
                behavior: .aiPrompt,
                isEnabled: true,
                isBuiltIn: false
            )
            skills.insert(newSkill, at: min(4, skills.count))
        }
    }

    func deleteSkill(id: String) {
        guard let idx = skills.firstIndex(where: { $0.id == id }), !skills[idx].isBuiltIn else { return }
        skills.remove(at: idx)
    }

    // MARK: - 禁用应用黑名单管理
    private func persistDisabledApps() {
        if let data = try? JSONEncoder().encode(disabledApps) {
            UserDefaults.standard.set(data, forKey: "ds_disabled_apps_v4")
        }
    }

    func isAppDisabled(bundleId: String?) -> Bool {
        guard let bid = bundleId, !bid.isEmpty else { return false }
        return disabledApps.contains(where: { $0.bundleId == bid })
    }

    func disableApp(bundleId: String, name: String) {
        guard !bundleId.isEmpty, !disabledApps.contains(where: { $0.bundleId == bundleId }) else { return }
        disabledApps.append(DisabledAppEntry(bundleId: bundleId, name: name))
        log("已在「\(name)」中禁用划词工具栏")
    }

    func enableApp(bundleId: String) {
        disabledApps.removeAll(where: { $0.bundleId == bundleId })
    }

    // MARK: - 日期与签到
    static func todayDateString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    func markCheckedInToday(message: String = "今日已签到") {
        UserDefaults.standard.set(Self.todayDateString(), forKey: "ds_last_checkin_day")
        checkedInToday = true
        checkInStatusText = message
    }

    // MARK: - 权限检测
    func refreshPermissions(forceScreenProbe: Bool = false) {
        let ax = AXIsProcessTrusted()
        let preflightScreen = CGPreflightScreenCaptureAccess()

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        lastPermissionCheckTime = formatter.string(from: Date())

        if ax != axGranted {
            axGranted = ax
            log("辅助功能权限更新：\(ax ? "已授权" : "未授权")")
            onPermissionsChanged?(ax)
        }

        if preflightScreen {
            if !screenGranted {
                screenGranted = true
                log("屏幕录制权限更新：已授权")
            }
        } else if forceScreenProbe && extractionMode != .textOnly {
            let now = Date()
            if now.timeIntervalSince(lastScreenProbeTime) >= 3.0 && !screenProbeInFlight {
                lastScreenProbeTime = now
                probeScreenCaptureLive()
            }
        } else if screenGranted {
            screenGranted = false
        }
    }

    private func probeScreenCaptureLive() {
        screenProbeInFlight = true
        Task { [weak self] in
            defer { Task { @MainActor in self?.screenProbeInFlight = false } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let granted = !content.displays.isEmpty
                await MainActor.run {
                    guard let self else { return }
                    if granted != self.screenGranted {
                        self.screenGranted = granted
                    }
                }
            } catch {
                await MainActor.run {
                    self?.screenGranted = false
                }
            }
        }
    }

    func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        openPrivacyPane("Privacy_Accessibility")
        scheduleBurstRefresh()
    }

    func requestScreenCapture() {
        _ = CGRequestScreenCaptureAccess()
        openPrivacyPane("Privacy_ScreenCapture")
        scheduleBurstRefresh(includeScreen: true)
    }

    private func scheduleBurstRefresh(includeScreen: Bool = false) {
        for delay in [0.5, 1.5, 3.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                Task { @MainActor in
                    self?.refreshPermissions(forceScreenProbe: includeScreen)
                }
            }
        }
    }

    func openPrivacyPane(_ anchor: String) {
        let primary = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
        if !NSWorkspace.shared.open(primary) {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func relaunchApp() {
        let appURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func setStatus(_ text: String) { statusText = text }

    func log(_ message: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        logLines.append("[\(f.string(from: Date()))] \(message)")
        if logLines.count > 160 {
            logLines.removeFirst(logLines.count - 160)
        }
    }

    func clearLogs() { logLines.removeAll() }
}
