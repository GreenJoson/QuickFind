import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageExportError: LocalizedError {
    case renderFailed
    case destinationCreationFailed(String)
    case encodingFailed(String)
    case webpToolUnavailable

    public var errorDescription: String? {
        switch self {
        case .renderFailed:
            return "渲染标注图像失败"
        case .destinationCreationFailed(let fmt):
            return "无法创建 \(fmt) 图像编码器"
        case .encodingFailed(let msg):
            return "图像编码失败：\(msg)"
        case .webpToolUnavailable:
            return "当前环境未检测到 cwebp 或 ffmpeg，无法导出 WebP（可使用 brew install webp 安装）"
        }
    }
}

public enum ImageExportService {

    /// Renders the base CGImage with all vector annotations, mosaic blocks, and optional watermark into a crisp CGImage.
    public static func renderAnnotatedImage(
        base: CGImage,
        annotations: [AnnotationItem],
        watermark: WatermarkConfig,
        scale: CGFloat = 1.0
    ) -> CGImage? {
        let clampedScale = max(0.20, min(1.0, scale))
        let outW = max(1, Int(round(CGFloat(base.width) * clampedScale)))
        let outH = max(1, Int(round(CGFloat(base.height) * clampedScale)))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        let fullRect = CGRect(x: 0, y: 0, width: outW, height: outH)
        ctx.draw(base, in: fullRect)

        let w = CGFloat(outW)
        let h = CGFloat(outH)
        // Reference scale factor so stroke widths and fonts look consistent regardless of Retina 1x/2x or image size
        let strokeUnit = max(1.0, min(w, h) / 650.0)

        // Helper: convert normalized top-left point (0...1) -> CoreGraphics bottom-left coordinate
        func toCG(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * w, y: (1.0 - p.y) * h)
        }

