import AppKit
import ApplicationServices
import Carbon

// AX 调用可能等待其他进程，放在独立执行器上，避免阻塞搜索框和主线程。
actor ExternalText {
    struct Input: @unchecked Sendable {
        fileprivate let element: AXUIElement
        fileprivate let value: String
        fileprivate let range: CFRange
        let text: String

        // 使用 AX 的 UTF-16 光标位置。网页富文本编辑器可能把相邻空格存为不换行空格。
        func removingTriggerSpaces(_ count: Int) -> String? {
            guard range.length == 0, range.location > 0 else { return nil }
            let raw = value as NSString
            var start = range.location
            while start > 0, range.location - start < count,
                  [0x20, 0x00A0, 0x202F, 0x3000].contains(raw.character(at: start - 1)) {
                start -= 1
            }
            let span = NSRange(location: start, length: range.location - start)
            // 拼音等输入法会用第一下空格上屏候选词，这一下计入了按键次数却不会写进输入框，允许少一个。
            // 系统可能把双空格变成句号。保留标点参与翻译，避免误删用户原有的句号。
            if span.length < count - 1 {
                guard span.length > 0, start > 0,
                      [0x2E, 0x3002, 0xFF0E].contains(raw.character(at: start - 1)) else { return nil }
            }
            return raw.replacingCharacters(in: span, with: "")
        }
    }

    /// UI chrome controls where mouse drags should NEVER trigger automatic selection translation.
    private static let nonTextChromeRoles: Set<String> = [
        kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole,
        kAXMenuButtonRole, kAXMenuItemRole, kAXMenuBarItemRole, kAXMenuBarRole, kAXMenuRole,
        kAXSliderRole, kAXValueIndicatorRole, kAXScrollBarRole, kAXSplitterRole,
        kAXToolbarRole, kAXTabGroupRole, "AXTitleBar", "AXCloseButton", "AXMinimizeButton",
        "AXZoomButton", "AXFullScreenButton", "AXDockItem", "AXDesktop",
        kAXImageRole, kAXColorWellRole, kAXIncrementorRole, kAXBusyIndicatorRole,
        kAXProgressIndicatorRole, kAXRulerRole, kAXRulerMarkerRole, kAXMatteRole
    ]

    /// Additional container roles where clipboard `⌘C` fallback must not run during automatic drags
    /// (e.g. Finder file lists, sidebar outlines, icon grids).
    private static let clipboardDisallowedRoles: Set<String> = nonTextChromeRoles.union([
        kAXOutlineRole, kAXTableRole, kAXBrowserRole
    ])

    /// System/desktop apps where automatic clipboard `⌘C` fallback should not run.
    private static let clipboardDisallowedBundles: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.loginwindow",
        "com.apple.SystemUIServer",
        "com.apple.Spotlight",
        "com.apple.screencaptureui"
    ]

    nonisolated static func isRoleEligibleForAutomaticSelection(_ role: String?) -> Bool {
        guard let role else { return true }
        return !nonTextChromeRoles.contains(role)
    }

    nonisolated static func isRoleEligibleForClipboardFallback(_ role: String?, bundleId: String?) -> Bool {
        if let bundleId, clipboardDisallowedBundles.contains(bundleId) {
            return false
        }
        guard let role else { return true }
        return !clipboardDisallowedRoles.contains(role)
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private func element(_ source: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(source, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func protected(_ element: AXUIElement) -> Bool {
        (attribute(element, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
            || (attribute(element, "AXProtectedContent") as? Bool) == true
    }

    private func focus(_ pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let focused = element(app, kAXFocusedUIElementAttribute), !protected(focused) else { return nil }
        return focused
    }

    private func selectedText(_ source: AXUIElement) -> String? {
        if let text = attribute(source, kAXSelectedTextAttribute) as? String, !text.isEmpty { return text }
        // Chromium、Electron 和 WebKit 的正文选区可能横跨多个节点，使用网页级文本标记读取。
        guard let markers = attribute(source, kAXSelectedTextMarkerRangeAttribute) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            source, kAXStringForTextMarkerRangeParameterizedAttribute as CFString, markers, &value
        ) == .success else { return nil }
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    /// Walks up to 96 ancestor levels (handling deep React/Tailwind/Shadow DOMs and nested native containers)
    /// checking direct selected text & WebArea marker ranges at every level.
    private func readSelectionWalkingUp(from startNode: AXUIElement?) -> String? {
        var current = startNode
        for _ in 0..<96 {
            guard !Task.isCancelled, let node = current else { return nil }
            if protected(node) { return nil }
            if let text = selectedText(node), !text.isEmpty {
                return text
            }
            let role = attribute(node, kAXRoleAttribute) as? String
            if role == kAXWindowRole || role == kAXApplicationRole { return nil }
            current = element(node, kAXParentAttribute)
        }
        return nil
    }

    private func hitElement(app: AXUIElement, at point: CGPoint?) -> AXUIElement? {
        guard let point else { return nil }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success else { return nil }
        return hit
    }

    /// Reads the currently selected text globally across ANY macOS app or browser:
    /// 1. Direct AX read from hit-tested end/start nodes and their ancestor chain (up to 96 hops) + focused element.
    /// 2. Safe, non-destructive temporary clipboard `⌘C` fallback when apps/webpages (Chromium/Electron/PDF/WeChat/iframes)
    ///    do not expose `AXSelectedText` reliably, restoring the user's exact clipboard immediately afterward.
    func selection(
        pid: pid_t,
        startPoint: CGPoint?,
        endPoint: CGPoint?,
        isAutomaticDrag: Bool,
        allowClipboardFallback: Bool = true
    ) async -> String? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(), pid != getpid(),
              let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier == pid else {
            return nil
        }

        let bundleId = frontApp.bundleIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.35)

        let endHit = hitElement(app: app, at: endPoint)
        let startHit = hitElement(app: app, at: startPoint)

        if let endHit, protected(endHit) { return nil }
        if let startHit, protected(startHit) { return nil }

        let endRole = endHit.flatMap { attribute($0, kAXRoleAttribute) as? String }
        let startRole = startHit.flatMap { attribute($0, kAXRoleAttribute) as? String }

        // Guard automatic mouse drags against non-text UI chrome (scrollbars, sliders, splitters, buttons, titlebar).
        if isAutomaticDrag {
            let endEligible = Self.isRoleEligibleForAutomaticSelection(endRole)
            let startEligible = Self.isRoleEligibleForAutomaticSelection(startRole)
            if !endEligible && !startEligible {
                return nil
            }
        }

        // Stage 1: Zero-clipboard direct Accessibility read (check endHit -> startHit -> focused).
        if let text = readSelectionWalkingUp(from: endHit) {
            return text
        }
        if let text = readSelectionWalkingUp(from: startHit) {
            return text
        }
        if let focused = element(app, kAXFocusedUIElementAttribute), !protected(focused) {
            if let text = readSelectionWalkingUp(from: focused) {
                return text
            }
        }

        // Stage 2: Safe temporary clipboard `⌘C` fallback for websites/apps that don't expose AX selection
        // (deep/custom DOMs, iframes, Electron apps like T3 Code / VS Code / Slack / Notion, WeChat, PDFs, etc.).
        guard allowClipboardFallback, !Task.isCancelled else { return nil }
        if isAutomaticDrag {
            let roleForFallback = endRole ?? startRole
            guard Self.isRoleEligibleForClipboardFallback(roleForFallback, bundleId: bundleId) else {
                return nil
            }
        }

        return await TemporaryCopy.capture(from: pid)
    }

    private func isField(_ node: AXUIElement) -> Bool {
        guard let role = attribute(node, kAXRoleAttribute) as? String else { return false }
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
    }

    func input(pid: pid_t) -> Input? {
        guard let field = focus(pid), isField(field),
              attribute(field, kAXTextInputMarkedTextMarkerRangeAttribute) == nil,
              let raw = attribute(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(raw) == AXValueGetTypeID(), AXValueGetType(raw as! AXValue) == .cfRange,
              let value = attribute(field, kAXValueAttribute) as? String else { return nil }
        var range = CFRange()
        let text = value as NSString
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range),
              range.location >= 0, range.length >= 0,
              range.location <= text.length, range.length <= text.length - range.location else { return nil }
        let selected = range.length == 0 ? value : text.substring(with: NSRange(location: range.location, length: range.length))
        guard !selected.isEmpty else { return nil }
        return Input(element: field, value: value, range: range, text: selected)
    }

    private func matches(_ original: Input, pid: pid_t, range: CFRange) -> Bool {
        guard let now = input(pid: pid) else { return false }
        return CFEqual(now.element, original.element)
            && now.value.utf16.elementsEqual(original.value.utf16)
            && now.range.location == range.location && now.range.length == range.length
    }

    private func select(_ range: CFRange, in field: AXUIElement) -> Bool {
        var target = range
        guard let value = AXValueCreate(.cfRange, &target) else { return false }
        return AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    // 网页编辑器可能先应答 AX 再更新选区。只等待原光标变为目标选区，不重复全选。
    private func waitForSelection(_ target: CFRange, original: Input, pid: pid_t) async -> Bool {
        for delay in [0, 15, 25, 45, 70, 120, 160] {
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard !Task.isCancelled, let now = input(pid: pid),
                  CFEqual(now.element, original.element),
                  now.value.utf16.elementsEqual(original.value.utf16) else { return false }
            if now.range.location == target.location && now.range.length == target.length { return true }
            guard now.range.location == original.range.location,
                  now.range.length == original.range.length else { return false }
        }
        return false
    }

    private func verify(_ original: Input, pid: pid_t, expected: String) async -> Bool {
        // 部分网页编辑器异步提交，AX 返回 success 只能说明它接收了请求。
        for delay in [0, 40, 80] {
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard let focused = focus(pid), CFEqual(focused, original.element),
                  let value = attribute(focused, kAXValueAttribute) as? String else { return false }
            if value == expected { return true }
            if value != original.value || Task.isCancelled { return false }
        }
        return false
    }

    func replace(pid: pid_t, original: Input, with translation: String) async -> Bool {
        guard !translation.isEmpty, !Task.isCancelled, pid != getpid(),
              matches(original, pid: pid, range: original.range) else { return false }
        let whole = original.range.length == 0
        let target = whole ? CFRange(location: 0, length: original.value.utf16.count) : original.range
        let expected = (original.value as NSString).replacingCharacters(
            in: NSRange(location: target.location, length: target.length), with: translation
        )
        guard expected != original.value else { return false }

        // 让编辑器以一次替换完成修改，绝不先删除原文或模拟回车。
        if whole && !select(target, in: original.element) { return false }
        defer {
            // 只有我们自己的全选仍原封不动时才恢复光标，不碰后续用户选区。
            if whole && matches(original, pid: pid, range: target) {
                _ = select(original.range, in: original.element)
            }
        }
        if whole {
            guard await waitForSelection(target, original: original, pid: pid) else { return false }
        }
        guard !Task.isCancelled else { return false }
        var writable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(original.element, kAXSelectedTextAttribute as CFString, &writable) == .success,
           writable.boolValue {
            _ = AXUIElementSetAttributeValue(original.element, kAXSelectedTextAttribute as CFString, translation as CFString)
            if await verify(original, pid: pid, expected: expected) { return true }
        }

        // 富文本编辑器可能只接受原生粘贴。必须再次核对进程、控件、原文和选区，避免重复插入。
        guard !Task.isCancelled, matches(original, pid: pid, range: target),
              let paste = await TemporaryPaste.prepare(translation) else { return false }
        var sent = false
        if !Task.isCancelled && matches(original, pid: pid, range: target) {
            sent = await paste.send(to: pid)
        }
        // 用户取消翻译也要归还剪贴板。若已复制了别的内容则不覆盖。
        if sent {
            await Task.detached { try? await Task.sleep(for: .milliseconds(240)) }.value
        }
        await paste.restore()
        guard sent else { return false }
        return await verify(original, pid: pid, expected: expected)
    }
}

// MARK: - Non-Destructive Temporary Clipboard Helpers

/// Safely reads selection from apps/webpages that don't expose AXSelectedText by backing up the clipboard,
/// posting `⌘C` to the frontmost app, reading plain text (ignoring file URLs), and restoring the clipboard immediately.
@MainActor
private enum TemporaryCopy {
    static func capture(from pid: pid_t) async -> String? {
        guard !Task.isCancelled, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            return nil
        }

        let board = NSPasteboard.general
        let initialChangeCount = board.changeCount
        guard let backup = snapshotPasteboard(board) else { return nil }

        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else {
            return nil
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)

        var copiedCount = initialChangeCount
        for delay in [15, 20, 25, 30, 35, 45] {
            try? await Task.sleep(for: .milliseconds(delay))
            if Task.isCancelled { break }
            if board.changeCount != initialChangeCount {
                copiedCount = board.changeCount
                break
            }
        }

        guard copiedCount != initialChangeCount else {
            // App didn't copy anything (e.g. empty whitespace drag) — clipboard was never modified.
            return nil
        }

        let isFileCopy = (board.types?.contains(.fileURL) == true)
        let copiedText: String? = isFileCopy ? nil : board.string(forType: .string)

        // Restore the user's original clipboard immediately if no external change occurred after our copy.
        if board.changeCount == copiedCount {
            board.clearContents()
            if !backup.isEmpty {
                board.writeObjects(backup)
            }
        }

        guard !Task.isCancelled, let text = copiedText, !text.isEmpty else { return nil }
        return text
    }

    fileprivate static func snapshotPasteboard(_ board: NSPasteboard) -> [NSPasteboardItem]? {
        let originals = board.pasteboardItems
        guard originals != nil || board.types?.isEmpty == true else { return nil }
        var saved: [NSPasteboardItem] = []
        for original in originals ?? [] {
            let copy = NSPasteboardItem()
            guard !original.types.isEmpty else { return nil }
            for type in original.types {
                guard let data = original.data(forType: type), copy.setData(data, forType: type) else { return nil }
            }
            saved.append(copy)
        }
        return saved
    }
}

// 临时借用系统剪贴板，只在直接写入无效时使用，原内容不落盘。
@MainActor
private final class TemporaryPaste {
    private let items: [NSPasteboardItem]
    private let version: Int

    private init(items: [NSPasteboardItem], version: Int) {
        self.items = items
        self.version = version
    }

    static func prepare(_ text: String) -> TemporaryPaste? {
        let board = NSPasteboard.general
        let before = board.changeCount
        guard let saved = TemporaryCopy.snapshotPasteboard(board) else { return nil }
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string),
              item.setData(Data(), forType: .init("org.nspasteboard.TransientType")),
              !Task.isCancelled, board.changeCount == before else { return nil }
        board.clearContents()
        guard board.writeObjects([item]) else {
            if !saved.isEmpty { board.writeObjects(saved) }
            return nil
        }
        return TemporaryPaste(items: saved, version: board.changeCount)
    }

    func send(to pid: pid_t) -> Bool {
        guard !Task.isCancelled, !IsSecureEventInputEnabled(),
              NSPasteboard.general.changeCount == version,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    func restore() {
        let board = NSPasteboard.general
        guard board.changeCount == version else { return }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}
