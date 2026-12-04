import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

public enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case captureFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "需要开启「屏幕录制」权限：请在 系统设置 → 隐私与安全性 → 屏幕录制 中允许 QuickFind。"
        case .displayNotFound:
            return "未检测到可用的显示器"
        case .captureFailed(let msg):
            return "截图失败：\(msg)"
        case .cancelled:
            return "已取消选择区域"
        }
    }
}

public struct SelectedScreenRegion: Sendable {
    /// Display-local rectangle in points with TOP-LEFT origin (ready for SCStreamConfiguration.sourceRect)
    public let displayLocalRectTopLeft: CGRect
    /// Global AppKit screen rectangle in points with BOTTOM-LEFT origin (for framing overlays)
    public let globalAppKitRect: CGRect
    public let displayID: CGDirectDisplayID
    public let backingScaleFactor: CGFloat
}

@MainActor
public enum ScreenCaptureService {

    public static func hasScreenRecordingPermission(promptIfNeeded: Bool = false) -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        if promptIfNeeded {
            return CGRequestScreenCaptureAccess()
        }
        return false
    }

    public static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Captures the active screen (where the mouse cursor is located) at native Retina resolution.
    public static func captureFullscreen(excludingWindowNumbers: [Int] = []) async throws -> CGImage {
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main
        guard let screen = targetScreen,
              let displayID = displayID(for: screen) else {
            throw ScreenCaptureError.displayNotFound
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            _ = hasScreenRecordingPermission(promptIfNeeded: true)
            throw ScreenCaptureError.permissionDenied
        }

        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw ScreenCaptureError.displayNotFound
        }

        let excludedSet = Set(excludingWindowNumbers)
        let excludedWindows = content.windows.filter { excludedSet.contains(Int($0.windowID)) }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)

        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.width = max(1, Int(round(CGFloat(scDisplay.width) * scale)))
        config.height = max(1, Int(round(CGFloat(scDisplay.height) * scale)))
        config.scalesToFit = false
        config.showsCursor = false

        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }
    }

    /// Captures a specific region previously chosen via `RegionSelectionOverlayController`.
    public static func captureRegion(_ region: SelectedScreenRegion, excludingWindowNumbers: [Int] = []) async throws -> CGImage {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            _ = hasScreenRecordingPermission(promptIfNeeded: true)
            throw ScreenCaptureError.permissionDenied
        }

        guard let scDisplay = content.displays.first(where: { $0.displayID == region.displayID }) ?? content.displays.first else {
            throw ScreenCaptureError.displayNotFound
        }

        let excludedSet = Set(excludingWindowNumbers)
        let excludedWindows = content.windows.filter { excludedSet.contains(Int($0.windowID)) }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)

        let scale = region.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = region.displayLocalRectTopLeft
        config.width = max(2, Int(round(region.displayLocalRectTopLeft.width * scale)))
        config.height = max(2, Int(round(region.displayLocalRectTopLeft.height * scale)))
        config.scalesToFit = false
        config.showsCursor = false

        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }
    }

    public static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
            CGDirectDisplayID($0.uint32Value)
        }
    }
}

// MARK: - Full-Screen Crosshair Region Selector (Shared by Screenshot & Region Recording)

@MainActor
public final class RegionSelectionOverlayController {
    private var overlayWindows: [SelectionOverlayWindow] = []
    private var completion: ((SelectedScreenRegion?) -> Void)?
    private var escMonitor: Any?

    public init() {}

    public func beginSelection(hint: String, completion: @escaping (SelectedScreenRegion?) -> Void) {
        cleanup()
        self.completion = completion

        NSCursor.crosshair.push()
        NSApp.activate(ignoringOtherApps: true)

        for screen in NSScreen.screens {
            let win = SelectionOverlayWindow(screen: screen, hint: hint) { [weak self] localRectBottomLeft in
                guard let self = self else { return }
                guard let rect = localRectBottomLeft, rect.width >= 6, rect.height >= 6,
                      let displayID = ScreenCaptureService.displayID(for: screen) else {
                    self.finish(with: nil)
                    return
                }

                // Convert screen-local bottom-left rect -> top-left display-local rect for SCStreamConfiguration.sourceRect
                let topLeftY = screen.frame.height - rect.maxY
                let topLeftRect = CGRect(
                    x: rect.minX,
                    y: topLeftY,
                    width: rect.width,
                    height: rect.height
                )
                let globalRect = CGRect(
                    x: screen.frame.minX + rect.minX,
                    y: screen.frame.minY + rect.minY,
                    width: rect.width,
                    height: rect.height
                )
                let region = SelectedScreenRegion(
                    displayLocalRectTopLeft: topLeftRect,
                    globalAppKitRect: globalRect,
                    displayID: displayID,
                    backingScaleFactor: screen.backingScaleFactor
                )
                self.finish(with: region)
            } onCancel: { [weak self] in
                self?.finish(with: nil)
            }

            overlayWindows.append(win)
            win.makeKeyAndOrderFront(nil)
            win.orderFrontRegardless()
        }

        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.finish(with: nil)
                return nil
            }
            return event
        }
    }

    private func finish(with region: SelectedScreenRegion?) {
        let cb = completion
        completion = nil
        cleanup()
        // Wait briefly so macOS compositor removes the overlay window before ScreenCaptureKit takes the frame
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            cb?(region)
        }
    }

    private func cleanup() {
        if let mon = escMonitor {
            NSEvent.removeMonitor(mon)
            escMonitor = nil
        }
        for win in overlayWindows {
            win.orderOut(nil)
        }
        overlayWindows.removeAll()
        NSCursor.pop()
    }
}

