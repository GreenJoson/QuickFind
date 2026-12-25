import AppKit
import SwiftUI
import CoreText
import Carbon

@MainActor
final class QuickTranslationController {
    private let reader = ExternalText()
    private var work: Task<Void, Never>?
    private var popup: NSPanel?
    private var mouseMonitor: Any?
    private var dismissMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var mouseDown: (point: CGPoint, pid: pid_t, windowBounds: CGRect?)?
    private var automatic = false
    private var spaceMonitor: Any?
    private var spaceCount = 0
    private var spacePID: pid_t?
    private var lastSpaceTime: TimeInterval = 0
    private var pendingSpace: Task<Void, Never>?

    /// System shell processes where automatic drag-selection should never run.
    nonisolated private static let ignoredAutoBundles: Set<String> = [
        "com.apple.dock",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.loginwindow",
        "com.apple.SystemUIServer",
        "com.apple.Spotlight",
        "com.apple.screencaptureui"
    ]

    nonisolated static func shouldTrackAutomaticSelection(bundleId: String?, pid: pid_t, selfPID: pid_t = getpid()) -> Bool {
        guard pid != selfPID else { return false }
        if let bundleId, ignoredAutoBundles.contains(bundleId) {
            return false
        }
        return true
    }

    nonisolated static func windowFrameChanged(_ before: CGRect?, _ after: CGRect?) -> Bool {
        guard let before, let after else { return false }
        return abs(before.origin.x - after.origin.x) > 1.0
            || abs(before.origin.y - after.origin.y) > 1.0
            || abs(before.width - after.width) > 1.0
            || abs(before.height - after.height) > 1.0
    }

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
        // 触发后不清零计数，稍慢补按的空格仍属于同一轮，会带着新的次数重新触发，而不是只取消翻译。
        pendingSpace = Task { [weak self] in
            try? await Task.sleep(for: .seconds(AppSettings.spaceSettleDelay))
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            guard let self else { return }
            let count = self.spaceCount
            self.pendingSpace = nil
            self.request(pid: pid, startPoint: nil, endPoint: nil, input: true, triggerSpaces: count, noSelection: {})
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

    private func frontWindowBounds(for pid: pid_t) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict) else {
                continue
            }
            return rect
        }
        return nil
    }

    private func trackSelection(_ event: NSEvent) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              Self.shouldTrackAutomaticSelection(bundleId: app.bundleIdentifier, pid: app.processIdentifier),
              let point = event.cgEvent?.location else {
            mouseDown = nil
            return
        }
        // Ignore clicks inside our own non-activating translation popup
        if let popup, popup.isVisible, popup.frame.contains(NSEvent.mouseLocation) {
            mouseDown = nil
            return
        }
        if event.type == .leftMouseDown {
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            guard mods.isEmpty else {
                mouseDown = nil
                return
            }
            mouseDown = (point, app.processIdentifier, frontWindowBounds(for: app.processIdentifier))
            return
        }
        defer { mouseDown = nil }
        guard let start = mouseDown, start.pid == app.processIdentifier,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              AXIsProcessTrusted() else { return }

        // Skip if the user moved or resized the window instead of selecting text
        if Self.windowFrameChanged(start.windowBounds, frontWindowBounds(for: app.processIdentifier)) {
            return
        }

        let isDrag = hypot(start.point.x - point.x, start.point.y - point.y) >= 8
        let isWordOrParagraphClick = event.clickCount == 2 || event.clickCount == 3
        guard isDrag || isWordOrParagraphClick else { return }

        request(pid: start.pid, startPoint: start.point, endPoint: point, input: false, noSelection: {})
    }

    func translateSelection(noSelection: @escaping () -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(), AXIsProcessTrusted() else {
            dismiss()
            noSelection()
            return
        }
        request(pid: app.processIdentifier, startPoint: nil, endPoint: nil, input: false, noSelection: noSelection)
    }

    func translateInput() {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return }
        request(pid: app.processIdentifier, startPoint: nil, endPoint: nil, input: true, noSelection: {})
    }

    private func request(
        pid: pid_t,
        startPoint: CGPoint?,
        endPoint: CGPoint?,
        input: Bool,
        triggerSpaces: Int? = nil,
        noSelection: @escaping () -> Void
    ) {
        pendingSpace?.cancel()
        pendingSpace = nil
        dismiss()
        let isAutomaticDrag = (startPoint != nil || endPoint != nil)
        automatic = isAutomaticDrag
        let anchor = NSEvent.mouseLocation
        work = Task { [weak self] in
            guard let self else { return }
            if isAutomaticDrag { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            guard AXIsProcessTrusted() else {
                if triggerSpaces != nil || isAutomaticDrag { return }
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
                source = await self.reader.selection(
                    pid: pid,
                    startPoint: startPoint,
                    endPoint: endPoint,
                    isAutomaticDrag: isAutomaticDrag,
                    allowClipboardFallback: true
                )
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
                // 触控板惯性滚动不影响输入框内容，不应中断输入翻译。写回前会再次核对原文和光标。
                self.watchForInterruption(includingScroll: false)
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
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let bubble = TranslationBubble(message: message, result: result, permission: permission,
                                       close: { [weak self] in self?.dismiss() })
        let (content, frame) = bubble.layout(at: anchor, in: bounds)
        panel.contentView = content
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        popup = panel
        watchForInterruption()
    }

    private func watchForInterruption(includingScroll: Bool = true) {
        if dismissMonitor == nil {
            var events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .keyDown]
            if includingScroll { events.insert(.scrollWheel) }
            dismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] _ in
                self?.dismiss()
            }
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }
        }
    }

    /// 不取消 pendingSpace：翻译途中补按空格时，它可能刚由同一次按键排入，由 trackSpace 自行管理。
    private func dismiss() {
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

    private static let fontSize: CGFloat = 16
    private static let lineSpacing: CGFloat = 4
    private static let inset: CGFloat = 14
    var width: CGFloat = 372
    var cappedHeight: CGFloat?

    // 用同一份排版数据比较换行效果，避免在主线程反复创建长译文的 SwiftUI 视图。
    private func preferredWidth(maximum: CGFloat, availableHeight: CGFloat) -> CGFloat {
        var bestWidth = min(width, maximum)
        guard let result, bestWidth < maximum else { return bestWidth }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = Self.lineSpacing
        let text = NSAttributedString(string: result.text, attributes: [
            .font: NSFont.systemFont(ofSize: Self.fontSize), .paragraphStyle: paragraph
        ])
        let typesetter = CTFramesetterCreateWithAttributedString(text)
        var bestHeight = CGFloat.infinity
        for candidate in [bestWidth, 480, 600, 720, maximum] where candidate <= maximum {
            let constraint = CGSize(width: candidate - Self.inset * 2, height: .greatestFiniteMagnitude)
            let height = CTFramesetterSuggestFrameSizeWithConstraints(
                typesetter, CFRange(), nil, constraint, nil
            ).height
            // 硬换行较多时，增加宽度可能无益。
            if height < bestHeight {
                bestWidth = candidate
                bestHeight = height
            }
            if height <= min(availableHeight * 0.75, max(230, candidate * 0.7)) || candidate == maximum { break }
        }
        return bestWidth
    }

    @MainActor
    func layout(at anchor: CGPoint, in bounds: CGRect) -> (NSHostingView<Self>, CGRect) {
        let maxWidth = min(bounds.width, 816)
        let maxHeight = floor(bounds.height * 0.92)
        var bubble = self
        bubble.width = preferredWidth(maximum: maxWidth, availableHeight: bounds.height)
        let host = NSHostingView(rootView: bubble)
        var size = host.fittingSize
        // SwiftUI 的行高和断行可能与 Core Text 略有不同。需要滚动前先试最宽布局。
        if result != nil, size.height > maxHeight {
            if size.width < maxWidth {
                bubble.width = maxWidth
                host.rootView = bubble
                let wider = host.fittingSize
                if wider.height < size.height { size = wider }
            }
            if size.height > maxHeight {
                size.height = floor(bounds.height * 0.8)
                bubble.width = size.width
                bubble.cappedHeight = size.height
                host.rootView = bubble
            }
        }

        // 优先放在选区下方。上下都容不下时，尽量从侧面避开鼠标。
        let gap: CGFloat = 18
        var x = anchor.x - 24
        var y = anchor.y - gap - size.height
        if y < bounds.minY {
            if anchor.y + gap + size.height <= bounds.maxY {
                y = anchor.y + gap
            } else {
                if anchor.x + gap + size.width <= bounds.maxX {
                    x = anchor.x + gap
                } else if anchor.x - gap - size.width >= bounds.minX {
                    x = anchor.x - gap - size.width
                }
                y = anchor.y - size.height / 2
            }
        }
        x = max(bounds.minX, min(x, bounds.maxX - size.width))
        y = max(bounds.minY, min(y, bounds.maxY - size.height))
        return (host, CGRect(origin: CGPoint(x: x, y: y), size: size))
    }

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
                let translation = Text(result.text).font(.system(size: Self.fontSize)).lineSpacing(Self.lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if cappedHeight != nil {
                    ScrollView { translation }
                } else {
                    translation
                }
            }
            Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if permission {
                Button("打开辅助功能设置") {
                    close()
                    GlobalHotkeyManager.openAccessibilitySettings()
                }
            }
        }
        .padding(Self.inset)
        .frame(width: width, height: cappedHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
