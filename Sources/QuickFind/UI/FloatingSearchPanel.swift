import AppKit
import Quartz
import SwiftUI

final class QuickLookPreviewItem: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    init(url: URL) {
        self.previewItemURL = url
    }
}

/// Uses `NSWindow` (instead of `NSPanel`) so macOS Input Method Kit (Chinese Pinyin / CJK IME)
/// attaches cleanly and reliably whenever the search box becomes key.
final class FloatingSearchPanel: NSWindow, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var quickLookURL: URL?
    private weak var previousApp: NSRunningApplication?
    var onDismissed: (() -> Void)?
    var onDidBecomeKey: (() -> Void)?

    init(contentView: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.standardWindowButton(.closeButton)?.isHidden = true
        self.standardWindowButton(.miniaturizeButton)?.isHidden = true
        self.standardWindowButton(.zoomButton)?.isHidden = true

        // Float above normal windows, fullscreen apps, and other utility overlays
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

    func presentOnActiveScreen() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main

        if let visibleFrame = screen?.visibleFrame {
            let panelWidth: CGFloat = 760
            let panelHeight: CGFloat = 540
            let originX = visibleFrame.midX - panelWidth / 2
            let originY = visibleFrame.maxY - panelHeight - visibleFrame.height * 0.13
            setFrame(NSRect(x: originX, y: originY, width: panelWidth, height: panelHeight), display: true)
        }

        // Force-activate from background so the window truly becomes key and Chinese IME attaches
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeMain()
        orderFrontRegardless()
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
        if let ql = QLPreviewPanel.shared(), ql.isVisible {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isVisible else { return }
            if !self.isKeyWindow && !NSApp.isActive {
                self.dismissPanel(restorePreviousApp: false)
            }
        }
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