private final class SelectionOverlayWindow: NSWindow {
    init(
        screen: NSScreen,
        hint: String,
        onSelected: @escaping (CGRect?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.setFrame(screen.frame, display: true)
        self.level = .screenSaver
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false

        let view = SelectionOverlayView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            backingScale: screen.backingScaleFactor,
            hint: hint,
            onSelected: onSelected,
            onCancel: onCancel
        )
        self.contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class SelectionOverlayView: NSView {
    private let backingScale: CGFloat
    private let hint: String
    private let onSelected: (CGRect?) -> Void
    private let onCancel: () -> Void

    private var dragStart: NSPoint?
    private var dragCurrent: NSPoint?
    private var hoverPoint: NSPoint?

    init(
        frame: NSRect,
        backingScale: CGFloat,
        hint: String,
        onSelected: @escaping (CGRect?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.backingScale = backingScale
        self.hint = hint
        self.onSelected = onSelected
        self.onCancel = onCancel
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseMoved(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        dragStart = p
        dragCurrent = p
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        dragCurrent = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = dragStart else {
            onCancel()
            return
        }
        let end = convert(event.locationInWindow, from: nil)
        let rect = normalizedRect(from: start, to: end)
        if rect.width < 6 || rect.height < 6 {
            onCancel()
        } else {
            onSelected(rect)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()

        if let start = dragStart, let current = dragCurrent {
            let sel = normalizedRect(from: start, to: current)
            if sel.width >= 2 && sel.height >= 2 {
                NSGraphicsContext.saveGraphicsState()
                NSColor.clear.setFill()
                sel.fill(using: .copy)
                NSGraphicsContext.restoreGraphicsState()

                // Crisp accent border around selection
                NSColor.systemBlue.setStroke()
                let border = NSBezierPath(rect: sel.insetBy(dx: 0.5, dy: 0.5))
                border.lineWidth = 1.8
                border.stroke()

                // Corner handles
                NSColor.white.setFill()
                for pt in [
                    NSPoint(x: sel.minX, y: sel.minY),
                    NSPoint(x: sel.maxX, y: sel.minY),
                    NSPoint(x: sel.minX, y: sel.maxY),
                    NSPoint(x: sel.maxX, y: sel.maxY)
                ] {
                    NSBezierPath(ovalIn: NSRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)).fill()
                }

                // Live pixel size badge
                let pxW = Int(round(sel.width * backingScale))
                let pxH = Int(round(sel.height * backingScale))
                let badge = "\(pxW) × \(pxH) px"
                drawBadge(text: badge, near: NSPoint(x: sel.minX, y: sel.maxY + 8))
            }
        } else {
            // Subtle crosshair guide lines before dragging
            if let hp = hoverPoint {
                NSColor.white.withAlphaComponent(0.35).setStroke()
                let guides = NSBezierPath()
                guides.lineWidth = 0.75
                guides.move(to: NSPoint(x: hp.x, y: 0))
                guides.line(to: NSPoint(x: hp.x, y: bounds.height))
                guides.move(to: NSPoint(x: 0, y: hp.y))
                guides.line(to: NSPoint(x: bounds.width, y: hp.y))
                guides.stroke()
            }

            // Center-top floating prompt pill
            let pillText = "\(hint) · Esc / 右键取消"
            drawBadge(text: pillText, centeredAt: NSPoint(x: bounds.midX, y: bounds.maxY - 64))
        }
    }

    private func normalizedRect(from a: NSPoint, to b: NSPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    private func drawBadge(text: String, near origin: NSPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let sz = str.size()
        let padX: CGFloat = 10
        let padY: CGFloat = 5
        let w = sz.width + padX * 2
        let h = sz.height + padY * 2
        let x = min(max(8, origin.x), bounds.width - w - 8)
        let y = origin.y + h > bounds.height - 8 ? max(8, origin.y - h - 18) : origin.y
        let rect = NSRect(x: x, y: y, width: w, height: h)
        NSColor(calibratedWhite: 0.08, alpha: 0.84).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        str.draw(at: NSPoint(x: rect.minX + padX, y: rect.minY + padY))
    }

    private func drawBadge(text: String, centeredAt center: NSPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let sz = str.size()
        let padX: CGFloat = 16
        let padY: CGFloat = 8
        let rect = NSRect(
            x: center.x - (sz.width + padX * 2) * 0.5,
            y: center.y - (sz.height + padY * 2) * 0.5,
            width: sz.width + padX * 2,
            height: sz.height + padY * 2
        )
        NSColor(calibratedWhite: 0.08, alpha: 0.82).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
        str.draw(at: NSPoint(x: rect.minX + padX, y: rect.minY + padY))
    }
}
