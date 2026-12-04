import AppKit
import CoreGraphics
import SwiftUI

/// Native AppKit high-performance image viewer canvas:
/// - Custom background color (default pure black) or transparency checkerboard
/// - Mouse-wheel / trackpad scroll -> Previous / Next sibling image (debounced)
/// - ⌘ + Scroll wheel or trackpad pinch -> Smooth zoom (10% ... 800%)
/// - Drag to pan when zoomed in; Double-click toggles Fit ↔ 100%
/// - Keyboard ← / → prev/next, Space toggles slideshow
struct ImageViewerCanvasView: NSViewRepresentable {
    let image: CGImage?
    let backgroundColor: NSColor
    let useCheckerboard: Bool
    @Binding var zoomScale: CGFloat
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onToggleSlideshow: () -> Void

    func makeNSView(context: Context) -> ImageViewerCanvasNSView {
        let view = ImageViewerCanvasNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: ImageViewerCanvasNSView, context: Context) {
        let imageChanged = (nsView.image !== image)
        nsView.image = image
        nsView.canvasBackgroundColor = backgroundColor
        nsView.useCheckerboard = useCheckerboard
        if imageChanged {
            nsView.resetPan()
        }
        if abs(nsView.zoomScale - zoomScale) > 0.001 {
            nsView.zoomScale = zoomScale
        }
        nsView.onZoomChanged = { newScale in
            DispatchQueue.main.async {
                if abs(zoomScale - newScale) > 0.001 {
                    zoomScale = newScale
                }
            }
        }
        nsView.onPrevious = onPrevious
        nsView.onNext = onNext
        nsView.onToggleSlideshow = onToggleSlideshow
        nsView.needsDisplay = true
    }
}

final class ImageViewerCanvasNSView: NSView {
    var image: CGImage?
    var canvasBackgroundColor: NSColor = .black
    var useCheckerboard: Bool = false
    /// `0` means Auto-Fit to viewport; positive values mean explicit zoom multiplier (1.0 = 100% actual pixels).
    var zoomScale: CGFloat = 0

    var onZoomChanged: ((CGFloat) -> Void)?
    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onToggleSlideshow: (() -> Void)?

    private var panOffset: CGPoint = .zero
    private var lastDragPoint: NSPoint?
    private var lastWheelStepTime: TimeInterval = 0
    private var wheelAccumY: CGFloat = 0

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func resetPan() {
        panOffset = .zero
    }

    private func computeDisplayedRect(for img: CGImage) -> CGRect {
        let vw = max(1, bounds.width)
        let vh = max(1, bounds.height)
        let iw = CGFloat(img.width)
        let ih = CGFloat(img.height)
        let backing = window?.backingScaleFactor ?? 2.0

        let scale: CGFloat
        if zoomScale <= 0.001 {
            let padW = max(1, vw - 24)
            let padH = max(1, vh - 24)
            scale = min(padW / iw, padH / ih, 1.0 / backing * backing)
            // Keep Auto-Fit filling cleanly up to container without upscaling small icons excessively unless user zooms
            let fitRatio = min(padW / iw, padH / ih)
            let displayW = iw * fitRatio
            let displayH = ih * fitRatio
            return CGRect(
                x: (vw - displayW) * 0.5 + panOffset.x,
                y: (vh - displayH) * 0.5 + panOffset.y,
                width: displayW,
                height: displayH
            )
        } else {
            scale = zoomScale / backing
            let displayW = iw * scale
            let displayH = ih * scale
            return CGRect(
                x: (vw - displayW) * 0.5 + panOffset.x,
                y: (vh - displayH) * 0.5 + panOffset.y,
                width: displayW,
                height: displayH
            )
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // ⌘ + Scroll zooms smoothly in/out
        if flags.contains(.command) {
            let delta = event.scrollingDeltaY
            guard abs(delta) > 0.1 else { return }
            let current = effectiveZoomScale()
            let factor: CGFloat = delta > 0 ? 1.12 : (1.0 / 1.12)
            let next = max(0.10, min(8.0, current * factor))
            zoomScale = next
            onZoomChanged?(next)
            needsDisplay = true
            return
        }

        // Standard mouse wheel / trackpad swipe -> Previous / Next image (debounced so 1 step = 1 photo)
        let now = ProcessInfo.processInfo.systemUptime
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12.0

        if event.phase == .began || event.phase == .ended {
            wheelAccumY = 0
        }
        wheelAccumY += dy

        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 28.0 : 4.0
        guard abs(wheelAccumY) >= threshold, (now - lastWheelStepTime) >= 0.18 else {
            return
        }

        let goNext = wheelAccumY < 0
        wheelAccumY = 0
        lastWheelStepTime = now

        if goNext {
            onNext?()
        } else {
            onPrevious?()
        }
    }

    override func magnify(with event: NSEvent) {
        let current = effectiveZoomScale()
        let next = max(0.10, min(8.0, current * (1.0 + event.magnification)))
        zoomScale = next
        onZoomChanged?(next)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            // Double-click toggles Auto-Fit ↔ 100% actual pixels
            if zoomScale <= 0.001 {
                zoomScale = 1.0
            } else {
                zoomScale = 0
                panOffset = .zero
            }
            onZoomChanged?(zoomScale)
            needsDisplay = true
            return
        }
        lastDragPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard zoomScale > 0.001, let last = lastDragPoint else { return }
        let curr = convert(event.locationInWindow, from: nil)
        panOffset.x += curr.x - last.x
        panOffset.y += curr.y - last.y
        lastDragPoint = curr
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: // Left arrow
            onPrevious?()
        case 124: // Right arrow
            onNext?()
        case 49: // Space
            onToggleSlideshow?()
        default:
            super.keyDown(with: event)
        }
    }

    private func effectiveZoomScale() -> CGFloat {
        if zoomScale > 0.001 { return zoomScale }
        guard let img = image else { return 1.0 }
        let backing = window?.backingScaleFactor ?? 2.0
        let padW = max(1, bounds.width - 24)
        let padH = max(1, bounds.height - 24)
        let fitRatio = min(padW / CGFloat(img.width), padH / CGFloat(img.height))
        return max(0.1, fitRatio * backing)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        if useCheckerboard {
            drawCheckerboard(in: ctx, rect: bounds)
        } else {
            ctx.setFillColor(canvasBackgroundColor.cgColor)
            ctx.fill(bounds)
        }

        guard let img = image else { return }
        let drawRect = computeDisplayedRect(for: img)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: drawRect)
    }

    private func drawCheckerboard(in ctx: CGContext, rect: CGRect) {
        let cell: CGFloat = 14
        let c1 = CGColor(gray: 0.16, alpha: 1.0)
        let c2 = CGColor(gray: 0.24, alpha: 1.0)
        ctx.setFillColor(c1)
        ctx.fill(rect)
        ctx.setFillColor(c2)
        var y: CGFloat = 0
        var row = 0
        while y < rect.height {
            var x: CGFloat = (row % 2 == 0) ? 0 : cell
            while x < rect.width {
                ctx.fill(CGRect(x: x, y: y, width: cell, height: cell))
                x += cell * 2
            }
            y += cell
            row += 1
        }
    }
}
