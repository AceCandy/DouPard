import Cocoa

/// 应用主控制器 —— 完整对齐豆包官方「AI 划词」能力：
/// - 技能体系（问问豆包 / 翻译 / 解释 / 总结 / AI 搜索 / 润色 / 朗读 / 复制 + 自定义技能 + 前 4 项工具栏/其余下拉）
/// - 直观 / 极简工具栏外观 + 禁用应用黑名单
/// - 图一原生深色毛玻璃结果小窗（含替换选中 / 插入下方 / 朗读 / 复制 / 重生成 / 追问）
/// - 原生豆包扫码登录 & 每日签到
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppModel()
    private let monitor = SelectionMonitor()
    private let floatingBar = FloatingToolbarPanel()
    private let apiBridge = DoubaoAPIBridge()
    private lazy var resultPopover = NativeResultPanelController(api: apiBridge)
    private var mainWin: MainWindowController?

    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var didAutoCheckInThisLaunch = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyDockPolicy(show: model.showDockIcon)
        wireCallbacks()

        if model.showMenuBarIcon {
            setupStatusBar()
        }

        let win = MainWindowController(model: model)
        self.mainWin = win
        win.showForeground()

        monitor.onSelectionFinished = { [weak self] event in
            Task { @MainActor in
                await self?.handleSelection(event)
            }
        }
        monitor.start()

        apiBridge.bootstrap()
        model.log("斗豹划词 (DouPard) v4.1 已启动")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWin?.showForeground()
        return true
    }

    private func wireCallbacks() {
        apiBridge.onLog = { [weak self] msg in self?.model.log(msg) }
        apiBridge.onReadyChanged = { [weak self] ready in
            guard let self else { return }
            self.model.engineReady = ready
            if ready {
                Task { @MainActor in
                    await self.refreshAccountAndMaybeAutoCheckIn()
                }
            }
        }

        resultPopover.onLog = { [weak self] msg in self?.model.log(msg) }
        resultPopover.onRequestLogin = { [weak self] in
            guard let self else { return }
            self.mainWin?.showForeground()
            self.model.showQRLoginSheet = true
            self.startQRLoginFlow()
        }

        model.onStartQRLogin = { [weak self] in self?.startQRLoginFlow() }
        model.onCancelQRLogin = { [weak self] in
            guard let self else { return }
            self.apiBridge.stopQRLogin()
            if case .confirmed = self.model.qrState { return }
            self.model.qrState = .idle
            // 关闭弹窗时顺带静默查一次账号，避免后台 Cookie 刚落盘但界面未刷新
            Task { @MainActor in
                await self.refreshAccountAndMaybeAutoCheckIn(triggerAutoCheckIn: true)
            }
        }
        model.onRefreshAccount = { [weak self] in
            Task { @MainActor in
                await self?.refreshAccountAndMaybeAutoCheckIn(triggerAutoCheckIn: false)
            }
        }
        model.onLogoutAccount = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                await self.apiBridge.logout()
                self.model.userProfile = DoubaoUserProfile()
                self.model.creditSummary = "—"
                self.model.checkedInToday = false
                self.model.checkInStatusText = "未签到"
            }
        }
        model.onPerformCheckIn = { [weak self] in
            Task { @MainActor in await self?.performCheckInFlow(silent: false) }
        }
        model.onOpenVerifyFallback = { [weak self] in
            guard let self else { return }
            self.apiBridge.openVerifyFallbackWindow { [weak self] profile in
                guard let self else { return }
                self.model.userProfile = profile
                Task { @MainActor in await self.refreshAccountAndMaybeAutoCheckIn() }
            }
        }
        model.onPermissionsChanged = { [weak self] axGranted in
            guard let self else { return }
            if axGranted {
                self.monitor.stop()
                self.monitor.start()
                self.model.log("已自动热重载全局划词监听")
            }
        }
        model.onPreviewSkill = { [weak self] skill in
            guard let self else { return }
            let pt = NSEvent.mouseLocation
            self.executeSkill(skill, text: "你好", near: pt, targetPID: nil)
        }
        model.onEnabledChanged = { [weak self] enabled in
            self?.model.setStatus(enabled ? "运行中" : "已暂停")
            self?.updateStatusBarIcon()
        }
        model.onMenuBarVisibilityChanged = { [weak self] show in
            if show { self?.setupStatusBar() } else { self?.removeStatusBar() }
        }
        model.onDockVisibilityChanged = { [weak self] show in
            self?.applyDockPolicy(show: show)
        }
    }

    // MARK: - 账号同步、扫码登录与每日签到
    private func refreshAccountAndMaybeAutoCheckIn(triggerAutoCheckIn: Bool = true) async {
        let profile = await apiBridge.fetchAccountInfo()
        model.userProfile = profile

        if profile.isLoggedIn {
            let summary = await apiBridge.fetchCreditSummary()
            model.creditSummary = summary.creditText
            if let checked = summary.checkedIn, checked {
                model.markCheckedInToday(message: "今日已签到")
            }
            if triggerAutoCheckIn && model.autoCheckInOnLaunch && !model.checkedInToday && !didAutoCheckInThisLaunch {
                didAutoCheckInThisLaunch = true
                await performCheckInFlow(silent: true)
            }
        } else {
            model.creditSummary = "—"
        }
    }

    private func startQRLoginFlow() {
        apiBridge.startQRLogin(
            onState: { [weak self] state in self?.model.qrState = state },
            onLoggedIn: { [weak self] profile in
                guard let self else { return }
                self.model.userProfile = profile
                self.model.showQRLoginSheet = false
                self.model.qrState = .idle
                Task { @MainActor in
                    await self.refreshAccountAndMaybeAutoCheckIn(triggerAutoCheckIn: true)
                }
            }
        )
    }

    private func performCheckInFlow(silent: Bool) async {
        guard !model.isCheckingIn else { return }
        guard model.userProfile.isLoggedIn else {
            if !silent {
                model.showQRLoginSheet = true
                startQRLoginFlow()
            }
            return
        }

        model.isCheckingIn = true
        let result = await apiBridge.performDailyCheckIn()
        model.isCheckingIn = false

        if result.success {
            model.markCheckedInToday(message: result.message)
            let summary = await apiBridge.fetchCreditSummary()
            if summary.creditText != "—" {
                model.creditSummary = summary.creditText
            }
        } else {
            model.checkInStatusText = result.message
        }
    }

    // MARK: - 菜单栏
    private func setupStatusBar() {
        guard statusItem == nil else {
            updateStatusBarIcon()
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            let img = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "斗豹划词")
            img?.isTemplate = true
            btn.image = img
            btn.toolTip = "斗豹划词 (DouPard)"
        }
        item.isVisible = true

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu

        self.statusItem = item
        self.statusMenu = menu
        updateStatusBarIcon()
    }

    private func removeStatusBar() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            statusMenu = nil
        }
    }

    private func updateStatusBarIcon() {
        guard let btn = statusItem?.button else { return }
        let symbol = model.enabled ? "sparkles" : "sparkles.slash"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "斗豹划词")
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "斗豹划词")
        img?.isTemplate = true
        btn.image = img
        btn.appearsDisabled = !model.enabled
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        model.refreshPermissions(forceScreenProbe: false)

        let accLine = model.userProfile.isLoggedIn
            ? "\(model.userProfile.nickname) · \(model.checkedInToday ? "已签到" : "未签到")"
            : "未登录豆包"
        let accItem = NSMenuItem(title: accLine, action: nil, keyEquivalent: "")
        accItem.isEnabled = false
        menu.addItem(accItem)

        menu.addItem(.separator())

        let toggleItem = NSMenuItem(
            title: model.enabled ? "暂停 AI 划词" : "启用 AI 划词",
            action: #selector(menuToggleEnabled),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        if model.userProfile.isLoggedIn {
            let checkInItem = NSMenuItem(
                title: model.checkedInToday ? "重新检测签到" : "每日签到",
                action: #selector(menuDoCheckIn),
                keyEquivalent: ""
            )
            checkInItem.target = self
            menu.addItem(checkInItem)
        } else {
            let loginItem = NSMenuItem(title: "扫码登录...", action: #selector(menuStartLogin), keyEquivalent: "")
            loginItem.target = self
            menu.addItem(loginItem)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "退出", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuToggleEnabled() { model.enabled.toggle() }
    @objc private func menuOpenSettings() { mainWin?.showForeground() }
    @objc private func menuStartLogin() {
        mainWin?.showForeground()
        model.showQRLoginSheet = true
        startQRLoginFlow()
    }
    @objc private func menuDoCheckIn() {
        Task { @MainActor in await performCheckInFlow(silent: false) }
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func applyDockPolicy(show: Bool) {
        let target: NSApplication.ActivationPolicy = show ? .regular : .accessory
        if NSApp.activationPolicy() != target {
            NSApp.setActivationPolicy(target)
        }
        if show {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - 划词主流程
    private func handleSelection(_ event: SelectionEvent) async {
        guard model.enabled else { return }

        // 检查禁用应用黑名单
        if model.isAppDisabled(bundleId: event.sourceBundleId) {
            return
        }

        guard let extracted = await TextExtractor.extract(
            event: event,
            mode: model.extractionMode,
            keepInClipboard: model.autoCopy
        ) else {
            return
        }

        let text = extracted.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        model.lastSelectedPreview = text
        model.setStatus("已划选 \(text.count) 字")

        let anchor = event.cursorCocoaPoint
        floatingBar.show(
            near: anchor,
            text: text,
            sourceAppName: event.sourceAppName,
            sourceBundleId: event.sourceBundleId,
            primarySkills: model.primaryToolbarSkills,
            overflowSkills: model.overflowToolbarSkills,
            appearance: model.toolbarAppearance,
            autoHideSeconds: model.toolbarAutoHideSeconds,
            onSkill: { [weak self] skill, content in
                self?.executeSkill(skill, text: content, near: anchor, targetPID: event.sourcePID)
            },
            onDisableForApp: { [weak self] bundleId, appName in
                self?.model.disableApp(bundleId: bundleId, name: appName)
            },
            onDisableGlobally: { [weak self] in
                self?.model.enabled = false
            },
            onOpenSettings: { [weak self] in
                self?.mainWin?.showForeground()
            }
        )
    }

    private func executeSkill(_ skill: SelectionSkill, text: String, near cocoaPoint: NSPoint, targetPID: pid_t?) {
        switch skill.behavior {
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            model.log("已复制 \(text.count) 字")
        case .speak:
            resultPopover.speakDirectly(text)
            model.log("开始朗读 \(text.count) 字")
        case .aiPrompt, .translate:
            resultPopover.present(skill: skill, text: text, near: cocoaPoint, targetAppPID: targetPID)
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
