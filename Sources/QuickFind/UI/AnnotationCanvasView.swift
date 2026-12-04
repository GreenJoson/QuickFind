import AppKit
import CoreGraphics
import SwiftUI

/// Native AppKit interactive annotation canvas.
/// Uses `mouseDownCanMoveWindow = false` and direct `mouseDown/Dragged/Up` handling so drawing
/// brush strokes, circles, rectangles, arrows, mosaics, and text NEVER drags the parent window.
struct AnnotationCanvasView: NSViewRepresentable {
    let baseImage: CGImage
    let annotations: [AnnotationItem]
    let watermark: WatermarkConfig
    let selectedTool: AnnotationTool
    let selectedColor: RGBA
    let lineWidth: CGFloat
    var onCommitAnnotation: (AnnotationItem) -> Void
    var onPlaceText: (CGPoint) -> Void

    func makeNSView(context: Context) -> AnnotationCanvasNSView {
        let view = AnnotationCanvasNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: AnnotationCanvasNSView, context: Context) {
        nsView.baseImage = baseImage
        nsView.annotations = annotations
        nsView.watermark = watermark
        nsView.selectedTool = selectedTool
        nsView.selectedColor = selectedColor
        nsView.lineWidth = lineWidth
        nsView.onCommitAnnotation = onCommitAnnotation
        nsView.onPlaceText = onPlaceText
        nsView.window?.invalidateCursorRects(for: nsView)
        nsView.needsDisplay = true
    }
}

final class AnnotationCanvasNSView: NSView {
    var baseImage: CGImage?
    var annotations: [AnnotationItem] = []
    var watermark: WatermarkConfig = WatermarkConfig()
    var selectedTool: AnnotationTool = .brush
    var selectedColor: RGBA = .red
    var lineWidth: CGFloat = 4.5
    var onCommitAnnotation: ((AnnotationItem) -> Void)?
    var onPlaceText: ((CGPoint) -> Void)?

