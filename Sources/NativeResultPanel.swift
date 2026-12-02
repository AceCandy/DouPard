import SwiftUI
import AppKit
import AVFoundation

struct PopoverTurn: Identifiable, Equatable {
    let id = UUID()
    let question: String
    var answer: String
    var isStreaming: Bool
}

@MainActor
final class ResultPopoverViewModel: ObservableObject {
    @Published var skill: SelectionSkill = SelectionSkill.builtInDefaults[2] // 默认解释
    @Published var selectedText: String = ""
    @Published var responseText: String = ""
    @Published var followUpTurns: [PopoverTurn] = []
    @Published var isStreaming: Bool = false
    @Published var errorMessage: String? = nil
    @Published var needsLogin: Bool = false
    @Published var isPinned: Bool = false
    @Published var followUpInput: String = ""
    @Published var toastText: String? = nil
    @Published var isSpeaking: Bool = false
    @Published var thumbState: Int = 0
    @Published var translateTarget: String = "自动"

    var conversationId: String? = nil
    var sectionId: String? = nil
    var currentRequestId: String? = nil
    var targetAppPID: pid_t? = nil

    var onRegenerate: (() -> Void)?
    var onFollowUpSubmit: ((String) -> Void)?
    var onReplaceSelection: ((String) -> Void)?
    var onInsertBelow: ((String) -> Void)?
    var onRequestLogin: (() -> Void)?
    var onClose: (() -> Void)?
    var onTogglePin: ((Bool) -> Void)?
    var onCopyResult: ((String) -> Void)?
    var onToggleSpeak: ((String) -> Void)?

    var latestAnswerText: String {
        if let last = followUpTurns.last, !last.answer.isEmpty {
            return last.answer
        }
        return responseText
    }
}

/// 1:1 复刻豆包桌面端划词结果小窗：深色毛玻璃圆角卡片、头像标题栏、置顶图钉、引用块、流式回复、替换/插入/朗读/复制/重生成/赞踩操作栏与底部「继续提问」。
struct NativeResultCardView: View {
    @ObservedObject var vm: ResultPopoverViewModel
    @FocusState private var inputFocused: Bool

