import AppKit
import Quartz
import SwiftUI

final class QuickLookPreviewItem: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    init(url: URL) {
        self.previewItemURL = url
    }
}

/// Unified native macOS workspace window using `NSWindow` at standard `.normal` level (peer with Finder, T3 Code, Safari).
/// - Freely resizable to any dimensions with unbounded `maxSize` (no hidden SwiftUI/NSHostingView size caps)
/// - Green maximize button & titlebar double-click fill 100% of the active screen's `visibleFrame` edge-to-edge (zero margin gap)
/// - Preserves maximized state and user-dragged size across all sidebar tab switches (`搜索 / 翻译 / 看图 / 截图 / 录屏 / 清理 / 设置`)
/// - Supports native macOS Full Screen (`⌃⌘F`), Mission Control, Dock, and `⌘ + Tab` switching
final class FloatingSearchPanel: NSWindow, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var quickLookURL: URL?
    private weak var previousApp: NSRunningApplication?
    private var preZoomFrame: NSRect?
    private var isApplyingProgrammaticFrame: Bool = false
    private(set) var hasUserAdjustedFrame: Bool = false
    private(set) var isWindowMaximized: Bool = false {
        didSet {
            if isWindowMaximized != oldValue {
                onMaximizedStateChanged?(isWindowMaximized)
            }
        }
    }
    private(set) var isWindowFullScreen: Bool = false {
        didSet {
            if isWindowFullScreen != oldValue {
                onFullScreenStateChanged?(isWindowFullScreen)
            }
        }
    }

    var shouldAutoDismissOnResignKey: Bool = true
    var preferredSize: CGSize = WorkspaceTab.search.preferredWindowSize

    var onDismissed: (() -> Void)?
    var onDidBecomeKey: (() -> Void)?
    var onSelectTab: ((WorkspaceTab) -> Void)?
    var onToggleSidebar: (() -> Void)?
    var onMaximizedStateChanged: ((Bool) -> Void)?
    var onFullScreenStateChanged: ((Bool) -> Void)?

    init(contentView: NSView) {
        let initialSize = WorkspaceTab.search.preferredWindowSize
        super.init(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        // Use REAL macOS native traffic light buttons (Close / Minimize / Full Screen + hover tiling menu!)
        // Attach a compact transparent toolbar so macOS vertically centers the native traffic lights inside our 38pt titlebar.
        let compactToolbar = NSToolbar(identifier: "QuickFindUnifiedTitlebar")
        compactToolbar.showsBaselineSeparator = false
        self.toolbar = compactToolbar
        self.toolbarStyle = .unifiedCompact
        self.delegate = self

        self.minSize = NSSize(width: 780, height: 500)
        self.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        self.level = .normal
        self.collectionBehavior = [.fullScreenPrimary, .managed, .participatesInCycle]
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true
        self.isMovableByWindowBackground = false
        self.isReleasedWhenClosed = false

        self.contentView = contentView

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDidResizeOrMove),
            name: NSWindow.didResizeNotification,
            object: self
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDidResizeOrMove),
            name: NSWindow.didMoveNotification,
            object: self
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFullScreenTransition),
            name: NSWindow.didEnterFullScreenNotification,
            object: self
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFullScreenTransition),
            name: NSWindow.didExitFullScreenNotification,
            object: self
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func becomeKey() {
        super.becomeKey()
        onDidBecomeKey?()
    }

    @objc private func handleWindowDidResizeOrMove() {
        if !isApplyingProgrammaticFrame && isVisible {
            hasUserAdjustedFrame = true
        }
        updateMaximizedFlagFromCurrentFrame()
    }

    @objc private func handleFullScreenTransition() {
        isWindowFullScreen = styleMask.contains(.fullScreen)
        updateMaximizedFlagFromCurrentFrame()
    }

    /// Intercepts native macOS red close button so closing hides cleanly to the top status bar instead of terminating.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if styleMask.contains(.fullScreen) {
            toggleFullScreen(nil)
        }
        dismissPanel(restorePreviousApp: true)
        return false
    }

    private func setFrameProgrammatically(_ newFrame: NSRect, display: Bool, animate: Bool = false) {
        isApplyingProgrammaticFrame = true
        defer { isApplyingProgrammaticFrame = false }
        setFrame(newFrame, display: display, animate: animate)
    }

    private func effectiveMaxFrame(on targetScreen: NSScreen?) -> NSRect? {
        guard let screen = targetScreen ?? self.screen ?? NSScreen.main else { return nil }
        return constrainFrameRect(screen.visibleFrame, to: screen)
    }

    private func updateMaximizedFlagFromCurrentFrame() {
        let inFS = styleMask.contains(.fullScreen)
        isWindowFullScreen = inFS
        if inFS {
            isWindowMaximized = true
            return
        }
        guard let effectiveMax = effectiveMaxFrame(on: self.screen) else { return }
        let fillsVisible = abs(frame.width - effectiveMax.width) <= 8 && abs(frame.height - effectiveMax.height) <= 8
        isWindowMaximized = fillsVisible
    }

    func applyWindowStyle(for tab: WorkspaceTab, animateResize: Bool = true) {
        shouldAutoDismissOnResignKey = tab.autoDismissesOnResignKey
        preferredSize = tab.preferredWindowSize

        // Always stay at standard .normal peer level (same level as Finder, T3 Code, Safari)
        self.level = .normal
        self.collectionBehavior = [.fullScreenPrimary, .managed, .participatesInCycle]
        self.isMovableByWindowBackground = false

        guard isVisible else { return }

        // NEVER shrink or move the window if the user maximized it, entered native fullscreen, or manually resized/moved it!
        if isWindowMaximized || styleMask.contains(.fullScreen) || hasUserAdjustedFrame {
            return
        }

        // Before any user resize, only expand gently if the newly selected tab prefers more space — never shrink.
        let targetW = max(frame.width, tab.preferredWindowSize.width)
        let targetH = max(frame.height, tab.preferredWindowSize.height)
        if targetW > frame.width + 2 || targetH > frame.height + 2 {
            resizeKeepingCentered(to: CGSize(width: targetW, height: targetH), animate: animateResize)
        }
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
            self.level = .normal
            self.collectionBehavior = [.fullScreenPrimary, .managed, .participatesInCycle]
            self.isMovableByWindowBackground = false
        }

        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main

        if let visibleFrame = screen?.visibleFrame {
            if styleMask.contains(.fullScreen) {
                // Keep native fullscreen intact
            } else if isWindowMaximized {
                setFrameProgrammatically(visibleFrame, display: true, animate: false)
            } else if hasUserAdjustedFrame {
                // Preserve user's custom width, height & position (only clamp into screen if display changed)
                let w = min(max(minSize.width, frame.width), visibleFrame.width)
                let h = min(max(minSize.height, frame.height), visibleFrame.height)
                var x = frame.origin.x
                var y = frame.origin.y
                if x < visibleFrame.minX || x + w > visibleFrame.maxX || y < visibleFrame.minY || y + h > visibleFrame.maxY {
                    x = max(visibleFrame.minX, min(visibleFrame.maxX - w, x))
                    y = max(visibleFrame.minY, min(visibleFrame.maxY - h, y))
                }
                setFrameProgrammatically(NSRect(x: x, y: y, width: w, height: h), display: true, animate: false)
            } else {
                let w = min(preferredSize.width, visibleFrame.width)
                let h = min(preferredSize.height, visibleFrame.height)
                let originX = visibleFrame.midX - w / 2
                let originY = visibleFrame.midY - h / 2
                setFrameProgrammatically(NSRect(x: originX, y: originY, width: w, height: h), display: true, animate: false)
            }
        }

        updateMaximizedFlagFromCurrentFrame()
        NSApp.activate(ignoringOtherApps: true)
        if isMiniaturized {
            deminiaturize(nil)
        }
        makeKeyAndOrderFront(nil)
        makeMain()
    }

    private func resizeKeepingCentered(to targetSize: CGSize, animate: Bool) {
        let screen = self.screen ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(targetSize.width, vf.width)
        let h = min(targetSize.height, vf.height)

        var newX = frame.midX - w / 2
        var newY = frame.maxY - h
        newX = max(vf.minX, min(vf.maxX - w, newX))
        newY = max(vf.minY, min(vf.maxY - h, newY))

        let newFrame = NSRect(x: newX, y: newY, width: w, height: h)
        if abs(newFrame.width - frame.width) > 2 || abs(newFrame.height - frame.height) > 2 {
            preZoomFrame = nil
            setFrameProgrammatically(newFrame, display: true, animate: animate)
            updateMaximizedFlagFromCurrentFrame()
        }
    }

    /// Titlebar double-click (and Option+Green): fills 100% of the active display's constrained visible area
    /// (works reliably on both primary and secondary monitors!) or restores the previous window frame.
    func toggleZoomWorkspace() {
        if styleMask.contains(.fullScreen) {
            toggleFullScreen(nil)
            return
        }

        let targetScreen = self.screen ?? NSScreen.main
        guard let vf = targetScreen?.visibleFrame,
              let effectiveMax = effectiveMaxFrame(on: targetScreen) else { return }

        let alreadyMax = isWindowMaximized
            || (abs(frame.width - effectiveMax.width) <= 8 && abs(frame.height - effectiveMax.height) <= 8)
        if alreadyMax {
            isWindowMaximized = false
            if let restore = preZoomFrame {
                preZoomFrame = nil
                setFrameProgrammatically(restore, display: true, animate: true)
            } else {
                let w = min(preferredSize.width, vf.width)
                let h = min(preferredSize.height, vf.height)
                let centered = NSRect(x: vf.midX - w / 2, y: vf.midY - h / 2, width: w, height: h)
                setFrameProgrammatically(centered, display: true, animate: true)
            }
            updateMaximizedFlagFromCurrentFrame()
        } else {
            preZoomFrame = frame
            hasUserAdjustedFrame = true
            setFrameProgrammatically(effectiveMax, display: true, animate: true)
            isWindowMaximized = true
        }
    }

    /// Yellow traffic light: if maximized, restores prior size; otherwise minimizes/hides cleanly.
    func minimizeOrShrink() {
        if styleMask.contains(.fullScreen) {
            toggleFullScreen(nil)
            return
        }
        if isWindowMaximized, let restore = preZoomFrame {
            preZoomFrame = nil
            isWindowMaximized = false
            setFrameProgrammatically(restore, display: true, animate: true)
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
        // Never auto-hide if the user maximized the window or entered fullscreen (treat as a full app window like T3 Code!)
        guard shouldAutoDismissOnResignKey && !isWindowMaximized && !styleMask.contains(.fullScreen) else { return }
        if let ql = QLPreviewPanel.shared(), ql.isVisible {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self,
                  self.isVisible,
                  self.shouldAutoDismissOnResignKey,
                  !self.isWindowMaximized,
                  !self.styleMask.contains(.fullScreen) else { return }
            if !self.isKeyWindow && !NSApp.isActive {
                self.dismissPanel(restorePreviousApp: false)
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()

        // ⌃ + ⌘ + F toggles native macOS Full Screen (same shortcut as Finder / T3 Code / Safari)
        if flags == [.control, .command] && chars == "f" {
            toggleFullScreen(nil)
            return true
        }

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
