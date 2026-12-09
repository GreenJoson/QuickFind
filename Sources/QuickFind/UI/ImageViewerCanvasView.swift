import AppKit
import CoreGraphics
import SwiftUI

struct ImageViewerContextActions {
    var hasFileOnDisk: Bool
    var isSlideshowPlaying: Bool
    var canNavigate: Bool
    var isZoomed: Bool
    var onCopyImage: () -> Void
    var onPasteImage: () -> Void
    var onCopyPath: () -> Void
    var onRename: () -> Void
    var onToggleCrop: () -> Void
    var onOpenResizeCompress: () -> Void
    var onQuickConvert: (ImageExportFormat) -> Void
    var onOpenColorGrading: () -> Void
    var onSendToAnnotation: () -> Void
    var onStartRegionCapture: () -> Void
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onToggleSlideshow: () -> Void
    var onRotateLeft: () -> Void
    var onRotateRight: () -> Void
    var onFlipHorizontal: () -> Void
    var onToggleZoomFit: () -> Void
    var onSaveAs: () -> Void
    var onRevealInFinder: () -> Void
    var onDeleteToTrash: () -> Void
    var onOpenBatchRename: () -> Void
    var onOpenBatchResizeCompress: () -> Void
}

/// Native AppKit high-performance image viewer canvas:
/// - Custom background color (default pure black) or transparency checkerboard
/// - Mouse-wheel / trackpad scroll -> Previous / Next sibling image (debounced)
/// - ⌘ + Scroll wheel or trackpad pinch -> Smooth zoom (10% ... 800%)
/// - Interactive Crop mode with live pixel dimensions & rule-of-thirds overlay
/// - Full keyboard shortcuts: ⌘C copy, ⌘V paste, Delete/Backspace trash, ←/→ navigate, Space slideshow
/// - Native macOS right-click context menu with all common actions!
struct ImageViewerCanvasView: NSViewRepresentable {
    let image: CGImage?
    let backgroundColor: NSColor
    let useCheckerboard: Bool
    let isCropMode: Bool
    @Binding var zoomScale: CGFloat
    @Binding var cropSelectionNormalized: CGRect?
    var actions: ImageViewerContextActions
    var onCommitCrop: () -> Void
    var onCancelCrop: () -> Void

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
        nsView.isCropMode = isCropMode
        nsView.cropSelectionNormalized = cropSelectionNormalized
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
        nsView.onCropSelectionChanged = { rect in
            DispatchQueue.main.async {
                cropSelectionNormalized = rect
            }
        }
        nsView.actions = actions
        nsView.onCommitCrop = onCommitCrop
        nsView.onCancelCrop = onCancelCrop
        nsView.window?.invalidateCursorRects(for: nsView)
        nsView.needsDisplay = true
    }
}

final class ImageViewerCanvasNSView: NSView {
    var image: CGImage?
    var canvasBackgroundColor: NSColor = .black
    var useCheckerboard: Bool = false
    var isCropMode: Bool = false
    var cropSelectionNormalized: CGRect?
    /// `0` means Auto-Fit to viewport; positive values mean explicit zoom multiplier (1.0 = 100% actual pixels).
    var zoomScale: CGFloat = 0

    var onZoomChanged: ((CGFloat) -> Void)?
    var onCropSelectionChanged: ((CGRect?) -> Void)?
    var actions: ImageViewerContextActions?
    var onCommitCrop: (() -> Void)?
    var onCancelCrop: (() -> Void)?

