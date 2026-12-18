import AppKit
import SwiftUI
import Carbon

@MainActor
final class QuickTranslationController {
    private let reader = ExternalText()
    private var work: Task<Void, Never>?
    private var popup: NSPanel?
    private var mouseMonitor: Any?
    private var dismissMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var mouseDown: (point: CGPoint, pid: pid_t)?
    private var automatic = false
    private var spaceMonitor: Any?
    private var spaceCount = 0
    private var spacePID: pid_t?
    private var lastSpaceTime: TimeInterval = 0
    private var pendingSpace: Task<Void, Never>?

    private static let browsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
        "org.mozilla.firefox", "org.chromium.Chromium", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"
    ]

    func configureRepeatedSpace(_ enabled: Bool) {
        if let spaceMonitor { NSEvent.removeMonitor(spaceMonitor) }
        spaceMonitor = nil
        spaceCount = 0
        pendingSpace?.cancel()
        guard enabled else { return }
        // 只计独立按下，避免输入法或应用漏报松键时丢失最后一次触发。
        spaceMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .flagsChanged]
        ) { [weak self] event in
            self?.trackSpace(event)
        }
    }

    private func trackSpace(_ event: NSEvent) {
        pendingSpace?.cancel()
        pendingSpace = nil
        guard event.type == .keyDown, event.keyCode == kVK_Space, !event.isARepeat,
              event.modifierFlags.intersection([.command, .control, .option, .shift, .function]).isEmpty,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            spaceCount = 0
            return
        }
        if spacePID != pid || event.timestamp - lastSpaceTime > AppSettings.spaceTapInterval {
            spaceCount = 0
        }
        spacePID = pid
        lastSpaceTime = event.timestamp
        spaceCount += 1
        guard spaceCount >= AppSettings.minimumSpaceTaps else { return }
        // 等整串空格结束。继续按空格则重新计时，输入其他内容或点击则取消。
        pendingSpace = Task { [weak self] in
            try? await Task.sleep(for: .seconds(AppSettings.spaceTapInterval))
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            guard let self else { return }
            let count = self.spaceCount
            self.spaceCount = 0
            self.pendingSpace = nil
            self.request(pid: pid, webPoint: nil, input: true, triggerSpaces: count, noSelection: {})
        }
    }

    func configureWebSelection(_ enabled: Bool) {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        mouseDown = nil
        if automatic { dismiss() }
        guard enabled else { return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            self?.trackSelection(event)
        }
    }

    private func trackSelection(_ event: NSEvent) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundle = app.bundleIdentifier, Self.browsers.contains(bundle),
              let point = event.cgEvent?.location else {
            mouseDown = nil
            return
        }
        if event.type == .leftMouseDown {
            mouseDown = (point, app.processIdentifier)
            return
        }
        defer { mouseDown = nil }
        guard let start = mouseDown, start.pid == app.processIdentifier,
              event.clickCount > 1 || hypot(start.point.x - point.x, start.point.y - point.y) >= 5,
              AXIsProcessTrusted() else { return }
        request(pid: start.pid, webPoint: start.point, input: false, noSelection: {})
    }

    func translateSelection(noSelection: @escaping () -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(), AXIsProcessTrusted() else {
            dismiss()
            noSelection()
            return
        }
        request(pid: app.processIdentifier, webPoint: nil, input: false, noSelection: noSelection)
    }

    func translateInput() {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return }
        request(pid: app.processIdentifier, webPoint: nil, input: true, noSelection: {})
    }

    private func request(pid: pid_t, webPoint: CGPoint?, input: Bool, triggerSpaces: Int? = nil, noSelection: @escaping () -> Void) {
        dismiss()
        automatic = webPoint != nil
        let anchor = NSEvent.mouseLocation
        work = Task { [weak self] in
            guard let self else { return }
            if webPoint != nil { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            guard AXIsProcessTrusted() else {
                if triggerSpaces != nil { return }
                if input { NSSound.beep() }
                else { self.show(at: anchor, message: "需要允许 QuickFind 使用辅助功能。", permission: true) }
                return
            }
            let field = input ? await self.reader.input(pid: pid) : nil
            let source: String?
            if let triggerSpaces {
                guard let draft = field?.removingTriggerSpaces(triggerSpaces), TranslationService.containsChinese(draft) else { return }
                source = draft
            } else if input {
                source = field?.text
            } else {
                source = await self.reader.selection(pid: pid, webPoint: webPoint)
            }
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            guard let text = source?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                if input {
                    NSSound.beep()
                } else {
                    noSelection()
                }
                return
            }
            guard !input || TranslationService.containsChinese(text) else {
                NSSound.beep()
                return
            }
            guard text.count <= 5000 else {
                if input { NSSound.beep() }
                else { self.show(at: anchor, message: "请选取不超过 5000 字的内容，或在即时翻译中处理长文。") }
                return
            }
            if input {
                self.watchForInterruption()
            } else {
                self.show(at: anchor, message: "正在翻译…")
            }
            let result = await TranslationService.shared.translateAll(
                text: text, target: input ? .en : .auto, config: AppSettings.shared.snapshotTranslationConfig(),
                purpose: input ? .input : .selection, onResult: { _ in }
            )
            guard !Task.isCancelled else { return }
            if input {
                guard let result, let field, let source else {
                    self.dismiss()
                    NSSound.beep()
                    return
                }
                let replacement = String(source.prefix(while: \.isWhitespace)) + result.text
                    + String(source.reversed().prefix(while: \.isWhitespace).reversed())
                let changed = await self.reader.replace(pid: pid, original: field, with: replacement)
                guard !Task.isCancelled else { return }
                self.dismiss()
                if !changed { NSSound.beep() }
                return
            }
            guard let result else {
                self.show(at: anchor, message: "未取得译文，请检查网络和翻译引擎设置。")
                return
            }
            self.show(at: anchor, message: result.displayTitle, result: result)
        }
    }

    private func show(at anchor: CGPoint, message: String, result: TranslationResult? = nil, permission: Bool = false) {
        let panel = popup ?? NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let content = NSHostingView(rootView: TranslationBubble(
            message: message, result: result, permission: permission, close: { [weak self] in self?.dismiss() }
        ))
        let size = content.fittingSize
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main
        let bounds = (screen?.visibleFrame ?? .zero).insetBy(dx: 8, dy: 8)
        let x = max(bounds.minX, min(anchor.x - 24, bounds.maxX - size.width))
        let below = anchor.y - 18 - size.height
        let y = below < bounds.minY ? min(bounds.maxY - size.height, anchor.y + 18) : below
        panel.contentView = content
        panel.setFrame(NSRect(origin: CGPoint(x: x, y: y), size: size), display: true)
        panel.orderFrontRegardless()
        popup = panel
        watchForInterruption()
    }

    private func watchForInterruption() {
        if dismissMonitor == nil {
            dismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] _ in
                self?.dismiss()
            }
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }
        }
    }

    private func dismiss() {
        pendingSpace?.cancel()
        pendingSpace = nil
        work?.cancel()
        work = nil
        popup?.orderOut(nil)
        popup = nil
        if let dismissMonitor { NSEvent.removeMonitor(dismissMonitor) }
        dismissMonitor = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
    }
}

private struct TranslationBubble: View {
    let message: String
    let result: TranslationResult?
    let permission: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "character.bubble").foregroundStyle(Color.accentColor)
                Text("QuickFind").font(.headline)
                Spacer()
                if let result {
                    Button {
                        SpeechSpeaker.shared.speak(result.text, languageCode: result.targetLang)
                    } label: { Image(systemName: "speaker.wave.2") }.help("朗读译文")
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result.text, forType: .string)
                        close()
                    } label: { Image(systemName: "doc.on.doc") }.help("复制译文")
                }
                Button(action: close) { Image(systemName: "xmark.circle.fill") }.help("关闭")
            }
            .buttonStyle(.borderless)
            if let result {
                ScrollView {
                    Text(result.text).font(.system(size: 16)).lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(230, 26 * CGFloat(max(1, result.text.count / 21 + result.text.components(separatedBy: "\n").count))))
            }
            Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if permission {
                Button("打开辅助功能设置") {
                    close()
                    GlobalHotkeyManager.openAccessibilitySettings()
                }
            }
        }
        .padding(14)
        .frame(width: 372)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