    private var dragStart: CGPoint?
    private var dragCurrent: CGPoint?
    private var brushPoints: [CGPoint] = []

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        let cursor: NSCursor = (selectedTool == .title) ? .iBeam : .crosshair
        addCursorRect(bounds, cursor: cursor)
    }

    private func normalizedPoint(from event: NSEvent) -> CGPoint {
        let loc = convert(event.locationInWindow, from: nil)
        let w = max(1, bounds.width)
        let h = max(1, bounds.height)
        return CGPoint(
            x: max(0, min(1, loc.x / w)),
            y: max(0, min(1, loc.y / h))
        )
    }

    override func mouseDown(with event: NSEvent) {
        let p = normalizedPoint(from: event)
        if selectedTool == .title {
            onPlaceText?(p)
            return
        }
        dragStart = p
        dragCurrent = p
        if selectedTool == .brush {
            brushPoints = [p]
        } else {
            brushPoints = []
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard selectedTool != .title, dragStart != nil else { return }
        let p = normalizedPoint(from: event)
        dragCurrent = p
        if selectedTool == .brush {
            if let last = brushPoints.last {
                if hypot(p.x - last.x, p.y - last.y) >= 0.0018 {
                    brushPoints.append(p)
                }
            } else {
                brushPoints.append(p)
            }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard selectedTool != .title else { return }
        let p = normalizedPoint(from: event)
        dragCurrent = p
        if selectedTool == .brush {
            brushPoints.append(p)
        }
        if let draft = makeDraftAnnotation() {
            onCommitAnnotation?(draft)
        }
        dragStart = nil
        dragCurrent = nil
        brushPoints = []
        needsDisplay = true
    }

    private func makeDraftAnnotation() -> AnnotationItem? {
        guard let start = dragStart, let current = dragCurrent else { return nil }
        switch selectedTool {
        case .brush:
            guard brushPoints.count >= 2 else { return nil }
            return .brush(id: UUID(), points: brushPoints, color: selectedColor, lineWidth: lineWidth)
        case .circle:
            guard hypot(current.x - start.x, current.y - start.y) > 0.004 else { return nil }
            return .circle(id: UUID(), start: start, end: current, color: selectedColor, lineWidth: lineWidth)
        case .rectangle:
            guard hypot(current.x - start.x, current.y - start.y) > 0.004 else { return nil }
            return .rectangle(id: UUID(), start: start, end: current, color: selectedColor, lineWidth: lineWidth)
        case .arrow:
            guard hypot(current.x - start.x, current.y - start.y) > 0.006 else { return nil }
            return .arrow(id: UUID(), start: start, end: current, color: selectedColor, lineWidth: lineWidth)
        case .mosaic:
            guard hypot(current.x - start.x, current.y - start.y) > 0.004 else { return nil }
            return .mosaic(id: UUID(), start: start, end: current, blockSize: 14)
        case .title:
            return nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cgCtx = NSGraphicsContext.current?.cgContext,
              let base = baseImage else { return }

        let size = bounds.size
        guard size.width >= 2, size.height >= 2 else { return }

        // Draw base image right-side up in our flipped (top-left origin) view
        cgCtx.saveGState()
        cgCtx.translateBy(x: 0, y: size.height)
        cgCtx.scaleBy(x: 1, y: -1)
        cgCtx.interpolationQuality = .high
        cgCtx.draw(base, in: CGRect(origin: .zero, size: size))
        cgCtx.restoreGState()

        let strokeScale = max(0.75, min(size.width, size.height) / 650.0)

        for item in annotations {
            drawAnnotation(item, in: cgCtx, size: size, strokeScale: strokeScale)
        }
        if let draft = makeDraftAnnotation() {
            drawAnnotation(draft, in: cgCtx, size: size, strokeScale: strokeScale)
        }
        if watermark.enabled {
            drawWatermark(watermark, in: cgCtx, size: size, strokeScale: strokeScale)
        }
    }

    private func drawAnnotation(_ item: AnnotationItem, in ctx: CGContext, size: CGSize, strokeScale: CGFloat) {
        func pt(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * size.width, y: p.y * size.height)
        }
        func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
            let p1 = pt(a), p2 = pt(b)
            return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
        }

        switch item {
        case .mosaic(_, let start, let end, _):
            let r = rect(start, end)
            guard r.width >= 2, r.height >= 2 else { return }
            let cell = max(6, 10 * strokeScale)
            ctx.saveGState()
            ctx.clip(to: r)
            var y = r.minY
            var row = 0
            while y < r.maxY {
                var x = r.minX
                var col = 0
                while x < r.maxX {
                    let gray: CGFloat = ((row + col) % 2 == 0) ? 0.32 : 0.68
                    ctx.setFillColor(CGColor(gray: gray, alpha: 0.82))
                    ctx.fill(CGRect(x: x, y: y, width: cell, height: cell))
                    x += cell
                    col += 1
                }
                y += cell
                row += 1
            }
            ctx.restoreGState()

        case .brush(_, let points, let color, let lw):
            guard points.count >= 2 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(1.8, lw * strokeScale))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.beginPath()
            ctx.move(to: pt(points[0]))
            for i in 1..<points.count {
                let prev = pt(points[i - 1])
                let curr = pt(points[i])
                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                ctx.addQuadCurve(to: mid, control: prev)
            }
            if let last = points.last {
                ctx.addLine(to: pt(last))
            }
            ctx.strokePath()
            ctx.restoreGState()

        case .circle(_, let start, let end, let color, let lw):
            let r = rect(start, end)
            guard r.width >= 2, r.height >= 2 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(1.8, lw * strokeScale))
            ctx.strokeEllipse(in: r)
            ctx.restoreGState()

        case .rectangle(_, let start, let end, let color, let lw):
            let r = rect(start, end)
            guard r.width >= 2, r.height >= 2 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(1.8, lw * strokeScale))
            let corner = min(5 * strokeScale, min(r.width, r.height) * 0.14)
            let path = CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()

        case .arrow(_, let start, let end, let color, let lw):
            let p1 = pt(start)
            let p2 = pt(end)
            let dx = p2.x - p1.x
            let dy = p2.y - p1.y
            let length = hypot(dx, dy)
            guard length >= 4 else { return }

            let scaledW = max(2.0, lw * strokeScale)
            let headLen = min(length * 0.45, max(14 * strokeScale, scaledW * 4.0))
            let headHalfW = headLen * 0.52
            let angle = atan2(dy, dx)
            let shaftEnd = CGPoint(
                x: p2.x - cos(angle) * (headLen * 0.72),
                y: p2.y - sin(angle) * (headLen * 0.72)
            )

            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)
            ctx.setLineWidth(scaledW)
            ctx.setLineCap(.round)
            ctx.move(to: p1)
            ctx.addLine(to: shaftEnd)
            ctx.strokePath()

            ctx.beginPath()
            ctx.move(to: p2)
            ctx.addLine(to: CGPoint(
                x: p2.x - headLen * cos(angle) + headHalfW * sin(angle),
                y: p2.y - headLen * sin(angle) - headHalfW * cos(angle)
            ))
            ctx.addLine(to: CGPoint(
                x: p2.x - headLen * cos(angle) - headHalfW * sin(angle),
                y: p2.y - headLen * sin(angle) + headHalfW * cos(angle)
            ))
            ctx.closePath()
            ctx.fillPath()
            ctx.restoreGState()

        case .text(_, let origin, let text, let color, let fontSize, let isBannerTitle, let hasBackground):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let scaledFont = max(11, fontSize * strokeScale)
            let font = NSFont.systemFont(ofSize: scaledFont, weight: isBannerTitle ? .bold : .semibold)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = isBannerTitle ? .center : .left

            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color.nsColor,
                .paragraphStyle: paragraph
            ]
            let attrStr = NSAttributedString(string: trimmed, attributes: attrs)
            let maxW = isBannerTitle ? size.width * 0.88 : size.width * 0.72
            let textBounds = attrStr.boundingRect(
                with: NSSize(width: maxW, height: size.height * 0.45),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            let padX = isBannerTitle ? scaledFont * 0.75 : scaledFont * 0.4
            let padY = isBannerTitle ? scaledFont * 0.35 : scaledFont * 0.22
            let boxW = isBannerTitle ? max(textBounds.width + padX * 2, size.width * 0.42) : (textBounds.width + padX * 2)
            let boxH = textBounds.height + padY * 2

            let center = pt(origin)
            let boxX = isBannerTitle
                ? (size.width - boxW) * 0.5
                : max(6, min(size.width - boxW - 6, center.x))
            let boxY = max(6, min(size.height - boxH - 6, center.y - boxH * 0.5))
            let boxRect = CGRect(x: boxX, y: boxY, width: boxW, height: boxH)

            if hasBackground {
                let isDarkText = (color.r * 0.299 + color.g * 0.587 + color.b * 0.114) < 0.45
                let bg = isDarkText ? NSColor.white.withAlphaComponent(0.88) : NSColor(calibratedWhite: 0.08, alpha: 0.78)
                bg.setFill()
                NSBezierPath(roundedRect: boxRect, xRadius: 8, yRadius: 8).fill()
            }

            let drawRect = CGRect(
                x: boxRect.minX + padX,
                y: boxRect.minY + padY,
                width: boxRect.width - padX * 2,
                height: boxRect.height - padY * 2
            )
            attrStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }

    private func drawWatermark(_ wm: WatermarkConfig, in ctx: CGContext, size: CGSize, strokeScale: CGFloat) {
        let trimmed = wm.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let scaledFont = max(11, wm.fontSize * strokeScale)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: scaledFont, weight: .semibold),
            .foregroundColor: wm.color.nsColor.withAlphaComponent(max(0.08, min(1.0, wm.opacity)))
        ]
        let attrStr = NSAttributedString(string: trimmed, attributes: attrs)
        let sz = attrStr.size()
        let margin = max(12, scaledFont * 0.8)

        switch wm.layout {
        case .bottomRight:
            attrStr.draw(at: NSPoint(x: max(margin, size.width - sz.width - margin), y: max(margin, size.height - sz.height - margin)))
        case .bottomLeft:
            attrStr.draw(at: NSPoint(x: margin, y: max(margin, size.height - sz.height - margin)))
        case .topRight:
            attrStr.draw(at: NSPoint(x: max(margin, size.width - sz.width - margin), y: margin))
        case .center:
            attrStr.draw(at: NSPoint(x: (size.width - sz.width) * 0.5, y: (size.height - sz.height) * 0.5))
        case .tiled:
            ctx.saveGState()
            ctx.translateBy(x: size.width * 0.5, y: size.height * 0.5)
            ctx.rotate(by: -CGFloat.pi / 7.5)
            let stepX = max(sz.width + scaledFont * 3.0, 140 * strokeScale)
            let stepY = max(sz.height + scaledFont * 2.8, 100 * strokeScale)
            let diag = hypot(size.width, size.height)
            var y = -diag * 0.6
            while y < diag * 0.6 {
                var x = -diag * 0.6
                while x < diag * 0.6 {
                    attrStr.draw(at: NSPoint(x: x - sz.width * 0.5, y: y - sz.height * 0.5))
                    x += stepX
                }
                y += stepY
            }
            ctx.restoreGState()
        }
    }
}
