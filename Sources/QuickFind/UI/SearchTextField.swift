import AppKit
import SwiftUI

struct SearchTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    var placeholder: String
    var isMultilineMode: Bool
    var focusToken: Int
    var onMoveUp: () -> Void
    var onMoveDown: () -> Void
    var onTabComplete: () -> Bool
    var onSubmit: (_ commandPressed: Bool) -> Void
    var onEscape: () -> Void
    var onCopyPath: () -> Void
    var onQuickLook: () -> Void
    var onMoveToTrash: () -> Void
    var onToggleRegex: () -> Void
    var onToggleCase: () -> Void
    var onTogglePath: () -> Void
    var onToggleTranslate: () -> Void
    var onOpenCleaner: () -> Void
    var onCopyTranslationIndex: (Int) -> Void
    var onOpenSettings: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let textView = PlaceholderTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 36))
        textView.delegate = context.coordinator
        textView.onKeyEvent = { event in
            context.coordinator.handleKeyDown(event)
        }
        textView.onLayoutHeightChanged = { height in
            context.coordinator.updateHeight(height)
        }

        textView.minSize = NSSize(width: 0, height: 32)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.focusRingType = .none
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.font = NSFont.systemFont(ofSize: 16, weight: .regular)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.textContainerInset = NSSize(width: 4, height: 6)

        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = 2

        textView.placeholderString = placeholder
        scrollView.documentView = textView
        context.coordinator.textView = textView

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? PlaceholderTextView else { return }

        if textView.placeholderString != placeholder {
            textView.placeholderString = placeholder
            textView.needsDisplay = true
        }

        let targetFontSize: CGFloat = (isMultilineMode || text.count > 48 || text.contains("\n")) ? 15.0 : 16.5
        if textView.font?.pointSize != targetFontSize {
            textView.font = NSFont.systemFont(ofSize: targetFontSize, weight: .regular)
        }

        // Never overwrite string while Chinese/CJK IME is actively composing marked text!
        if !textView.hasMarkedText() && textView.string != text {
            textView.string = text
            let len = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: len, length: 0))
            textView.needsDisplay = true
            context.coordinator.recalculateHeight()
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                guard let window = textView.window else { return }
                window.makeFirstResponder(textView)
                textView.inputContext?.activate()
                if !textView.hasMarkedText() {
                    let len = (textView.string as NSString).length
                    textView.setSelectedRange(NSRange(location: 0, length: len))
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SearchTextField
        weak var textView: PlaceholderTextView?
        var lastFocusToken: Int = -1

        init(parent: SearchTextField) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? PlaceholderTextView else { return }
            tv.needsDisplay = true
            recalculateHeight()

            if tv.hasMarkedText() {
                return
            }
            if parent.text != tv.string {
                parent.text = tv.string
            }
        }

        func recalculateHeight() {
            guard let tv = textView,
                  let layoutManager = tv.layoutManager,
                  let container = tv.textContainer else { return }
            layoutManager.ensureLayout(for: container)
            let used = layoutManager.usedRect(for: container).height + tv.textContainerInset.height * 2 + 2
            updateHeight(used)
        }

        func updateHeight(_ rawHeight: CGFloat) {
            let clamped = max(34, ceil(rawHeight))
            if abs(parent.measuredHeight - clamped) > 0.5 {
                DispatchQueue.main.async {
                    self.parent.measuredHeight = clamped
                }
            }
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() {
                return false
            }

            let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
            let hasExplicitNewlines = textView.string.contains("\n")
            let navigateTextLines = parent.isMultilineMode
                ? (hasExplicitNewlines || parent.measuredHeight > 48)
                : (hasExplicitNewlines && !DirectPathResolver.isDirectPathQuery(textView.string))

            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                // In translation mode (or explicit multi-line text), let Up/Down move cursor across text lines;
                // in file search mode, soft-wrapped long paths still let Up/Down navigate the results list!
                if navigateTextLines {
                    return false
                }
                parent.onMoveUp()
                return true

            case #selector(NSResponder.moveDown(_:)):
                if navigateTextLines {
                    return false
                }
                parent.onMoveDown()
                return true

            case #selector(NSResponder.insertTab(_:)):
                if parent.onTabComplete() {
                    return true
                }
                return false

            case #selector(NSResponder.insertNewline(_:)),
                 #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                // Shift+Enter or Option+Enter inserts a literal newline for multi-paragraph editing!
                if flags.contains(.shift) || flags.contains(.option) {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                parent.onSubmit(flags.contains(.command))
                return true

            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true

            default:
                return false
            }
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            if let tv = textView, tv.hasMarkedText() {
                return false
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command else { return false }

            // ⌘ + Delete (keyCode 51) moves selected file to Trash
            if event.keyCode == 51 {
                parent.onMoveToTrash()
                return true
            }

            switch event.charactersIgnoringModifiers?.lowercased() {
            case "r":
                parent.onToggleRegex()
                return true
            case "i":
                parent.onToggleCase()
                return true
            case "p":
                parent.onTogglePath()
                return true
            case "t":
                parent.onToggleTranslate()
                return true
            case "d":
                parent.onOpenCleaner()
                return true
            case "1", "2", "3", "4", "5":
                if let digit = Int(event.charactersIgnoringModifiers ?? "") {
                    parent.onCopyTranslationIndex(digit - 1)
                    return true
                }
                return false
            case "y":
                parent.onQuickLook()
                return true
            case ",":
                parent.onOpenSettings()
                return true
            case "c":
                if let tv = textView, tv.selectedRange().length > 0 {
                    return false
                }
                parent.onCopyPath()
                return true
            default:
                return false
            }
        }
    }
}

final class PlaceholderTextView: NSTextView {
    var placeholderString: String = ""
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onLayoutHeightChanged: ((CGFloat) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let onKeyEvent = onKeyEvent, onKeyEvent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        // Always paste plain text so copying from web pages or PDFs keeps clean uniform font
        pasteAsPlainText(sender)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let lm = layoutManager, let tc = textContainer {
            lm.ensureLayout(for: tc)
            let h = lm.usedRect(for: tc).height + textContainerInset.height * 2 + 2
            onLayoutHeightChanged?(h)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: self.font ?? NSFont.systemFont(ofSize: 15.5),
                .foregroundColor: NSColor.placeholderTextColor
            ]
            let insetX = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 2)
            let insetY = textContainerInset.height
            let rect = NSRect(
                x: insetX,
                y: insetY,
                width: max(0, bounds.width - insetX * 2),
                height: max(0, bounds.height - insetY * 2)
            )
            (placeholderString as NSString).draw(in: rect, withAttributes: attrs)
        }
    }
}
