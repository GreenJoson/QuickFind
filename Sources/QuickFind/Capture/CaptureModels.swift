import AppKit
import CoreGraphics
import Foundation
import SwiftUI

public enum ImageExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case png
    case jpg
    case webp
    case heic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpg: return "JPG"
        case .webp: return "WebP"
        case .heic: return "HEIC"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpg: return "jpg"
        case .webp: return "webp"
        case .heic: return "heic"
        }
    }

    public var supportsLossyQuality: Bool {
        switch self {
        case .png: return false
        case .jpg, .webp, .heic: return true
        }
    }
}

public enum ImageCompressionMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case original
    case compressed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "原图"
        case .compressed: return "压缩"
        }
    }
}

public struct ImageExportOptions: Equatable, Sendable {
    public var format: ImageExportFormat
    public var mode: ImageCompressionMode
    /// 0.25 ... 1.0 (applies when mode == .compressed and format supports lossy quality)
    public var quality: Double
    /// 0.25 ... 1.0 (applies when mode == .compressed)
    public var scale: Double

    public init(
        format: ImageExportFormat = .png,
        mode: ImageCompressionMode = .original,
        quality: Double = 0.82,
        scale: Double = 1.0
    ) {
        self.format = format
        self.mode = mode
        self.quality = quality
        self.scale = scale
    }

    public var effectiveScale: CGFloat {
        mode == .original ? 1.0 : CGFloat(max(0.25, min(1.0, scale)))
    }

    public var effectiveQuality: Double {
        mode == .original ? 1.0 : max(0.20, min(0.98, quality))
    }
}

public struct RGBA: Equatable, Hashable, Codable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    public static func from(nsColor: NSColor) -> RGBA {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        return RGBA(
            r: Double(converted.redComponent),
            g: Double(converted.greenComponent),
            b: Double(converted.blueComponent),
            a: Double(converted.alphaComponent)
        )
    }

    public static let red = RGBA(r: 1.0, g: 0.23, b: 0.19)
    public static let orange = RGBA(r: 1.0, g: 0.58, b: 0.0)
    public static let yellow = RGBA(r: 1.0, g: 0.80, b: 0.0)
    public static let green = RGBA(r: 0.20, g: 0.78, b: 0.35)
    public static let blue = RGBA(r: 0.0, g: 0.48, b: 1.0)
    public static let purple = RGBA(r: 0.69, g: 0.32, b: 0.87)
    public static let white = RGBA(r: 1.0, g: 1.0, b: 1.0)
    public static let black = RGBA(r: 0.11, g: 0.11, b: 0.12)

    public static let palette: [RGBA] = [
        .red, .orange, .yellow, .green, .blue, .purple, .white, .black
    ]
}

public enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case brush
    case circle
    case rectangle
    case arrow
    case title
    case mosaic

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .brush: return "画笔"
        case .circle: return "画圈"
        case .rectangle: return "矩形"
        case .arrow: return "箭头"
        case .title: return "打标题"
        case .mosaic: return "马赛克"
        }
    }

    public var symbolName: String {
        switch self {
        case .brush: return "pencil.tip"
        case .circle: return "circle"
        case .rectangle: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .title: return "textformat"
        case .mosaic: return "squareshape.split.3x3"
        }
    }
}

/// All coordinates are normalized in `0...1` relative to the image bounds (`(0, 0)` = top-left).
public enum AnnotationItem: Identifiable, Equatable, Sendable {
    case brush(id: UUID, points: [CGPoint], color: RGBA, lineWidth: CGFloat)
    case circle(id: UUID, start: CGPoint, end: CGPoint, color: RGBA, lineWidth: CGFloat)
    case rectangle(id: UUID, start: CGPoint, end: CGPoint, color: RGBA, lineWidth: CGFloat)
    case arrow(id: UUID, start: CGPoint, end: CGPoint, color: RGBA, lineWidth: CGFloat)
    case text(
        id: UUID,
        origin: CGPoint,
        text: String,
        color: RGBA,
        fontSize: CGFloat,
        isBannerTitle: Bool,
        hasBackground: Bool
    )
    case mosaic(id: UUID, start: CGPoint, end: CGPoint, blockSize: CGFloat)

    public var id: UUID {
        switch self {
        case .brush(let id, _, _, _),
             .circle(let id, _, _, _, _),
             .rectangle(let id, _, _, _, _),
             .arrow(let id, _, _, _, _),
             .text(let id, _, _, _, _, _, _),
             .mosaic(let id, _, _, _):
            return id
        }
    }
}

public enum WatermarkLayout: String, CaseIterable, Identifiable, Codable, Sendable {
    case bottomRight
    case bottomLeft
    case topRight
    case center
    case tiled

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bottomRight: return "右下角"
        case .bottomLeft: return "左下角"
        case .topRight: return "右上角"
        case .center: return "居中"
        case .tiled: return "全图平铺"
        }
    }
}

public struct WatermarkConfig: Equatable, Sendable {
    public var enabled: Bool
    public var text: String
    public var opacity: Double
    public var fontSize: CGFloat
    public var color: RGBA
    public var layout: WatermarkLayout

    public init(
        enabled: Bool = false,
        text: String = "QuickFind",
        opacity: Double = 0.38,
        fontSize: CGFloat = 24,
        color: RGBA = .white,
        layout: WatermarkLayout = .bottomRight
    ) {
        self.enabled = enabled
        self.text = text
        self.opacity = opacity
        self.fontSize = fontSize
        self.color = color
        self.layout = layout
    }
}

public struct CaptureHistoryItem: Identifiable {
    public let id: UUID
    public let baseImage: CGImage
    public let createdAt: Date
    public let title: String
    public var savedURL: URL?
    public var annotations: [AnnotationItem]
    public var redoStack: [AnnotationItem]

    public init(
        id: UUID = UUID(),
        baseImage: CGImage,
        createdAt: Date = Date(),
        title: String,
        savedURL: URL? = nil,
        annotations: [AnnotationItem] = [],
        redoStack: [AnnotationItem] = []
    ) {
        self.id = id
        self.baseImage = baseImage
        self.createdAt = createdAt
        self.title = title
        self.savedURL = savedURL
        self.annotations = annotations
        self.redoStack = redoStack
    }

    public var pixelWidth: Int { baseImage.width }
    public var pixelHeight: Int { baseImage.height }
}