    private var panOffset: CGPoint = .zero
    private var lastDragPoint: NSPoint?
    private var cropDragStartImgNorm: CGPoint?
    private var lastWheelStepTime: TimeInterval = 0
    private var wheelAccumY: CGFloat = 0

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        if isCropMode {
            addCursorRect(bounds, cursor: .crosshair)
        } else if zoomScale > 0.001 {
            addCursorRect(bounds, cursor: .openHand)
        } else {
            addCursorRect(bounds, cursor: .arrow)
        }
    }

    func resetPan() {
        panOffset = .zero
    }

    private func computeDisplayedRect(for img: CGImage) -> CGRect {
        let vw = max(1, bounds.width)
        let vh = max(1, bounds.height)
        let iw = CGFloat(img.width)
        let ih = CGFloat(img.height)
        let backing = window?.backingScaleFactor ?? 2.0

        if zoomScale <= 0.001 || isCropMode {
            let padW = max(1, vw - 24)
            let padH = max(1, vh - 24)
            let fitRatio = min(padW / iw, padH / ih)
            let displayW = iw * fitRatio
            let displayH = ih * fitRatio
            return CGRect(
                x: (vw - displayW) * 0.5 + (isCropMode ? 0 : panOffset.x),
                y: (vh - displayH) * 0.5 + (isCropMode ? 0 : panOffset.y),
                width: displayW,
                height: displayH
            )
        } else {
            let scale = zoomScale / backing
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

    /// Converts an AppKit view point (bottom-left origin) to normalized top-left image coordinates (0...1).
    private func normalizedTopLeftPoint(from viewPoint: NSPoint, in imageRect: CGRect) -> CGPoint {
        let nx = (viewPoint.x - imageRect.minX) / max(1, imageRect.width)
        let nyBottom = (viewPoint.y - imageRect.minY) / max(1, imageRect.height)
        return CGPoint(
            x: max(0, min(1, nx)),
            y: max(0, min(1, 1.0 - nyBottom))
        )
    }

    private func viewRect(fromNormalizedTopLeft norm: CGRect, in imageRect: CGRect) -> CGRect {
        let x = imageRect.minX + norm.minX * imageRect.width
        let w = norm.width * imageRect.width
        let h = norm.height * imageRect.height
        let y = imageRect.maxY - (norm.minY + norm.height) * imageRect.height
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // MARK: - Scroll, Zoom, Pan & Crop Mouse Events

    override func scrollWheel(with event: NSEvent) {
        if isCropMode { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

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
            actions?.onNext()
        } else {
            actions?.onPrevious()
        }
    }

    override func magnify(with event: NSEvent) {
        if isCropMode { return }
        let current = effectiveZoomScale()
        let next = max(0.10, min(8.0, current * (1.0 + event.magnification)))
        zoomScale = next
        onZoomChanged?(next)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let loc = convert(event.locationInWindow, from: nil)

        if isCropMode, let img = image {
            let imgRect = computeDisplayedRect(for: img)
            let p = normalizedTopLeftPoint(from: loc, in: imgRect)
            cropDragStartImgNorm = p
            cropSelectionNormalized = CGRect(origin: p, size: .zero)
            onCropSelectionChanged?(cropSelectionNormalized)
            needsDisplay = true
            return
        }

        if event.clickCount == 2 {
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
        lastDragPoint = loc
    }

    override func mouseDragged(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)

        if isCropMode, let img = image, let start = cropDragStartImgNorm {
            let imgRect = computeDisplayedRect(for: img)
            let cur = normalizedTopLeftPoint(from: loc, in: imgRect)
            let r = CGRect(
                x: min(start.x, cur.x),
                y: min(start.y, cur.y),
                width: abs(cur.x - start.x),
                height: abs(cur.y - start.y)
            )
            cropSelectionNormalized = r
            onCropSelectionChanged?(r)
            needsDisplay = true
            return
        }

        guard zoomScale > 0.001, let last = lastDragPoint else { return }
        panOffset.x += loc.x - last.x
        panOffset.y += loc.y - last.y
        lastDragPoint = loc
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
        cropDragStartImgNorm = nil
    }

    // MARK: - Keyboard Shortcuts (Copy / Paste / Delete / Navigate / Crop Confirm)

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Never steal shortcuts when a text field (e.g. max-width or rename box) is actively being edited
        if window?.firstResponder is NSTextView {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()

        if flags == .command || flags == [.command, .shift] {
            switch chars {
            case "c" where flags == .command:
                actions?.onCopyImage()
                return true
            case "v" where flags == .command:
                actions?.onPasteImage()
                return true
            case "=", "+":
                guard !isCropMode else { return true }
                let next = min(8.0, effectiveZoomScale() * 1.25)
                zoomScale = next
                onZoomChanged?(next)
                needsDisplay = true
                return true
            case "-", "_":
                guard !isCropMode else { return true }
                let next = max(0.10, effectiveZoomScale() / 1.25)
                zoomScale = next
                onZoomChanged?(next)
                needsDisplay = true
                return true
            case "0" where flags == .command:
                guard !isCropMode else { return true }
                zoomScale = 0
                resetPan()
                onZoomChanged?(0)
                needsDisplay = true
                return true
            default:
                if flags == .command && (event.keyCode == 51 || event.keyCode == 117) { // ⌘+Backspace / ⌘+Delete
                    guard !isCropMode, !event.isARepeat else { return true }
                    actions?.onDeleteToTrash()
                    return true
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if isCropMode {
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                onCommitCrop?()
                return
            }
            if event.keyCode == 53 { // Escape
                onCancelCrop?()
                return
            }
            // Ignore navigation/delete keys while actively framing a crop
            return
        }

        switch event.keyCode {
        case 123: // Left arrow
            actions?.onPrevious()
        case 124: // Right arrow
            actions?.onNext()
        case 49: // Space
            actions?.onToggleSlideshow()
        case 51, 117: // Backspace / Forward Delete
            guard !event.isARepeat else { return }
            actions?.onDeleteToTrash()
        default:
            super.keyDown(with: event)
        }
    }

    // MARK: - Native Right-Click Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let acts = actions else { return nil }
        let menu = NSMenu()

        func addItem(_ title: String, key: String = "", enabled: Bool = true, action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
        }

        let hasImage = (image != nil)

        addItem("复制图片", key: "c", enabled: hasImage, action: #selector(ctxCopyImage))
        addItem("粘贴图片", key: "v", enabled: true, action: #selector(ctxPasteImage))
        if acts.hasFileOnDisk {
            addItem("复制文件路径", enabled: true, action: #selector(ctxCopyPath))
        }

        menu.addItem(.separator())

        addItem("重命名…", enabled: acts.hasFileOnDisk, action: #selector(ctxRename))
        addItem(isCropMode ? "退出裁剪模式" : "裁剪图片", enabled: hasImage, action: #selector(ctxToggleCrop))
        addItem("改变大小 / 压缩体积…", enabled: hasImage, action: #selector(ctxOpenResizeCompress))
        addItem("批量重命名（变量模板）…", enabled: true, action: #selector(ctxOpenBatchRename))
        addItem("批量改尺寸 / 智能最优压缩…", enabled: true, action: #selector(ctxOpenBatchResizeCompress))

        // Format conversion submenu
        let convertParent = NSMenuItem(title: "快速转换格式", action: nil, keyEquivalent: "")
        convertParent.isEnabled = hasImage
        let convertSub = NSMenu()
        for (title, sel) in [
            ("转换为 PNG", #selector(ctxConvertPNG)),
            ("转换为 JPG", #selector(ctxConvertJPG)),
            ("转换为 WebP（推荐高压缩）", #selector(ctxConvertWebP)),
            ("转换为 HEIC", #selector(ctxConvertHEIC))
        ] {
            let subItem = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            subItem.target = self
            convertSub.addItem(subItem)
        }
        convertParent.submenu = convertSub
        menu.addItem(convertParent)

        addItem("简易调色…", enabled: hasImage, action: #selector(ctxOpenColorGrading))
        addItem("送去标注 / 画笔 / 马赛克 / 水印", enabled: hasImage, action: #selector(ctxSendToAnnotation))
        addItem("局部区域截图", enabled: true, action: #selector(ctxStartRegionCapture))

        menu.addItem(.separator())

        addItem("上一张 (←)", enabled: acts.canNavigate, action: #selector(ctxPrevious))
        addItem("下一张 (→)", enabled: acts.canNavigate, action: #selector(ctxNext))
        addItem(acts.isSlideshowPlaying ? "暂停自动轮播" : "开始自动轮播 (Space)", enabled: acts.canNavigate, action: #selector(ctxToggleSlideshow))

        menu.addItem(.separator())

        addItem("左转 90°", enabled: hasImage, action: #selector(ctxRotateLeft))
        addItem("右转 90°", enabled: hasImage, action: #selector(ctxRotateRight))
        addItem("水平翻转", enabled: hasImage, action: #selector(ctxFlipHorizontal))
        addItem(acts.isZoomed ? "适应窗口大小" : "100% 原始尺寸", enabled: hasImage, action: #selector(ctxToggleZoomFit))

        menu.addItem(.separator())

        addItem("另存为…", enabled: hasImage, action: #selector(ctxSaveAs))
        if acts.hasFileOnDisk {
            addItem("在 Finder 中显示", enabled: true, action: #selector(ctxRevealInFinder))
        }

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(title: acts.hasFileOnDisk ? "移到废纸篓 (Delete)" : "关闭剪贴板图片 (Delete)", action: #selector(ctxDeleteToTrash), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.isEnabled = hasImage && !isCropMode
        menu.addItem(deleteItem)

        return menu
    }

    @objc private func ctxCopyImage() { actions?.onCopyImage() }
    @objc private func ctxPasteImage() { actions?.onPasteImage() }
    @objc private func ctxCopyPath() { actions?.onCopyPath() }
    @objc private func ctxRename() { actions?.onRename() }
    @objc private func ctxToggleCrop() { actions?.onToggleCrop() }
    @objc private func ctxOpenResizeCompress() { actions?.onOpenResizeCompress() }
    @objc private func ctxConvertPNG() { actions?.onQuickConvert(.png) }
    @objc private func ctxConvertJPG() { actions?.onQuickConvert(.jpg) }
    @objc private func ctxConvertWebP() { actions?.onQuickConvert(.webp) }
    @objc private func ctxConvertHEIC() { actions?.onQuickConvert(.heic) }
    @objc private func ctxOpenColorGrading() { actions?.onOpenColorGrading() }
    @objc private func ctxSendToAnnotation() { actions?.onSendToAnnotation() }
    @objc private func ctxStartRegionCapture() { actions?.onStartRegionCapture() }
    @objc private func ctxPrevious() { actions?.onPrevious() }
    @objc private func ctxNext() { actions?.onNext() }
    @objc private func ctxToggleSlideshow() { actions?.onToggleSlideshow() }
    @objc private func ctxRotateLeft() { actions?.onRotateLeft() }
    @objc private func ctxRotateRight() { actions?.onRotateRight() }
    @objc private func ctxFlipHorizontal() { actions?.onFlipHorizontal() }
    @objc private func ctxToggleZoomFit() { actions?.onToggleZoomFit() }
    @objc private func ctxSaveAs() { actions?.onSaveAs() }
    @objc private func ctxRevealInFinder() { actions?.onRevealInFinder() }
    @objc private func ctxDeleteToTrash() { actions?.onDeleteToTrash() }
    @objc private func ctxOpenBatchRename() { actions?.onOpenBatchRename() }
    @objc private func ctxOpenBatchResizeCompress() { actions?.onOpenBatchResizeCompress() }

    private func effectiveZoomScale() -> CGFloat {
        if zoomScale > 0.001 { return zoomScale }
        guard let img = image else { return 1.0 }
        let backing = window?.backingScaleFactor ?? 2.0
        let padW = max(1, bounds.width - 24)
        let padH = max(1, bounds.height - 24)
        let fitRatio = min(padW / CGFloat(img.width), padH / CGFloat(img.height))
        return max(0.1, fitRatio * backing)
    }

    // MARK: - Drawing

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

        // Draw interactive crop overlay when in crop mode
        if isCropMode {
            drawCropOverlay(in: ctx, image: img, imageRect: drawRect)
        }
    }

    private func drawCropOverlay(in ctx: CGContext, image: CGImage, imageRect: CGRect) {
        if let norm = cropSelectionNormalized, norm.width > 0.005, norm.height > 0.005 {
            let cropRect = viewRect(fromNormalizedTopLeft: norm, in: imageRect)

            // Dim outside crop rectangle
            ctx.saveGState()
            let outer = CGMutablePath()
            outer.addRect(imageRect)
            outer.addRect(cropRect)
            ctx.addPath(outer)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()

            // Crisp crop border & rule-of-thirds guides
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.systemYellow.cgColor)
            ctx.setLineWidth(2.0)
            ctx.stroke(cropRect)

            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(0.8)
            for i in 1...2 {
                let gx = cropRect.minX + cropRect.width * CGFloat(i) / 3.0
                ctx.move(to: CGPoint(x: gx, y: cropRect.minY))
                ctx.addLine(to: CGPoint(x: gx, y: cropRect.maxY))
                let gy = cropRect.minY + cropRect.height * CGFloat(i) / 3.0
                ctx.move(to: CGPoint(x: cropRect.minX, y: gy))
                ctx.addLine(to: CGPoint(x: cropRect.maxX, y: gy))
            }
            ctx.strokePath()
            ctx.restoreGState()

            // Pixel dimension readout badge
            let pxW = Int(round(norm.width * CGFloat(image.width)))
            let pxH = Int(round(norm.height * CGFloat(image.height)))
            let badgeText = "\(pxW) × \(pxH) px"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor.black
            ]
            let attrStr = NSAttributedString(string: badgeText, attributes: attrs)
            let sz = attrStr.size()
            let pillRect = NSRect(
                x: min(max(imageRect.minX + 4, cropRect.minX), imageRect.maxX - sz.width - 16),
                y: min(imageRect.maxY - sz.height - 10, cropRect.maxY + 6),
                width: sz.width + 14,
                height: sz.height + 6
            )
            NSColor.systemYellow.setFill()
            NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5).fill()
            attrStr.draw(at: NSPoint(x: pillRect.minX + 7, y: pillRect.minY + 3))
        } else {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.stroke(imageRect.insetBy(dx: 1, dy: 1))
            ctx.restoreGState()
        }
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
