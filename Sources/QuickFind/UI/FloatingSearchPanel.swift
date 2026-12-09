import AppKit
import Quartz
import SwiftUI

final class QuickLookPreviewItem: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    init(url: URL) {
        self.previewItemURL = url
    }
}

/// Unified translucent workspace window using `NSWindow` (instead of `NSPanel`) so macOS Input Method Kit
/// (Chinese Pinyin / CJK IME) attaches reliably on Search/Translate tabs, while Studio tabs (Capture /
/// Recorder / Cleaner / Settings) behave like a full resizable macOS workspace with native sheets/panels.
final class FloatingSearchPanel: NSWindow, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var quickLookURL: URL?
    private weak var previousApp: NSRunningApplication?
    private var preZoomFrame: NSRect?

    var shouldAutoDismissOnResignKey: Bool = true
    var preferredSize: CGSize = WorkspaceTab.search.preferredWindowSize

    var onDismissed: (() -> Void)?
    var onDidBecomeKey: (() -> Void)?
    var onSelectTab: ((WorkspaceTab) -> Void)?
    var onToggleSidebar: (() -> Void)?

    init(contentView: NSView) {
        let initialSize = WorkspaceTab.search.preferredWindowSize
        super.init(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )

        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.standardWindowButton(.closeButton)?.isHidden = true
        self.standardWindowButton(.miniaturizeButton)?.isHidden = true
        self.standardWindowButton(.zoomButton)?.isHidden = true

        self.minSize = NSSize(width: 780, height: 500)
        self.level = .popUpMenu
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true
        self.isMovableByWindowBackground = true
        self.isReleasedWhenClosed = false

        self.contentView = contentView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func becomeKey() {
        super.becomeKey()
        onDidBecomeKey?()
    }

    func applyWindowStyle(for tab: WorkspaceTab, animateResize: Bool = true) {
        shouldAutoDismissOnResignKey = tab.autoDismissesOnResignKey
        preferredSize = tab.preferredWindowSize

        // Quick Spotlight tabs float above fullscreen apps and allow background dragging;
        // Studio/Viewer tabs use normal level & managed cycle behavior so Dock, ⌘+Tab, and Mission Control treat them as first-class windows!
        self.level = tab.autoDismissesOnResignKey ? .popUpMenu : .normal
        self.collectionBehavior = tab.autoDismissesOnResignKey
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.managed, .participatesInCycle, .fullScreenAuxiliary]
        self.isMovableByWindowBackground = tab.autoDismissesOnResignKey

        guard isVisible else { return }
        resizeKeepingCentered(to: tab.preferredWindowSize, animate: animateResize)
    }

    /// Brings an already-visible window straight back to front without altering its position, size, or zoom
    /// (used when returning via Dock click or ⌘+Tab).
    func bringToFrontPreservingFrame() {
        NSApp.activate(ignoringOtherApps: true)
        if isMiniaturized {
            deminiaturize(nil)
        }
        makeKeyAndOrderFront(nil)
        makeMain()
    }

    func presentOnActiveScreen(for tab: WorkspaceTab? = nil) {
        if let tab = tab {
            shouldAutoDismissOnResignKey = tab.autoDismissesOnResignKey
            preferredSize = tab.preferredWindowSize
            self.level = tab.autoDismissesOnResignKey ? .popUpMenu : .normal
            self.collectionBehavior = tab.autoDismissesOnResignKey
                ? [.canJoinAllSpaces, .fullScreenAuxiliary]
                : [.managed, .participatesInCycle, .fullScreenAuxiliary]
            self.isMovableByWindowBackground = tab.autoDismissesOnResignKey
        }

        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main

        if let visibleFrame = screen?.visibleFrame {
            let w = min(preferredSize.width, visibleFrame.width - 32)
            let h = min(preferredSize.height, visibleFrame.height - 40)
            let originX = visibleFrame.midX - w / 2
            let originY: CGFloat
            if shouldAutoDismissOnResignKey {
                originY = max(visibleFrame.minY + 20, visibleFrame.maxY - h - visibleFrame.height * 0.11)
            } else {
                originY = visibleFrame.midY - h / 2
            }
            setFrame(NSRect(x: originX, y: originY, width: w, height: h), display: true)
        }

        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeMain()
        if shouldAutoDismissOnResignKey {
            orderFrontRegardless()
        }
    }

    private func resizeKeepingCentered(to targetSize: CGSize, animate: Bool) {
        let screen = self.screen ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(targetSize.width, vf.width - 32)
        let h = min(targetSize.height, vf.height - 40)

        var newX = frame.midX - w / 2
        var newY = frame.maxY - h
        newX = max(vf.minX + 16, min(vf.maxX - w - 16, newX))
        newY = max(vf.minY + 16, min(vf.maxY - h - 16, newY))

        let newFrame = NSRect(x: newX, y: newY, width: w, height: h)
        if abs(newFrame.width - frame.width) > 2 || abs(newFrame.height - frame.height) > 2 {
            preZoomFrame = nil
            setFrame(newFrame, display: true, animate: animate)
        }
    }

    /// Green traffic light: toggles between full visible screen workspace and previous window size.
    func toggleZoomWorkspace() {
        let targetScreen = self.screen ?? NSScreen.main
        guard let vf = targetScreen?.visibleFrame else { return }
        let fullFrame = vf.insetBy(dx: 12, dy: 12)

        if let restore = preZoomFrame {
            preZoomFrame = nil
            setFrame(restore, display: true, animate: true)
        } else {
            let alreadyMax = abs(frame.width - fullFrame.width) < 24 && abs(frame.height - fullFrame.height) < 24
            if alreadyMax {
                resizeKeepingCentered(to: preferredSize, animate: true)
            } else {
                preZoomFrame = frame
                setFrame(fullFrame, display: true, animate: true)
            }
        }
    }

    /// Yellow traffic light: if currently maximized, shrinks back to normal size; otherwise minimizes cleanly to the top status bar.
    func minimizeOrShrink() {
        if let restore = preZoomFrame {
            preZoomFrame = nil
            setFrame(restore, display: true, animate: true)
        } else {
            dismissPanel(restorePreviousApp: true)
        }
    }

    func dismissPanel(restorePreviousApp: Bool = false) {
        if let ql = QLPreviewPanel.shared(), ql.isVisible {
            ql.orderOut(nil)
        }
        orderOut(nil)
        if restorePreviousApp, let prev = previousApp {
            prev.activate(options: [])
        }
        previousApp = nil
        onDismissed?()
    }

    override func resignKey() {
        super.resignKey()
        guard shouldAutoDismissOnResignKey else { return }
        if let ql = QLPreviewPanel.shared(), ql.isVisible {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isVisible, self.shouldAutoDismissOnResignKey else { return }
            if !self.isKeyWindow && !NSApp.isActive {
                self.dismissPanel(restorePreviousApp: false)
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()

        // ⌘ + W closes window by hiding it to the top menu bar (keeps app running in status bar)
        if flags == .command && chars == "w" {
            dismissPanel(restorePreviousApp: true)
            return true
        }

        // ⌘ + \ toggles collapsible sidebar
        if flags == .command && chars == "\\" {
            onToggleSidebar?()
            return true
        }

        // ⌘ + , opens Settings tab
        if flags == .command && chars == "," {
            onSelectTab?(.settings)
            return true
        }

        // ⌃ + 1..6 switches primary sidebar tabs without colliding with ⌘1..5 translation copy
        if flags == .control {
            switch chars {
            case "1": onSelectTab?(.search); return true
            case "2": onSelectTab?(.translate); return true
            case "3": onSelectTab?(.viewer); return true
            case "4": onSelectTab?(.capture); return true
            case "5": onSelectTab?(.recorder); return true
            case "6": onSelectTab?(.cleaner); return true
            default: break
            }
        }

        return super.performKeyEquivalent(with: event)
    }

    override func performClose(_ sender: Any?) {
        // Intercept standard macOS window close so clicking close / ⌘W always minimizes to menu bar instead of terminating
        dismissPanel(restorePreviousApp: true)
    }

    func toggleQuickLook(for url: URL) {
        self.quickLookURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.reloadData()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - QLPreviewPanel Control

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard let url = quickLookURL else { return nil }
        return QuickLookPreviewItem(url: url)
    }
}