        func toCGRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
            let p1 = toCG(a)
            let p2 = toCG(b)
            return CGRect(
                x: min(p1.x, p2.x),
                y: min(p1.y, p2.y),
                width: abs(p2.x - p1.x),
                height: abs(p2.y - p1.y)
            )
        }

        // Precompute pixelated image once if any mosaic annotations exist
        let hasMosaic = annotations.contains {
            if case .mosaic = $0 { return true }
            return false
        }
        var pixelatedBase: CGImage?
        if hasMosaic {
            pixelatedBase = makePixelatedImage(from: base, targetSize: CGSize(width: w, height: h), blockSize: max(10, 14 * strokeUnit))
        }

        // Draw all annotations in order
        for item in annotations {
            switch item {
            case .mosaic(_, let start, let end, _):
                guard let pix = pixelatedBase else { continue }
                let rect = toCGRect(start, end)
                guard rect.width >= 2, rect.height >= 2 else { continue }
                ctx.saveGState()
                ctx.clip(to: rect)
                ctx.draw(pix, in: fullRect)
                ctx.restoreGState()

            case .brush(_, let points, let color, let lineWidth):
                guard points.count >= 2 else { continue }
                ctx.saveGState()
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(max(1.5, lineWidth * strokeUnit))
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.beginPath()
                let first = toCG(points[0])
                ctx.move(to: first)
                for i in 1..<points.count {
                    let prev = toCG(points[i - 1])
                    let curr = toCG(points[i])
                    let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                    ctx.addQuadCurve(to: mid, control: prev)
                }
                if let last = points.last {
                    ctx.addLine(to: toCG(last))
                }
                ctx.strokePath()
                ctx.restoreGState()

            case .circle(_, let start, let end, let color, let lineWidth):
                let rect = toCGRect(start, end)
                guard rect.width >= 2, rect.height >= 2 else { continue }
                ctx.saveGState()
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(max(1.5, lineWidth * strokeUnit))
                ctx.strokeEllipse(in: rect)
                ctx.restoreGState()

            case .rectangle(_, let start, let end, let color, let lineWidth):
                let rect = toCGRect(start, end)
                guard rect.width >= 2, rect.height >= 2 else { continue }
                ctx.saveGState()
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(max(1.5, lineWidth * strokeUnit))
                ctx.setLineJoin(.round)
                let corner = min(6 * strokeUnit, min(rect.width, rect.height) * 0.15)
                let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
                ctx.addPath(path)
                ctx.strokePath()
                ctx.restoreGState()

            case .arrow(_, let start, let end, let color, let lineWidth):
                let p1 = toCG(start)
                let p2 = toCG(end)
                let dx = p2.x - p1.x
                let dy = p2.y - p1.y
                let length = hypot(dx, dy)
                guard length >= 4 else { continue }

                let scaledWidth = max(2.0, lineWidth * strokeUnit)
                let headLen = min(length * 0.45, max(16 * strokeUnit, scaledWidth * 4.2))
                let headHalfW = headLen * 0.52
                let angle = atan2(dy, dx)

                let shaftEnd = CGPoint(
                    x: p2.x - cos(angle) * (headLen * 0.72),
                    y: p2.y - sin(angle) * (headLen * 0.72)
                )

                ctx.saveGState()
                ctx.setStrokeColor(color.cgColor)
                ctx.setFillColor(color.cgColor)
                ctx.setLineWidth(scaledWidth)
                ctx.setLineCap(.round)
                ctx.move(to: p1)
                ctx.addLine(to: shaftEnd)
                ctx.strokePath()

                let leftWing = CGPoint(
                    x: p2.x - headLen * cos(angle) + headHalfW * sin(angle),
                    y: p2.y - headLen * sin(angle) - headHalfW * cos(angle)
                )
                let rightWing = CGPoint(
                    x: p2.x - headLen * cos(angle) - headHalfW * sin(angle),
                    y: p2.y - headLen * sin(angle) + headHalfW * cos(angle)
                )
                ctx.beginPath()
                ctx.move(to: p2)
                ctx.addLine(to: leftWing)
                ctx.addLine(to: rightWing)
                ctx.closePath()
                ctx.fillPath()
                ctx.restoreGState()

            case .text(_, let origin, let text, let color, let fontSize, let isBannerTitle, let hasBackground):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                drawTextAnnotation(
                    in: ctx,
                    imageSize: CGSize(width: w, height: h),
                    normalizedOrigin: origin,
                    text: trimmed,
                    color: color,
                    fontSize: max(12, fontSize * strokeUnit),
                    isBannerTitle: isBannerTitle,
                    hasBackground: hasBackground
                )
            }
        }

        // Draw watermark if enabled
        if watermark.enabled {
            let trimmed = watermark.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                drawWatermark(
                    in: ctx,
                    imageSize: CGSize(width: w, height: h),
                    watermark: watermark,
                    strokeUnit: strokeUnit
                )
            }
        }

        return ctx.makeImage()
    }

    // MARK: - Encoding (PNG / JPG / HEIC / WebP)

    public static func encode(cgImage: CGImage, options: ImageExportOptions) throws -> Data {
        switch options.format {
        case .png:
            return try encodeWithImageIO(cgImage: cgImage, utType: UTType.png.identifier, quality: nil)
        case .jpg:
            return try encodeWithImageIO(cgImage: cgImage, utType: UTType.jpeg.identifier, quality: options.effectiveQuality)
        case .heic:
            return try encodeWithImageIO(cgImage: cgImage, utType: UTType.heic.identifier, quality: options.effectiveQuality)
        case .webp:
            return try encodeWebP(cgImage: cgImage, options: options)
        }
    }

    private static func encodeWithImageIO(cgImage: CGImage, utType: String, quality: Double?) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, utType as CFString, 1, nil) else {
            throw ImageExportError.destinationCreationFailed(utType)
        }
        var props: [CFString: Any] = [:]
        if let q = quality {
            props[kCGImageDestinationLossyCompressionQuality] = q
        }
        CGImageDestinationAddImage(dest, cgImage, props.isEmpty ? nil : (props as CFDictionary))
        guard CGImageDestinationFinalize(dest) else {
            throw ImageExportError.encodingFailed(utType)
        }
        return data as Data
    }

    private static func encodeWebP(cgImage: CGImage, options: ImageExportOptions) throws -> Data {
        let pngData = try encodeWithImageIO(cgImage: cgImage, utType: UTType.png.identifier, quality: nil)
        let tmpDir = FileManager.default.temporaryDirectory
        let token = UUID().uuidString
        let inputURL = tmpDir.appendingPathComponent("qf-in-\(token).png")
        let outputURL = tmpDir.appendingPathComponent("qf-out-\(token).webp")
        defer {
            try? FileManager.default.removeItem(at: inputURL)
            try? FileManager.default.removeItem(at: outputURL)
        }
        try pngData.write(to: inputURL)

        let qInt = max(15, min(100, Int(round(options.effectiveQuality * 100))))

        if let cwebpPath = findExecutable(named: "cwebp") {
            var args: [String] = ["-quiet", "-m", "4"]
            if options.mode == .original {
                args.append("-lossless")
            } else {
                args.append(contentsOf: ["-q", "\(qInt)"])
            }
            args.append(contentsOf: [inputURL.path, "-o", outputURL.path])
            try runTool(executable: cwebpPath, arguments: args)
            return try Data(contentsOf: outputURL)
        }

        if let ffmpegPath = findExecutable(named: "ffmpeg") {
            var args = ["-y", "-loglevel", "error", "-i", inputURL.path, "-c:v", "libwebp"]
            if options.mode == .original {
                args.append(contentsOf: ["-lossless", "1"])
            } else {
                args.append(contentsOf: ["-quality", "\(qInt)"])
            }
            args.append(outputURL.path)
            try runTool(executable: ffmpegPath, arguments: args)
            return try Data(contentsOf: outputURL)
        }

        throw ImageExportError.webpToolUnavailable
    }

    public static func isWebPEncodingAvailable() -> Bool {
        findExecutable(named: "cwebp") != nil || findExecutable(named: "ffmpeg") != nil
    }

    // MARK: - Clipboard & Save Helpers

    @MainActor
    public static func copyToClipboard(cgImage: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        if let pngData = try? encodeWithImageIO(cgImage: cgImage, utType: UTType.png.identifier, quality: nil) {
            pb.setData(pngData, forType: .png)
        }
        if let tiffData = nsImage.tiffRepresentation {
            pb.setData(tiffData, forType: .tiff)
        }
    }

    @MainActor
    public static func readImageFromClipboard() -> CGImage? {
        let pb = NSPasteboard.general
        // 1. Direct NSImage from pasteboard (PNG, TIFF, WebP, etc.)
        if let image = NSImage(pasteboard: pb) {
            var rect = CGRect(origin: .zero, size: image.size)
            if let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                return cg
            }
        }
        // 2. Copied image file URL from Finder
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                if let img = NSImage(contentsOf: url) {
                    var rect = CGRect(origin: .zero, size: img.size)
                    if let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                        return cg
                    }
                }
            }
        }
        return nil
    }

    public static func makeTimestampFilename(prefix: String, ext: String) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "\(prefix)_\(df.string(from: Date())).\(ext)"
    }

    public static func save(data: Data, toDirectory dirURL: URL, prefix: String = "QuickFind", ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        var target = dirURL.appendingPathComponent(makeTimestampFilename(prefix: prefix, ext: ext))
        var suffix = 1
        while FileManager.default.fileExists(atPath: target.path) {
            let base = target.deletingPathExtension().lastPathComponent
            target = dirURL.appendingPathComponent("\(base)_\(suffix).\(ext)")
            suffix += 1
        }
        try data.write(to: target, options: .atomic)
        return target
    }

    public static func formatByteCount(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(0, bytes)), countStyle: .file)
    }

    // MARK: - Private Drawing Helpers

    private static func makePixelatedImage(from base: CGImage, targetSize: CGSize, blockSize: CGFloat) -> CGImage? {
        let ciImage = CIImage(cgImage: base)
        guard let filter = CIFilter(name: "CIPixelate") else { return nil }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(max(8.0, blockSize), forKey: kCIInputScaleKey)
        guard let output = filter.outputImage?.cropped(to: ciImage.extent) else { return nil }
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        return ciContext.createCGImage(output, from: ciImage.extent)
    }

    private static func drawTextAnnotation(
        in ctx: CGContext,
        imageSize: CGSize,
        normalizedOrigin: CGPoint,
        text: String,
        color: RGBA,
        fontSize: CGFloat,
        isBannerTitle: Bool,
        hasBackground: Bool
    ) {
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        defer { NSGraphicsContext.restoreGraphicsState() }

        let font = NSFont.systemFont(ofSize: fontSize, weight: isBannerTitle ? .bold : .semibold)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = hasBackground ? 0 : 4
        shadow.shadowOffset = NSSize(width: 0, height: -1)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = isBannerTitle ? .center : .left

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color.nsColor,
            .paragraphStyle: paragraph,
            .shadow: shadow
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let maxTextWidth = isBannerTitle ? imageSize.width * 0.88 : imageSize.width * 0.72
        let textBounds = attrStr.boundingRect(
            with: NSSize(width: maxTextWidth, height: imageSize.height * 0.5),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )

        let padX: CGFloat = isBannerTitle ? fontSize * 0.85 : fontSize * 0.45
        let padY: CGFloat = isBannerTitle ? fontSize * 0.42 : fontSize * 0.25

        let boxW = isBannerTitle ? max(textBounds.width + padX * 2, imageSize.width * 0.45) : (textBounds.width + padX * 2)
        let boxH = textBounds.height + padY * 2

        let boxX: CGFloat
        let boxY: CGFloat
        if isBannerTitle {
            boxX = (imageSize.width - boxW) * 0.5
            boxY = max(12, min(imageSize.height - boxH - 12, (1.0 - normalizedOrigin.y) * imageSize.height - boxH * 0.5))
        } else {
            let rawX = normalizedOrigin.x * imageSize.width
            let rawY = (1.0 - normalizedOrigin.y) * imageSize.height - boxH * 0.5
            boxX = max(8, min(imageSize.width - boxW - 8, rawX))
            boxY = max(8, min(imageSize.height - boxH - 8, rawY))
        }

        let boxRect = CGRect(x: boxX, y: boxY, width: boxW, height: boxH)

        if hasBackground {
            let isDarkText = (color.r * 0.299 + color.g * 0.587 + color.b * 0.114) < 0.45
            let bg = isDarkText
                ? NSColor.white.withAlphaComponent(0.88)
                : NSColor(calibratedWhite: 0.08, alpha: 0.78)
            bg.setFill()
            let cornerRadius = isBannerTitle ? min(14, boxH * 0.28) : min(10, boxH * 0.28)
            NSBezierPath(roundedRect: boxRect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
        }

        let drawRect = CGRect(
            x: boxRect.minX + padX,
            y: boxRect.minY + padY,
            width: boxRect.width - padX * 2,
            height: boxRect.height - padY * 2
        )
        attrStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private static func drawWatermark(
        in ctx: CGContext,
        imageSize: CGSize,
        watermark: WatermarkConfig,
        strokeUnit: CGFloat
    ) {
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        defer { NSGraphicsContext.restoreGraphicsState() }

        let fontSize = max(12, watermark.fontSize * strokeUnit)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let wmColor = watermark.color.nsColor.withAlphaComponent(max(0.08, min(1.0, watermark.opacity)))
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(min(0.45, watermark.opacity * 0.8))
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: wmColor,
            .shadow: shadow
        ]
        let attrStr = NSAttributedString(string: watermark.text, attributes: attrs)
        let size = attrStr.size()
        let margin = max(16, fontSize * 0.9)

        switch watermark.layout {
        case .bottomRight:
            attrStr.draw(at: NSPoint(x: max(margin, imageSize.width - size.width - margin), y: margin))
        case .bottomLeft:
            attrStr.draw(at: NSPoint(x: margin, y: margin))
        case .topRight:
            attrStr.draw(at: NSPoint(x: max(margin, imageSize.width - size.width - margin), y: max(margin, imageSize.height - size.height - margin)))
        case .center:
            attrStr.draw(at: NSPoint(x: (imageSize.width - size.width) * 0.5, y: (imageSize.height - size.height) * 0.5))
        case .tiled:
            ctx.saveGState()
            let stepX = max(size.width + fontSize * 3.2, 160 * strokeUnit)
            let stepY = max(size.height + fontSize * 3.0, 120 * strokeUnit)
            ctx.translateBy(x: imageSize.width * 0.5, y: imageSize.height * 0.5)
            ctx.rotate(by: CGFloat.pi / 7.5) // ~24 deg diagonal watermark
            let diag = hypot(imageSize.width, imageSize.height)
            var y = -diag * 0.65
            while y < diag * 0.65 {
                var x = -diag * 0.65
                while x < diag * 0.65 {
                    attrStr.draw(at: NSPoint(x: x, y: y))
                    x += stepX
                }
                y += stepY
            }
            ctx.restoreGState()
        }
    }

    private static func findExecutable(named name: String) -> String? {
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func runTool(executable: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = FileHandle.nullDevice

        final class DataBox: @unchecked Sendable { var data = Data() }
        let errBox = DataBox()
        let readGroup = DispatchGroup()
        readGroup.enter()

        try process.run()
        // Drain stderr concurrently while the child runs so a verbose encoder never deadlocks on a full pipe!
        DispatchQueue.global(qos: .utility).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }
        process.waitUntilExit()
        readGroup.wait()

        guard process.terminationStatus == 0 else {
            let errMsg = String(data: errBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit \(process.terminationStatus)"
            throw ImageExportError.encodingFailed(errMsg)
        }
    }
}