    private let accentBlue = Color(red: 0.25, green: 0.54, blue: 1.0)

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        if !vm.selectedText.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(Color.white.opacity(0.28))
                                    .frame(width: 2.5)
                                Text(vm.selectedText)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.white.opacity(0.55))
                                    .lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.top, 2)
                        }

                        if let err = vm.errorMessage {
                            errorBanner(err)
                        } else if vm.responseText.isEmpty && vm.isStreaming {
                            loadingPulse
                        } else {
                            Text(vm.responseText)
                                .font(.system(size: 14.5))
                                .foregroundStyle(Color.white.opacity(0.94))
                                .lineSpacing(4.5)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        ForEach(vm.followUpTurns) { turn in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .top, spacing: 8) {
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(accentBlue.opacity(0.75))
                                        .frame(width: 2.5)
                                    Text(turn.question)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.7))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.top, 6)

                                if turn.answer.isEmpty && turn.isStreaming {
                                    loadingPulse
                                } else {
                                    Text(turn.answer)
                                        .font(.system(size: 14.5))
                                        .foregroundStyle(Color.white.opacity(0.94))
                                        .lineSpacing(4.5)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }

                        if !vm.latestAnswerText.isEmpty && !vm.isStreaming {
                            actionIconBar
                                .padding(.top, 4)
                        }

                        Color.clear.frame(height: 1).id("bottomAnchor")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .onChange(of: vm.responseText) { _, _ in
                    proxy.scrollTo("bottomAnchor", anchor: .bottom)
                }
                .onChange(of: vm.followUpTurns.last?.answer) { _, _ in
                    proxy.scrollTo("bottomAnchor", anchor: .bottom)
                }
            }

            bottomFollowUpBar
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 12)
        }
        .frame(width: 440, height: 344)
        .background(
            ZStack {
                VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow)
                Color(red: 0.13, green: 0.14, blue: 0.17).opacity(0.80)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.13), lineWidth: 1)
        )
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        ZStack {
            VStack(spacing: 2.5) {
                Capsule().fill(Color.white.opacity(0.28)).frame(width: 24, height: 2)
                Capsule().fill(Color.white.opacity(0.28)).frame(width: 24, height: 2)
            }
            .offset(y: -12)

            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
                    .clipShape(Circle())

                Text(vm.skill.popoverTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.95))

                if vm.isStreaming {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                }

                Spacer()

                if vm.skill.behavior == .translate || vm.skill.id == "translate" {
                    Menu {
                        Button("自动互译") { vm.translateTarget = "自动"; vm.onRegenerate?() }
                        Button("译为中文") { vm.translateTarget = "中文"; vm.onRegenerate?() }
                        Button("译为英文") { vm.translateTarget = "英文"; vm.onRegenerate?() }
                    } label: {
                        Text(vm.translateTarget)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.09), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Button {
                    vm.isPinned.toggle()
                    vm.onTogglePin?(vm.isPinned)
                } label: {
                    Image(systemName: vm.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(vm.isPinned ? accentBlue : Color.white.opacity(0.6))
                        .frame(width: 26, height: 26)
                        .background(vm.isPinned ? accentBlue.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(vm.isPinned ? "取消置顶" : "置顶")

                Button {
                    vm.onClose?()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("关闭 (Esc)")
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 8)
        }
    }

    private var loadingPulse: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("豆包正在思考...")
                .font(.system(size: 13.5))
                .foregroundStyle(Color.white.opacity(0.6))
        }
        .padding(.vertical, 6)
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if vm.needsLogin {
                    Button {
                        vm.onRequestLogin?()
                    } label: {
                        Text("去扫码登录")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(accentBlue, in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    vm.onRegenerate?()
                } label: {
                    Text("重试")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    // 对照图一完整图标栏：替换选中 | 插入下方 | 朗读 复制 重生成 | 赞 踩
    private var actionIconBar: some View {
        HStack(spacing: 12) {
            iconBtn(symbol: "arrow.left.arrow.right", tip: "替换选中文本") {
                vm.onReplaceSelection?(vm.latestAnswerText)
                flashToast("已替换")
            }
            iconBtn(symbol: "text.insert", tip: "插入到下方") {
                vm.onInsertBelow?(vm.latestAnswerText)
                flashToast("已插入")
            }

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 12)

            iconBtn(symbol: vm.isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.2", active: vm.isSpeaking, tip: vm.isSpeaking ? "停止朗读" : "朗读") {
                vm.onToggleSpeak?(vm.latestAnswerText)
            }
            iconBtn(symbol: vm.toastText == "已复制" ? "checkmark" : "doc.on.doc", active: vm.toastText == "已复制", tip: "复制") {
                vm.onCopyResult?(vm.latestAnswerText)
                flashToast("已复制")
            }
            iconBtn(symbol: "arrow.clockwise", tip: "重新生成") {
                vm.onRegenerate?()
            }

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 12)

            iconBtn(symbol: vm.thumbState == 1 ? "hand.thumbsup.fill" : "hand.thumbsup", active: vm.thumbState == 1, tip: "赞") {
                vm.thumbState = (vm.thumbState == 1) ? 0 : 1
            }
            iconBtn(symbol: vm.thumbState == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown", active: vm.thumbState == -1, tip: "踩") {
                vm.thumbState = (vm.thumbState == -1) ? 0 : -1
            }

            Spacer()

            if let toast = vm.toastText {
                Text(toast)
                    .font(.system(size: 11))
                    .foregroundStyle(.green)
            }
        }
    }

    private func flashToast(_ text: String) {
        vm.toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if vm.toastText == text { vm.toastText = nil }
        }
    }

    private func iconBtn(symbol: String, active: Bool = false, tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5))
                .foregroundStyle(active ? accentBlue : Color.white.opacity(0.68))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    private var bottomFollowUpBar: some View {
        HStack(spacing: 8) {
            TextField("继续提问", text: $vm.followUpInput)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(.white)
                .focused($inputFocused)
                .onSubmit { submitFollowUp() }

            Button {
                submitFollowUp()
            } label: {
                ZStack {
                    Circle()
                        .fill(canSend ? accentBlue : Color.white.opacity(0.16))
                        .frame(width: 26, height: 26)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(canSend ? .white : Color.white.opacity(0.45))
                }
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
        }
        .padding(.leading, 14)
        .padding(.trailing, 7)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var canSend: Bool {
        !vm.followUpInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vm.isStreaming
    }

    private func submitFollowUp() {
        let q = vm.followUpInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !vm.isStreaming else { return }
        vm.followUpInput = ""
        vm.onFollowUpSubmit?(q)
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

private final class FocusableFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class NativeResultPanelController: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    private let panel: NSPanel
    let vm = ResultPopoverViewModel()
    private let api: DoubaoAPIBridge
    private let synthesizer = AVSpeechSynthesizer()
    private var currentTTSRequestId: String?
    private var audioQueue: [Data] = []
    private var currentAudioPlayer: AVAudioPlayer?
    private var ttsStreamFinished: Bool = false
    private var ttsReceivedAnyAudio: Bool = false
    private var outsideClickMonitor: Any?
    private var escMonitor: Any?

    var onRequestLogin: (() -> Void)?
    var onLog: ((String) -> Void)?

    init(api: DoubaoAPIBridge) {
        self.api = api

        let p = FocusableFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 344),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.becomesKeyOnlyIfNeeded = true
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        self.panel = p

        super.init()

        synthesizer.delegate = self

        let host = NSHostingView(rootView: NativeResultCardView(vm: vm))
        host.frame = p.contentLayoutRect
        host.autoresizingMask = [.width, .height]
        p.contentView = host

        wireCallbacks()
    }

    private func wireCallbacks() {
        vm.onClose = { [weak self] in self?.hide() }
        vm.onTogglePin = { [weak self] pinned in
            self?.panel.level = pinned ? .statusBar : .floating
        }
        vm.onCopyResult = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        vm.onToggleSpeak = { [weak self] text in
            self?.toggleSpeak(text)
        }
        vm.onReplaceSelection = { [weak self] text in
            self?.pasteIntoTargetApp(text: text, insertBelow: false)
        }
        vm.onInsertBelow = { [weak self] text in
            self?.pasteIntoTargetApp(text: text, insertBelow: true)
        }
        vm.onRegenerate = { [weak self] in
            guard let self else { return }
            self.runInitialSkill(skill: self.vm.skill, text: self.vm.selectedText)
        }
        vm.onFollowUpSubmit = { [weak self] question in
            self?.runFollowUp(question: question)
        }
        vm.onRequestLogin = { [weak self] in
            self?.onRequestLogin?()
        }
    }

    func present(skill: SelectionSkill, text: String, near point: CGPoint, targetAppPID: pid_t?) {
        stopSpeaking()
        if let req = vm.currentRequestId {
            api.abortStream(requestId: req)
        }

        vm.targetAppPID = targetAppPID
        positionPanel(near: point)
        panel.orderFrontRegardless()
        installDismissMonitors()

        runInitialSkill(skill: skill, text: text)
    }

    func speakDirectly(_ text: String) {
        toggleSpeak(text)
    }

    func hide() {
        if let req = vm.currentRequestId {
            api.abortStream(requestId: req)
            vm.currentRequestId = nil
        }
        stopSpeaking()
        removeDismissMonitors()
        panel.orderOut(nil)
    }

    /// 替换选中文本或插入到选中文本下方（对齐豆包原版双箭头替换 / 插入能力）
    private func pasteIntoTargetApp(text: String, insertBelow: Bool) {
        let pb = NSPasteboard.general
        let savedText = pb.string(forType: .string)

        pb.clearContents()
        pb.setString(text, forType: .string)

        if let pid = vm.targetAppPID, let app = NSRunningApplication(processIdentifier: pid) {
            app.activate()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            if insertBelow {
                // 先向右取消选区，再换行，再 Cmd+V
                Self.postKey(keyCode: 124, flags: []) // Right Arrow
                Self.postKey(keyCode: 36, flags: [])  // Return
            }
            Self.postKey(keyCode: 9, flags: .maskCommand) // Cmd+V

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if let savedText {
                    pb.clearContents()
                    pb.setString(savedText, forType: .string)
                }
            }
        }
    }

    private static func postKey(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func runInitialSkill(skill: SelectionSkill, text: String) {
        if let req = vm.currentRequestId {
            api.abortStream(requestId: req)
        }
        vm.skill = skill
        vm.selectedText = text
        vm.responseText = ""
        vm.followUpTurns.removeAll()
        vm.errorMessage = nil
        vm.needsLogin = false
        vm.isStreaming = true
        vm.thumbState = 0
        vm.conversationId = nil
        vm.sectionId = nil

        let reqId = UUID().uuidString
        vm.currentRequestId = reqId

        if skill.behavior == .translate || skill.id == "translate" {
            let targetCode: Int = {
                switch vm.translateTarget {
                case "中文": return 1
                case "英文": return 2
                default:
                    let hasChinese = text.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
                    return hasChinese ? 2 : 1
                }
            }()
            onLog?("小窗发起「翻译」（\(text.count) 字）")
            Task { @MainActor [weak self] in
                guard let self, self.vm.currentRequestId == reqId else { return }
                let fast = await self.api.quickTranslate(text: text, targetLangCode: targetCode)
                guard self.vm.currentRequestId == reqId else { return }
                if let translated = fast.text, !translated.isEmpty {
                    self.vm.responseText = translated
                    self.vm.isStreaming = false
                    self.vm.currentRequestId = nil
                    return
                }
                if let err = fast.error, err.contains("登录") {
                    self.vm.isStreaming = false
                    self.vm.currentRequestId = nil
                    self.vm.needsLogin = true
                    self.vm.errorMessage = "请先登录豆包账号"
                    return
                }
                self.startStreamSkill(reqId: reqId, skill: skill, text: text)
            }
            return
        }

        startStreamSkill(reqId: reqId, skill: skill, text: text)
    }

    private func startStreamSkill(reqId: String, skill: SelectionSkill, text: String) {
        let prompt = skill.buildPrompt(for: text, targetLang: vm.translateTarget)
        onLog?("小窗发起「\(skill.name)」（\(text.count) 字）")

        api.startStreamCompletion(
            requestId: reqId,
            prompt: prompt,
            conversationId: nil,
            sectionId: nil,
            callbacks: DoubaoStreamCallbacks(
                onDelta: { [weak self] chunk in
                    guard let self, self.vm.currentRequestId == reqId else { return }
                    self.vm.responseText += chunk
                },
                onMeta: { [weak self] cid, sid, _ in
                    guard let self, self.vm.currentRequestId == reqId else { return }
                    if let cid { self.vm.conversationId = cid }
                    if let sid { self.vm.sectionId = sid }
                },
                onComplete: { [weak self] _ in
                    guard let self, self.vm.currentRequestId == reqId else { return }
                    self.vm.isStreaming = false
                    self.vm.currentRequestId = nil
                },
                onError: { [weak self] code, message in
                    guard let self, self.vm.currentRequestId == reqId else { return }
                    self.vm.isStreaming = false
                    self.vm.currentRequestId = nil
                    let loginErr = (code == 710012001 || code == 401 || message.contains("登录"))
                    self.vm.needsLogin = loginErr
                    self.vm.errorMessage = loginErr ? "请先登录豆包账号" : message
                    self.onLog?("小窗请求失败(\(code))：\(message)")
                }
            )
        )
    }

    private func runFollowUp(question: String) {
        if let req = vm.currentRequestId {
            api.abortStream(requestId: req)
        }
        vm.errorMessage = nil
        vm.isStreaming = true
        vm.followUpTurns.append(PopoverTurn(question: question, answer: "", isStreaming: true))
        let turnIndex = vm.followUpTurns.count - 1

        let reqId = UUID().uuidString
        vm.currentRequestId = reqId

        let actualPrompt: String
        if vm.conversationId != nil {
            actualPrompt = question
        } else {
            actualPrompt = "背景原文：\(vm.selectedText)\n上文回复：\(vm.responseText)\n\n继续提问：\(question)"
        }

        api.startStreamCompletion(
            requestId: reqId,
            prompt: actualPrompt,
            conversationId: vm.conversationId,
            sectionId: vm.sectionId,
            callbacks: DoubaoStreamCallbacks(
                onDelta: { [weak self] chunk in
                    guard let self, self.vm.currentRequestId == reqId,
                          self.vm.followUpTurns.indices.contains(turnIndex) else { return }
                    self.vm.followUpTurns[turnIndex].answer += chunk
                },
                onMeta: { [weak self] cid, sid, _ in
                    guard let self, self.vm.currentRequestId == reqId else { return }
                    if let cid { self.vm.conversationId = cid }
                    if let sid { self.vm.sectionId = sid }
                },
                onComplete: { [weak self] _ in
                    guard let self, self.vm.currentRequestId == reqId else { return }
                    if self.vm.followUpTurns.indices.contains(turnIndex) {
                        self.vm.followUpTurns[turnIndex].isStreaming = false
                    }
                    self.vm.isStreaming = false
                    self.vm.currentRequestId = nil
                },
                onError: { [weak self] code, message in
                    guard let self, self.vm.currentRequestId == reqId else { return }
                    if self.vm.followUpTurns.indices.contains(turnIndex) {
                        self.vm.followUpTurns[turnIndex].isStreaming = false
                        self.vm.followUpTurns[turnIndex].answer = "请求失败：\(message)"
                    }
                    self.vm.isStreaming = false
                    self.vm.currentRequestId = nil
                    self.onLog?("追问失败(\(code))：\(message)")
                }
            )
        )
    }

    private func positionPanel(near cgPoint: CGPoint) {
        let size = panel.frame.size
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cgPoint) }) ?? NSScreen.main else {
            panel.center()
            return
        }
        let vis = screen.visibleFrame
        var x = cgPoint.x - size.width * 0.35
        var y = cgPoint.y - size.height - 22

        if y < vis.minY + 12 {
            y = min(vis.maxY - size.height - 12, cgPoint.y + 24)
        }
        x = max(vis.minX + 12, min(x, vis.maxX - size.width - 12))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.vm.isPinned, self.panel.isVisible else { return }
                if !self.panel.frame.contains(NSEvent.mouseLocation) {
                    self.hide()
                }
            }
        }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
            if ev.keyCode == 53 {
                self?.hide()
                return nil
            }
            return ev
        }
    }

    private func removeDismissMonitors() {
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m); outsideClickMonitor = nil }
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
    }

    private func toggleSpeak(_ text: String) {
        if vm.isSpeaking {
            stopSpeaking()
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        stopSpeaking()
        vm.isSpeaking = true
        ttsStreamFinished = false
        ttsReceivedAnyAudio = false

        let ttsId = UUID().uuidString
        currentTTSRequestId = ttsId
        onLog?("调用豆包原版语音（温柔桃子）朗读")

        api.startTTS(
            requestId: ttsId,
            text: trimmed,
            callbacks: DoubaoTTSCallbacks(
                onAudioChunk: { [weak self] data in
                    guard let self, self.currentTTSRequestId == ttsId else { return }
                    self.ttsReceivedAnyAudio = true
                    self.audioQueue.append(data)
                    if self.currentAudioPlayer == nil {
                        self.playNextAudioChunk()
                    }
                },
                onFinish: { [weak self] in
                    guard let self, self.currentTTSRequestId == ttsId else { return }
                    self.ttsStreamFinished = true
                    if self.currentAudioPlayer == nil && self.audioQueue.isEmpty {
                        self.vm.isSpeaking = false
                        self.currentTTSRequestId = nil
                    }
                },
                onError: { [weak self] err in
                    guard let self, self.currentTTSRequestId == ttsId else { return }
                    self.currentTTSRequestId = nil
                    self.onLog?("豆包语音不可用（\(err)），自动回退系统语音")
                    if !self.ttsReceivedAnyAudio {
                        self.speakWithSystemFallback(trimmed)
                    } else {
                        self.ttsStreamFinished = true
                        if self.currentAudioPlayer == nil && self.audioQueue.isEmpty {
                            self.vm.isSpeaking = false
                        }
                    }
                }
            )
        )
    }

    private func playNextAudioChunk() {
        guard !audioQueue.isEmpty else {
            currentAudioPlayer = nil
            if ttsStreamFinished {
                vm.isSpeaking = false
                currentTTSRequestId = nil
            }
            return
        }

        let chunk = audioQueue.removeFirst()
        do {
            let player = try AVAudioPlayer(data: chunk, fileTypeHint: "public.aac-audio")
            player.delegate = self
            player.prepareToPlay()
            currentAudioPlayer = player
            if !player.play() {
                currentAudioPlayer = nil
                playNextAudioChunk()
            }
        } catch {
            // 某些音频分片直接自动探测格式
            if let player = try? AVAudioPlayer(data: chunk) {
                player.delegate = self
                player.prepareToPlay()
                currentAudioPlayer = player
                if !player.play() {
                    currentAudioPlayer = nil
                    playNextAudioChunk()
                }
            } else {
                currentAudioPlayer = nil
                playNextAudioChunk()
            }
        }
    }

    private func speakWithSystemFallback(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        // 优先挑选 macOS 本地最高品质的中文人声（Premium/Enhanced）
        let zhVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh") }
        let bestVoice = zhVoices.sorted { $0.quality.rawValue > $1.quality.rawValue }.first
            ?? AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.voice = bestVoice
        utterance.rate = 0.50
        vm.isSpeaking = true
        synthesizer.speak(utterance)
    }

    private func stopSpeaking() {
        if let id = currentTTSRequestId {
            api.stopTTS(requestId: id)
            currentTTSRequestId = nil
        }
        currentAudioPlayer?.stop()
        currentAudioPlayer = nil
        audioQueue.removeAll()
        ttsStreamFinished = false
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        vm.isSpeaking = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.currentAudioPlayer === player else { return }
            self.currentAudioPlayer = nil
            self.playNextAudioChunk()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            guard self.currentAudioPlayer === player else { return }
            self.currentAudioPlayer = nil
            self.playNextAudioChunk()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.vm.isSpeaking = false
        }
    }
}
