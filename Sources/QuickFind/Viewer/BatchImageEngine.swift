import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Batch Rename Models

public enum BatchRenameCaseMode: String, CaseIterable, Identifiable, Sendable {
    case keep = "保持原样"
    case lowercase = "全部小写"
    case uppercase = "全部大写"

    public var id: String { rawValue }
}

public struct BatchRenameTemplate: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let pattern: String
    public let description: String

    public static let presets: [BatchRenameTemplate] = [
        BatchRenameTemplate(id: "name_seq", title: "原名 + 序号", pattern: "{name}_{n:03}", description: "如 photo_001.jpg"),
        BatchRenameTemplate(id: "date_seq", title: "日期 + 序号", pattern: "{date}_{n:03}", description: "如 2026-12-05_001.jpg"),
        BatchRenameTemplate(id: "img_seq", title: "统一前缀 + 序号", pattern: "IMG_{n:03}", description: "如 IMG_001.png"),
        BatchRenameTemplate(id: "parent_seq", title: "文件夹名 + 序号", pattern: "{parent}_{n:03}", description: "如 Wallpapers_001.webp"),
        BatchRenameTemplate(id: "name_dims", title: "原名 + 像素尺寸", pattern: "{name}_{w}x{h}", description: "如 banner_1920x1080.png"),
        BatchRenameTemplate(id: "find_replace", title: "原名（查找替换）", pattern: "{name}", description: "配合下方查找/替换使用")
    ]
}

public struct BatchRenameConfig: Equatable, Sendable {
    public var pattern: String = "{name}_{n:03}"
    public var startNumber: Int = 1
    public var step: Int = 1
    public var findText: String = ""
    public var replaceText: String = ""
    public var caseMode: BatchRenameCaseMode = .keep

    public init(
        pattern: String = "{name}_{n:03}",
        startNumber: Int = 1,
        step: Int = 1,
        findText: String = "",
        replaceText: String = "",
        caseMode: BatchRenameCaseMode = .keep
    ) {
        self.pattern = pattern
        self.startNumber = startNumber
        self.step = step
        self.findText = findText
        self.replaceText = replaceText
        self.caseMode = caseMode
    }
}

public struct BatchRenamePreviewRow: Identifiable, Equatable, Sendable {
    public let id: URL
    public let sourceURL: URL
    public let targetURL: URL
    public let oldName: String
    public let newName: String
    public let conflictReason: String?

    public var isUnchanged: Bool { sourceURL.standardizedFileURL == targetURL.standardizedFileURL }
    public var hasConflict: Bool { conflictReason != nil }
}

public struct BatchRenameResult: Sendable {
    public let renamedPairs: [(oldURL: URL, newURL: URL)]
    public let skippedCount: Int
    public let errors: [String]
}

// MARK: - Batch Resize Models

public enum BatchResizeAnchorAxis: String, Sendable, Equatable {
    case width
    case height
}

public enum BatchResizeModeKind: String, CaseIterable, Identifiable, Sendable {
    case keepOriginal = "不改尺寸"
    case percentage = "按百分比"
    case customPixels = "自定义尺寸"

    public var id: String { rawValue }
}

public struct BatchResizeConfig: Equatable, Sendable {
    public var mode: BatchResizeModeKind = .keepOriginal
    /// Percentage from 1 ... 200 (e.g., 95, 75, 50, 25, 20, 10, or custom).
    public var percentage: Double = 50
    /// Custom target width in pixels (optional when unlocked or when height drives aspect-locked resize).
    public var customWidth: Int? = nil
    /// Custom target height in pixels (optional when unlocked or when width drives aspect-locked resize).
    public var customHeight: Int? = nil
    /// When true, enforces proportional scaling matching each image's aspect ratio (e.g., 500x500 width->250 becomes 250x250).
    /// When false, forces exact custom W x H non-proportionally.
    public var lockAspectRatio: Bool = true
    /// Which dimension was most recently edited by the user when lockAspectRatio == true.
    public var anchorAxis: BatchResizeAnchorAxis = .width

    public static let percentagePresets: [Double] = [95, 75, 50, 25, 20, 10]

    public init(
        mode: BatchResizeModeKind = .keepOriginal,
        percentage: Double = 50,
        customWidth: Int? = nil,
        customHeight: Int? = nil,
        lockAspectRatio: Bool = true,
        anchorAxis: BatchResizeAnchorAxis = .width
    ) {
        self.mode = mode
        self.percentage = percentage
        self.customWidth = customWidth
        self.customHeight = customHeight
        self.lockAspectRatio = lockAspectRatio
        self.anchorAxis = anchorAxis
    }
}

// MARK: - Batch Compression & Format Models

public enum BatchOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case keepOriginal = "保持原格式（最优算法）"
    case autoSmallest = "智能选最小格式（多算法竞速）"
    case webp = "WebP (cwebp)"
    case avif = "AVIF (avifenc)"
    case jpg = "JPG (cjpeg 优化)"
    case png = "PNG (智能量化/无损)"
    case heic = "HEIC (Apple 硬件)"

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .keepOriginal: return "保持原格式"
        case .autoSmallest: return "智能最优最小"
        case .webp: return "WebP"
        case .avif: return "AVIF"
        case .jpg: return "JPG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        }
    }
}

public enum BatchOutputDestination: String, CaseIterable, Identifiable, Sendable {
    case subfolder = "输出到子目录 QuickFind_Batch"
    case overwriteOriginal = "直接覆盖原文件"

    public var id: String { rawValue }
}

public struct BatchCompressConfig: Equatable, Sendable {
    public var resize: BatchResizeConfig = BatchResizeConfig()
    public var outputFormat: BatchOutputFormat = .keepOriginal
    /// Quality 0.25 ... 0.95 (or 1.0 when lossless == true)
    public var quality: Double = 0.80
    public var lossless: Bool = false
    public var destination: BatchOutputDestination = .subfolder
    /// If true and keepOriginal with no resize, keep original bytes if every candidate is larger.
    public var preventBloat: Bool = true

    public init(
        resize: BatchResizeConfig = BatchResizeConfig(),
        outputFormat: BatchOutputFormat = .keepOriginal,
        quality: Double = 0.80,
        lossless: Bool = false,
        destination: BatchOutputDestination = .subfolder,
        preventBloat: Bool = true
    ) {
        self.resize = resize
        self.outputFormat = outputFormat
        self.quality = quality
        self.lossless = lossless
        self.destination = destination
        self.preventBloat = preventBloat
    }
}

public struct CompressionCandidateResult: Sendable {
    public let data: Data
    public let fileExtension: String
    public let algorithmName: String
}

public struct BatchItemProcessReport: Identifiable, Sendable {
    public let id: UUID = UUID()
    public let sourceURL: URL
    public let outputURL: URL?
    public let originalBytes: Int64
    public let outputBytes: Int64
    public let originalSize: CGSize
    public let outputSize: CGSize
    public let winningAlgorithm: String
    public let errorMessage: String?

    public var savedBytes: Int64 { max(0, originalBytes - outputBytes) }
    public var savedPercent: Double {
        guard originalBytes > 0 else { return 0 }
        return Double(originalBytes - outputBytes) / Double(originalBytes) * 100.0
    }
}

public struct BatchProcessSummary: Sendable {
    public let items: [BatchItemProcessReport]
    public let outputDirectory: URL?

    public var successCount: Int { items.filter { $0.errorMessage == nil }.count }
    public var failureCount: Int { items.filter { $0.errorMessage != nil }.count }
    public var totalOriginalBytes: Int64 { items.reduce(0) { $0 + $1.originalBytes } }
    public var totalOutputBytes: Int64 { items.reduce(0) { $0 + ($1.errorMessage == nil ? $1.outputBytes : $1.originalBytes) } }
    public var totalSavedBytes: Int64 { max(0, totalOriginalBytes - totalOutputBytes) }
    public var totalSavedPercent: Double {
        guard totalOriginalBytes > 0 else { return 0 }
        return Double(totalOriginalBytes - totalOutputBytes) / Double(totalOriginalBytes) * 100.0
    }
}

public struct AvailableCompressionEngines: Sendable {
    public let hasCwebp: Bool
    public let hasCjpeg: Bool
    public let hasAvifenc: Bool
    public let hasPngquant: Bool
    public let hasOxipng: Bool
    public let hasFfmpeg: Bool

    public var activeSummaryBadges: [String] {
        var list: [String] = []
        if hasCwebp { list.append("cwebp (WebP)") }
        if hasCjpeg { list.append("cjpeg (Moz/Turbo JPG)") }
        if hasAvifenc { list.append("avifenc (AVIF)") }
        if hasPngquant { list.append("pngquant (TinyPNG算法)") }
        if hasOxipng { list.append("oxipng (Rust无损PNG)") }
        if !hasPngquant && hasFfmpeg { list.append("FFmpeg 调色板PNG") }
        list.append("Apple HEIC / ImageIO")
        return list
    }

    public var optionalInstallHint: String? {
        var missing: [String] = []
        if !hasPngquant { missing.append("pngquant") }
        if !hasOxipng { missing.append("oxipng") }
        guard !missing.isEmpty else { return nil }
        return "可选增强：终端运行 brew install \(missing.joined(separator: " ")) 可启用业界顶级的 PNG 量化+无损压缩引擎"
    }
}

// MARK: - Batch Image Engine

public enum BatchImageEngine {

    // MARK: - Engine Detection

    public static func detectAvailableEngines() -> AvailableCompressionEngines {
        AvailableCompressionEngines(
            hasCwebp: findTool("cwebp") != nil,
            hasCjpeg: findTool("cjpeg") != nil,
            hasAvifenc: findTool("avifenc") != nil,
            hasPngquant: findTool("pngquant") != nil,
            hasOxipng: findTool("oxipng") != nil,
            hasFfmpeg: findTool("ffmpeg") != nil
        )
    }

    // MARK: - 1. Batch Rename Preview & Safe Two-Phase Execution

    public static func previewRename(
        urls: [URL],
        config: BatchRenameConfig,
        referenceDate: Date = Date()
    ) -> [BatchRenamePreviewRow] {
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HHmmss"

        let dateStr = dateFmt.string(from: referenceDate)
        let timeStr = timeFmt.string(from: referenceDate)
        let pattern = config.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "{name}"
            : config.pattern
        let needsDimensions = pattern.contains("{w}") || pattern.contains("{h}")

        // Respect actual volume case-sensitivity (APFS default on macOS is case-insensitive)
        var dirCaseSensitiveCache: [String: Bool] = [:]
        func pathKey(for url: URL) -> String {
            let dir = url.deletingLastPathComponent()
            let dirPath = dir.path
            let isCaseSensitive: Bool
            if let cached = dirCaseSensitiveCache[dirPath] {
                isCaseSensitive = cached
            } else {
                let vals = try? dir.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                let cs = vals?.volumeSupportsCaseSensitiveNames ?? false
                dirCaseSensitiveCache[dirPath] = cs
                isCaseSensitive = cs
            }
            return isCaseSensitive ? url.path : url.path.lowercased()
        }

        let sourceSet = Set(urls.map { pathKey(for: $0.standardizedFileURL) })
        var draftTargets: [(url: URL, newName: String, targetURL: URL, baseError: String?)] = []
        draftTargets.reserveCapacity(urls.count)

        let tokenRegex = try? NSRegularExpression(pattern: "\\{(name|date|time|parent|ext|w|h|n(?::0[2-6])?)\\}")

        for (idx, url) in urls.enumerated() {
            let stdURL = url.standardizedFileURL
            let ext = stdURL.pathExtension
            var stem = stdURL.deletingPathExtension().lastPathComponent
            let parentName = stdURL.deletingLastPathComponent().lastPathComponent

            if !config.findText.isEmpty {
                stem = stem.replacingOccurrences(of: config.findText, with: config.replaceText)
            }

            let seqVal = config.startNumber + idx * max(1, config.step)
            let dims = needsDimensions ? ImageViewerService.fastReadImageDimensions(url: stdURL) : nil

            // Single-pass tokenization so literal "{date}" or "{n}" inside original filenames is NEVER double-interpreted!
            var rendered = pattern
            if let regex = tokenRegex {
                let nsPattern = pattern as NSString
                let matches = regex.matches(in: pattern, range: NSRange(location: 0, length: nsPattern.length))
                let mutable = NSMutableString(string: pattern)
                for match in matches.reversed() {
                    let token = nsPattern.substring(with: match.range)
                    let replacement: String
                    switch token {
                    case "{name}": replacement = stem
                    case "{date}": replacement = dateStr
                    case "{time}": replacement = timeStr
                    case "{parent}": replacement = parentName
                    case "{ext}": replacement = ext.lowercased()
                    case "{w}": replacement = dims.map { "\($0.width)" } ?? "0"
                    case "{h}": replacement = dims.map { "\($0.height)" } ?? "0"
                    case "{n}": replacement = "\(seqVal)"
                    default:
                        if token.hasPrefix("{n:0"), token.hasSuffix("}"),
                           let widthChar = token.dropFirst(4).first,
                           let width = Int(String(widthChar)), width >= 2, width <= 6 {
                            replacement = String(format: "%0\(width)d", seqVal)
                        } else {
                            replacement = token
                        }
                    }
                    mutable.replaceCharacters(in: match.range, with: replacement)
                }
                rendered = mutable as String
            }

            switch config.caseMode {
            case .keep: break
            case .lowercase: rendered = rendered.lowercased()
            case .uppercase: rendered = rendered.uppercased()
            }

            // Sanitize forbidden path characters
            let invalidChars = rendered.contains("/") || rendered.contains(":")
            let trimmedStem = rendered.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = ext.isEmpty ? trimmedStem : "\(trimmedStem).\(ext)"
            let targetURL = stdURL.deletingLastPathComponent().appendingPathComponent(finalName).standardizedFileURL

            var err: String?
            if trimmedStem.isEmpty {
                err = "生成文件名为空"
            } else if invalidChars {
                err = "文件名不能包含 / 或 :"
            }
            draftTargets.append((stdURL, finalName, targetURL, err))
        }

        // Count target path frequencies using volume-appropriate key comparison
        var targetCounts: [String: Int] = [:]
        for item in draftTargets {
            let key = pathKey(for: item.targetURL)
            targetCounts[key, default: 0] += 1
        }

        return draftTargets.map { item in
            var conflict = item.baseError
            let targetKey = pathKey(for: item.targetURL)
            if conflict == nil {
                if (targetCounts[targetKey] ?? 0) > 1 {
                    conflict = "批量重命名结果存在重名冲突"
                } else if item.targetURL != item.url
                    && !sourceSet.contains(targetKey)
                    && FileManager.default.fileExists(atPath: item.targetURL.path) {
                    conflict = "目标目录已存在同名文件"
                }
            }
            return BatchRenamePreviewRow(
                id: item.url,
                sourceURL: item.url,
                targetURL: item.targetURL,
                oldName: item.url.lastPathComponent,
                newName: item.newName,
                conflictReason: conflict
            )
        }
    }

    /// Executes batch rename safely via a two-phase temp-UUID rename so swaps (e.g. a.png <-> b.png) never collide.
    public static func executeBatchRename(rows: [BatchRenamePreviewRow]) -> BatchRenameResult {
        let validToMove = rows.filter { !$0.hasConflict && !$0.isUnchanged }
        let skipped = rows.count - validToMove.count
        guard !validToMove.isEmpty else {
            return BatchRenameResult(renamedPairs: [], skippedCount: skipped, errors: [])
        }

        let fm = FileManager.default
        var staged: [(oldURL: URL, tempURL: URL, finalURL: URL)] = []
        var errors: [String] = []

        // Phase 1: move each source to a unique temporary sibling name
        for row in validToMove {
            let tmpName = ".qf_rename_\(UUID().uuidString)_\(row.sourceURL.lastPathComponent)"
            let tmpURL = row.sourceURL.deletingLastPathComponent().appendingPathComponent(tmpName)
            do {
                try fm.moveItem(at: row.sourceURL, to: tmpURL)
                staged.append((row.sourceURL, tmpURL, row.targetURL))
            } catch {
                errors.append("\(row.oldName): \(error.localizedDescription)")
            }
        }

        // Phase 2: move staged temps to final target names, reporting rollback recovery location if rollback also fails
        var renamed: [(oldURL: URL, newURL: URL)] = []
        for item in staged {
            do {
                try fm.moveItem(at: item.tempURL, to: item.finalURL)
                renamed.append((item.oldURL, item.finalURL))
            } catch {
                do {
                    try fm.moveItem(at: item.tempURL, to: item.oldURL)
                    errors.append("\(item.oldURL.lastPathComponent) → \(item.finalURL.lastPathComponent): \(error.localizedDescription)")
                } catch let rollbackErr {
                    errors.append("\(item.oldURL.lastPathComponent) 改名及回滚均失败（临时文件保存在 \(item.tempURL.lastPathComponent)）：\(rollbackErr.localizedDescription)")
                }
            }
        }

        return BatchRenameResult(renamedPairs: renamed, skippedCount: skipped, errors: errors)
    }

    // MARK: - 2. Target Dimension Calculator (Percentage & Aspect-Locked / Free Custom)

    public static let maxAllowedDimensionPx: Int = 16_384
    public static let maxAllowedTotalPixels: Double = 120_000_000.0

    public static func computeTargetSize(
        originalWidth: Int,
        originalHeight: Int,
        config: BatchResizeConfig
    ) -> (width: Int, height: Int) {
        guard originalWidth > 0, originalHeight > 0 else {
            return (max(1, min(maxAllowedDimensionPx, originalWidth)), max(1, min(maxAllowedDimensionPx, originalHeight)))
        }

        let maxDim = Double(maxAllowedDimensionPx)

        func clampPair(_ rawW: Double, _ rawH: Double, preserveAspect: Bool) -> (Int, Int) {
            var w = max(1.0, rawW)
            var h = max(1.0, rawH)
            if preserveAspect {
                let scaleDown = min(1.0, min(maxDim / w, maxDim / h))
                w *= scaleDown
                h *= scaleDown
                let pixels = w * h
                if pixels > maxAllowedTotalPixels {
                    let pxScale = sqrt(maxAllowedTotalPixels / pixels)
                    w *= pxScale
                    h *= pxScale
                }
            } else {
                w = min(maxDim, w)
                h = min(maxDim, h)
                let pixels = w * h
                if pixels > maxAllowedTotalPixels {
                    let pxScale = sqrt(maxAllowedTotalPixels / pixels)
                    w = max(1.0, w * pxScale)
                    h = max(1.0, h * pxScale)
                }
            }
            return (max(1, Int(round(w))), max(1, Int(round(h))))
        }

        switch config.mode {
        case .keepOriginal:
            return (originalWidth, originalHeight)

        case .percentage:
            let pct = max(1.0, min(200.0, config.percentage)) / 100.0
            return clampPair(Double(originalWidth) * pct, Double(originalHeight) * pct, preserveAspect: true)

        case .customPixels:
            let validW: Double? = config.customWidth.flatMap { $0 >= 1 ? Double(min($0, maxAllowedDimensionPx)) : nil }
            let validH: Double? = config.customHeight.flatMap { $0 >= 1 ? Double(min($0, maxAllowedDimensionPx)) : nil }

            if config.lockAspectRatio {
                let ratio = Double(originalHeight) / Double(originalWidth)
                switch config.anchorAxis {
                case .width:
                    if let targetW = validW {
                        return clampPair(targetW, targetW * ratio, preserveAspect: true)
                    } else if let targetH = validH {
                        return clampPair(targetH / ratio, targetH, preserveAspect: true)
                    }
                case .height:
                    if let targetH = validH {
                        return clampPair(targetH / ratio, targetH, preserveAspect: true)
                    } else if let targetW = validW {
                        return clampPair(targetW, targetW * ratio, preserveAspect: true)
                    }
                }
                return (originalWidth, originalHeight)
            } else {
                let targetW = validW ?? Double(originalWidth)
                let targetH = validH ?? Double(originalHeight)
                return clampPair(targetW, targetH, preserveAspect: false)
            }
        }
    }

    // MARK: - 3. Smart Optimal-Algorithm Compression Engine

    /// Races GitHub's best open-source encoders (cwebp, avifenc, cjpeg/mozjpeg, pngquant+oxipng, ffmpeg palette, Apple HEIC/ImageIO)
    /// and returns the smallest valid output honoring requested format & lossless constraints strictly.
    public static func compressBestAlgorithm(
        cgImage: CGImage,
        originalExtension: String,
        originalFileBytes: Data? = nil,
        wasResized: Bool = false,
        sourceBitsPerComponent: Int? = nil,
        config: BatchCompressConfig
    ) throws -> CompressionCandidateResult {
        if Task.isCancelled { throw CancellationError() }
        let q = config.lossless ? 1.0 : max(0.20, min(0.96, config.quality))
        let qInt = max(20, min(100, Int(round(q * 100))))
        let lowerExt = originalExtension.lowercased()
        let effectiveBitsPerComponent = max(cgImage.bitsPerComponent, sourceBitsPerComponent ?? cgImage.bitsPerComponent)

        var candidates: [CompressionCandidateResult] = []

        switch config.outputFormat {
        case .keepOriginal:
            switch lowerExt {
            case "png":
                candidates.append(contentsOf: encodePNGCandidates(cgImage: cgImage, quality: q, lossless: config.lossless))
            case "jpg", "jpeg":
                if config.lossless {
                    throw ImageExportError.encodingFailed("JPG 不支持真无损重编码，请取消「无损模式」或切换为 PNG / WebP / AVIF")
                }
                candidates.append(contentsOf: encodeJPEGCandidates(cgImage: cgImage, quality: q))
            case "webp":
                if config.lossless && effectiveBitsPerComponent > 8 {
                    throw ImageExportError.encodingFailed("16-bit 图像无法无损转为 8-bit WebP，请使用 PNG")
                }
                if let webp = encodeWebPCandidate(cgImage: cgImage, qualityInt: qInt, lossless: config.lossless) {
                    candidates.append(webp)
                }
            case "avif":
                if config.lossless && effectiveBitsPerComponent > 8 {
                    throw ImageExportError.encodingFailed("高位深图像在当前 AVIF 无损模式下已跳过，请使用 PNG 保留完整精度")
                }
                if let avif = encodeAVIFCandidate(cgImage: cgImage, qualityInt: qInt, lossless: config.lossless) {
                    candidates.append(avif)
                }
            case "heic", "heif":
                if config.lossless {
                    throw ImageExportError.encodingFailed("HEIC 编码器仅支持有损画质，请取消「无损模式」或切换为 PNG / WebP / AVIF")
                }
                if let heic = encodeImageIOCandidate(cgImage: cgImage, utType: UTType.heic.identifier, ext: "heic", quality: q, label: "Apple HEIC") {
                    candidates.append(heic)
                }
            default:
                // Never silently flatten PSD / GIF / RAW / SVG / TIFF into PNG/JPG when user explicitly chose "保持原格式"!
                throw ImageExportError.encodingFailed(".\(lowerExt.isEmpty ? "unknown" : lowerExt) 格式不支持「保持原格式」直接压缩（避免丢失图层/动画/原始数据），请在上方选择目标输出格式")
            }

            if config.preventBloat, !wasResized, let origData = originalFileBytes, !origData.isEmpty {
                let normalizedExt = (lowerExt == "jpeg") ? "jpg" : lowerExt
                candidates.append(CompressionCandidateResult(
                    data: origData,
                    fileExtension: normalizedExt,
                    algorithmName: "原图已最优 (保留原字节)"
                ))
            }

        case .autoSmallest:
            let allow8BitLosslessEncoders = !config.lossless || effectiveBitsPerComponent <= 8
            if allow8BitLosslessEncoders,
               let webp = encodeWebPCandidate(cgImage: cgImage, qualityInt: qInt, lossless: config.lossless) {
                candidates.append(webp)
            }
            if allow8BitLosslessEncoders,
               let avif = encodeAVIFCandidate(cgImage: cgImage, qualityInt: qInt, lossless: config.lossless) {
                candidates.append(avif)
            }
            if config.lossless {
                // Strictly true-lossless candidates only!
                candidates.append(contentsOf: encodePNGCandidates(cgImage: cgImage, quality: 1.0, lossless: true))
            } else {
                if let heic = encodeImageIOCandidate(cgImage: cgImage, utType: UTType.heic.identifier, ext: "heic", quality: q, label: "Apple HEIC") {
                    candidates.append(heic)
                }
                if imageHasAlpha(cgImage) {
                    candidates.append(contentsOf: encodePNGCandidates(cgImage: cgImage, quality: q, lossless: false))
                } else {
                    candidates.append(contentsOf: encodeJPEGCandidates(cgImage: cgImage, quality: q))
                }
            }

            if config.preventBloat, !wasResized, let origData = originalFileBytes, !origData.isEmpty,
               ["png", "jpg", "jpeg", "webp", "avif", "heic", "heif"].contains(lowerExt) {
                let normalizedExt = (lowerExt == "jpeg") ? "jpg" : lowerExt
                candidates.append(CompressionCandidateResult(
                    data: origData,
                    fileExtension: normalizedExt,
                    algorithmName: "原图已最优 (保留原字节)"
                ))
            }

        case .webp:
            if config.lossless && effectiveBitsPerComponent > 8 {
                throw ImageExportError.encodingFailed("WebP 无损仅支持 8-bit 通道，高位深原图请改用 PNG 或关闭无损模式")
            }
            if let webp = encodeWebPCandidate(cgImage: cgImage, qualityInt: qInt, lossless: config.lossless) {
                candidates.append(webp)
            } else {
                throw ImageExportError.webpToolUnavailable
            }

        case .avif:
            if config.lossless && effectiveBitsPerComponent > 8 {
                throw ImageExportError.encodingFailed("高位深原图请改用 PNG 或关闭无损模式以避免位深截断")
            }
            if let avif = encodeAVIFCandidate(cgImage: cgImage, qualityInt: qInt, lossless: config.lossless) {
                candidates.append(avif)
            } else {
                throw ImageExportError.encodingFailed("未检测到 avifenc 编码器或编码失败（可用 brew install libavif 安装）")
            }

        case .jpg:
            if config.lossless {
                throw ImageExportError.encodingFailed("JPG 仅支持有损压缩，请取消勾选「无损模式」")
            }
            candidates.append(contentsOf: encodeJPEGCandidates(cgImage: cgImage, quality: q))

        case .png:
            candidates.append(contentsOf: encodePNGCandidates(cgImage: cgImage, quality: q, lossless: config.lossless))

        case .heic:
            if config.lossless {
                throw ImageExportError.encodingFailed("Apple HEIC 仅支持有损压缩，请取消勾选「无损模式」")
            }
            if let heic = encodeImageIOCandidate(cgImage: cgImage, utType: UTType.heic.identifier, ext: "heic", quality: q, label: "Apple HEIC") {
                candidates.append(heic)
            } else {
                throw ImageExportError.encodingFailed("HEIC 编码失败")
            }
        }

        if Task.isCancelled { throw CancellationError() }

        if let best = candidates.filter({ !$0.data.isEmpty }).min(by: { $0.data.count < $1.data.count }) {
            return best
        }
        throw ImageExportError.encodingFailed("所选格式没有可用的图像编码器")
    }

    // MARK: - Batch Execution Runner

    public static func runBatchProcess(
        urls: [URL],
        config: BatchCompressConfig,
        onProgress: @escaping @Sendable (Int, Int, BatchItemProcessReport) -> Void
    ) async -> BatchProcessSummary {
        let total = urls.count
        guard total > 0 else {
            return BatchProcessSummary(items: [], outputDirectory: nil)
        }

        var sharedOutputDir: URL?
        if config.destination == .subfolder, let first = urls.first {
            let dir = first.deletingLastPathComponent().appendingPathComponent("QuickFind_Batch", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            sharedOutputDir = dir
        }

        var reports: [BatchItemProcessReport] = []
        reports.reserveCapacity(total)
        var usedSubfolderKeys: Set<String> = []

        for (idx, url) in urls.enumerated() {
            if Task.isCancelled { break }
            let report = await processSingleImage(
                url: url,
                config: config,
                sharedOutputDir: sharedOutputDir,
                usedSubfolderKeys: &usedSubfolderKeys
            )
            if Task.isCancelled { break }
            reports.append(report)
            onProgress(idx + 1, total, report)
        }

        return BatchProcessSummary(items: reports, outputDirectory: sharedOutputDir)
    }

    private static func isMultiFrameImage(at url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(src) > 1
    }

    private static func actualContainerExtension(at url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let typeId = CGImageSourceGetType(src) as String? else {
            return nil
        }
        switch typeId {
        case UTType.png.identifier: return "png"
        case UTType.jpeg.identifier: return "jpg"
        case UTType.webP.identifier: return "webp"
        case UTType.heic.identifier, UTType.heif.identifier: return "heic"
        case "public.avif": return "avif"
        default: return nil
        }
    }

    private static func fileIdentity(_ url: URL) -> (dev: Int32, ino: UInt64)? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return (st.st_dev, st.st_ino)
    }

    private static func isSameFileOnDisk(_ a: URL, _ b: URL) -> Bool {
        guard let idA = fileIdentity(a), let idB = fileIdentity(b) else { return false }
        return idA.dev == idB.dev && idA.ino == idB.ino
    }

    /// Writes `data` exclusively using POSIX `O_CREAT | O_EXCL` (`.withoutOverwriting`) so concurrent tasks or cloud sync
    /// can NEVER be silently clobbered. On collision, atomically increments suffix until a free filename succeeds.
    private static func writeExclusiveNewFile(
        data: Data,
        in dir: URL,
        baseName: String,
        ext: String,
        usedKeys: inout Set<String>
    ) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var suffix = 1
        while suffix <= 10_000 {
            let name = (suffix == 1) ? "\(baseName).\(ext)" : "\(baseName)_\(suffix).\(ext)"
            let candidate = dir.appendingPathComponent(name).standardizedFileURL
            let key = candidate.path.lowercased()
            if usedKeys.contains(key) {
                suffix += 1
                continue
            }
            do {
                try data.write(to: candidate, options: .withoutOverwriting)
                usedKeys.insert(key)
                return candidate
            } catch let err as NSError where err.domain == NSCocoaErrorDomain && err.code == NSFileWriteFileExistsError {
                usedKeys.insert(key)
                suffix += 1
            } catch let err as NSError where err.domain == NSPOSIXErrorDomain && err.code == Int(EEXIST) {
                usedKeys.insert(key)
                suffix += 1
            }
        }
        throw ImageExportError.encodingFailed("目标目录重名过多，无法生成独占文件名")
    }

    private static func processSingleImage(
        url: URL,
        config: BatchCompressConfig,
        sharedOutputDir: URL?,
        usedSubfolderKeys: inout Set<String>
    ) async -> BatchItemProcessReport {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let origBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let initialSourceId = fileIdentity(url)

        if Task.isCancelled {
            return BatchItemProcessReport(
                sourceURL: url, outputURL: nil, originalBytes: origBytes, outputBytes: origBytes,
                originalSize: .zero, outputSize: .zero, winningAlgorithm: "-", errorMessage: "已取消"
            )
        }

        // Guard animated multi-frame images (GIF/APNG/animated WebP) and verify real container format in keepOriginal mode
        if config.outputFormat == .keepOriginal {
            if isMultiFrameImage(at: url) {
                return BatchItemProcessReport(
                    sourceURL: url, outputURL: nil, originalBytes: origBytes, outputBytes: origBytes,
                    originalSize: .zero, outputSize: .zero, winningAlgorithm: "-",
                    errorMessage: "动图（多帧图像）已跳过，避免丢失动画帧"
                )
            }
            if actualContainerExtension(at: url) == nil {
                return BatchItemProcessReport(
                    sourceURL: url, outputURL: nil, originalBytes: origBytes, outputBytes: origBytes,
                    originalSize: .zero, outputSize: .zero, winningAlgorithm: "-",
                    errorMessage: "该文件实际容器格式不支持「保持原格式」压缩（避免丢失图层/RAW 数据），请选择具体输出格式"
                )
            }
        }

        guard let decoded = await ImageViewerService.loadCGImage(from: url) else {
            return BatchItemProcessReport(
                sourceURL: url,
                outputURL: nil,
                originalBytes: origBytes,
                outputBytes: origBytes,
                originalSize: .zero,
                outputSize: .zero,
                winningAlgorithm: "-",
                errorMessage: "无法解码图片"
            )
        }

        if Task.isCancelled {
            return BatchItemProcessReport(
                sourceURL: url, outputURL: nil, originalBytes: origBytes, outputBytes: origBytes,
                originalSize: CGSize(width: decoded.width, height: decoded.height),
                outputSize: CGSize(width: decoded.width, height: decoded.height),
                winningAlgorithm: "-", errorMessage: "已取消"
            )
        }

        let origSize = CGSize(width: decoded.width, height: decoded.height)
        // Capture bit depth BEFORE any 8-bit CGContext resize so 16-bit images are accurately detected in lossless mode!
        let sourceBitsPerComponent = decoded.bitsPerComponent
        let targetDims = computeTargetSize(originalWidth: decoded.width, originalHeight: decoded.height, config: config.resize)
        let wasResized = (targetDims.width != decoded.width || targetDims.height != decoded.height)

        let workingImg: CGImage
        if wasResized {
            guard let resized = ImageViewerService.resizeImageExact(decoded, targetWidth: targetDims.width, targetHeight: targetDims.height) else {
                return BatchItemProcessReport(
                    sourceURL: url,
                    outputURL: nil,
                    originalBytes: origBytes,
                    outputBytes: origBytes,
                    originalSize: origSize,
                    outputSize: origSize,
                    winningAlgorithm: "-",
                    errorMessage: "目标尺寸过大或内存不足，缩放失败"
                )
            }
            workingImg = resized
        } else {
            workingImg = decoded
        }

        let origData = (!wasResized && config.preventBloat) ? (try? Data(contentsOf: url)) : nil
        let effectiveExt = actualContainerExtension(at: url) ?? url.pathExtension

        do {
            // Structured child task via TaskGroup so parent Task cancellation propagates immediately into encoder subprocesses!
            let best: CompressionCandidateResult = try await withThrowingTaskGroup(of: CompressionCandidateResult.self) { group in
                group.addTask(priority: .userInitiated) {
                    try compressBestAlgorithm(
                        cgImage: workingImg,
                        originalExtension: effectiveExt,
                        originalFileBytes: origData,
                        wasResized: wasResized,
                        sourceBitsPerComponent: sourceBitsPerComponent,
                        config: config
                    )
                }
                guard let first = try await group.next() else {
                    throw CancellationError()
                }
                return first
            }

            if Task.isCancelled {
                throw CancellationError()
            }

            let baseName = url.deletingPathExtension().lastPathComponent
            let destURL: URL
            var algorithmLabel = best.algorithmName

            if config.destination == .subfolder {
                let destDir = sharedOutputDir ?? url.deletingLastPathComponent().appendingPathComponent("QuickFind_Batch", isDirectory: true)
                if Task.isCancelled { throw CancellationError() }
                destURL = try writeExclusiveNewFile(
                    data: best.data,
                    in: destDir,
                    baseName: baseName,
                    ext: best.fileExtension,
                    usedKeys: &usedSubfolderKeys
                )
            } else {
                let destDir = url.deletingLastPathComponent()
                let desiredDest = destDir.appendingPathComponent("\(baseName).\(best.fileExtension)").standardizedFileURL
                let sameUnderlyingFile = isSameFileOnDisk(desiredDest, url)

                if algorithmLabel.contains("保留原字节") && sameUnderlyingFile {
                    algorithmLabel = "原图已最优 (跳过写入)"
                    return BatchItemProcessReport(
                        sourceURL: url,
                        outputURL: url,
                        originalBytes: origBytes,
                        outputBytes: origBytes,
                        originalSize: origSize,
                        outputSize: CGSize(width: workingImg.width, height: workingImg.height),
                        winningAlgorithm: algorithmLabel,
                        errorMessage: nil
                    )
                }

                if Task.isCancelled { throw CancellationError() }

                if sameUnderlyingFile, let origId = initialSourceId {
                    // Bind in-place overwrite directly to the verified inode FD (O_RDWR | O_NOFOLLOW + fstat check)
                    // so a swapped/replaced file at that path can NEVER be overwritten!
                    if overwriteVerifiedInodeInPlace(url: desiredDest, expectedId: origId, data: best.data) {
                        destURL = desiredDest
                    } else {
                        // Source inode changed or not writable in-place: commit exclusively as a separate file & preserve whatever is there!
                        var localUsed: Set<String> = []
                        destURL = try writeExclusiveNewFile(
                            data: best.data,
                            in: destDir,
                            baseName: baseName,
                            ext: best.fileExtension,
                            usedKeys: &localUsed
                        )
                    }
                } else {
                    // Different extension: commit exclusively (O_CREAT | O_EXCL) so an unrelated existing file is NEVER clobbered!
                    var localUsed: Set<String> = []
                    destURL = try writeExclusiveNewFile(
                        data: best.data,
                        in: destDir,
                        baseName: baseName,
                        ext: best.fileExtension,
                        usedKeys: &localUsed
                    )

                    // Only unlink original via FD-pinned directory check if its inode STILL matches pre-processed source
                    // and differs from destURL; otherwise preserve both safely!
                    if let origId = initialSourceId, !isSameFileOnDisk(destURL, url) {
                        if let unlinkErr = unlinkIfInodeMatches(url: url, expectedId: origId) {
                            return BatchItemProcessReport(
                                sourceURL: url,
                                outputURL: destURL,
                                originalBytes: origBytes,
                                outputBytes: Int64(best.data.count),
                                originalSize: origSize,
                                outputSize: CGSize(width: workingImg.width, height: workingImg.height),
                                winningAlgorithm: algorithmLabel,
                                errorMessage: "新文件已独占保存为 \(destURL.lastPathComponent)，原文件已保留（\(unlinkErr)）"
                            )
                        }
                    }
                }
            }

            return BatchItemProcessReport(
                sourceURL: url,
                outputURL: destURL,
                originalBytes: origBytes,
                outputBytes: Int64(best.data.count),
                originalSize: origSize,
                outputSize: CGSize(width: workingImg.width, height: workingImg.height),
                winningAlgorithm: algorithmLabel,
                errorMessage: nil
            )
        } catch is CancellationError {
            return BatchItemProcessReport(
                sourceURL: url,
                outputURL: nil,
                originalBytes: origBytes,
                outputBytes: origBytes,
                originalSize: origSize,
                outputSize: CGSize(width: workingImg.width, height: workingImg.height),
                winningAlgorithm: "-",
                errorMessage: "已取消"
            )
        } catch {
            return BatchItemProcessReport(
                sourceURL: url,
                outputURL: nil,
                originalBytes: origBytes,
                outputBytes: origBytes,
                originalSize: origSize,
                outputSize: CGSize(width: workingImg.width, height: workingImg.height),
                winningAlgorithm: "-",
                errorMessage: error.localizedDescription
            )
        }
    }

    // MARK: - Per-Format Open-Source Encoder Implementations

    private static func encodeImageIOCandidate(
        cgImage: CGImage,
        utType: String,
        ext: String,
        quality: Double?,
        label: String
    ) -> CompressionCandidateResult? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, utType as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [:]
        if let q = quality {
            props[kCGImageDestinationLossyCompressionQuality] = q
        }
        CGImageDestinationAddImage(dest, cgImage, props.isEmpty ? nil : (props as CFDictionary))
        guard CGImageDestinationFinalize(dest) else { return nil }
        return CompressionCandidateResult(data: data as Data, fileExtension: ext, algorithmName: label)
    }

    private static func encodeJPEGCandidates(cgImage: CGImage, quality: Double) -> [CompressionCandidateResult] {
        var results: [CompressionCandidateResult] = []
        if let base = encodeImageIOCandidate(cgImage: cgImage, utType: UTType.jpeg.identifier, ext: "jpg", quality: quality, label: "ImageIO JPG") {
            results.append(base)
        }

        // Race against cjpeg (libjpeg-turbo / MozJPEG progressive + Huffman table optimization)
        if let cjpeg = findTool("cjpeg"), let ppm = makePPMData(from: cgImage) {
            let qInt = max(20, min(98, Int(round(quality * 100))))
            let tmp = FileManager.default.temporaryDirectory
            let tok = UUID().uuidString
            let inURL = tmp.appendingPathComponent("qf-in-\(tok).ppm")
            let outURL = tmp.appendingPathComponent("qf-out-\(tok).jpg")
            defer {
                try? FileManager.default.removeItem(at: inURL)
                try? FileManager.default.removeItem(at: outURL)
            }
            if (try? ppm.write(to: inURL)) != nil,
               runTool(cjpeg, arguments: ["-quality", "\(qInt)", "-optimize", "-progressive", "-outfile", outURL.path, inURL.path]),
               let data = try? Data(contentsOf: outURL), !data.isEmpty {
                results.append(CompressionCandidateResult(data: data, fileExtension: "jpg", algorithmName: "cjpeg (Progressive优化JPG)"))
            }
        }
        return results
    }

    private static func encodePNGCandidates(cgImage: CGImage, quality: Double, lossless: Bool) -> [CompressionCandidateResult] {
        var results: [CompressionCandidateResult] = []
        guard let baseline = encodeImageIOCandidate(cgImage: cgImage, utType: UTType.png.identifier, ext: "png", quality: nil, label: "ImageIO PNG") else {
            return results
        }
        results.append(baseline)

        let tmp = FileManager.default.temporaryDirectory
        let tok = UUID().uuidString
        let inURL = tmp.appendingPathComponent("qf-in-\(tok).png")
        defer { try? FileManager.default.removeItem(at: inURL) }
        guard (try? baseline.data.write(to: inURL)) != nil else { return results }

        // 1. Lossless oxipng (GitHub gold standard Rust PNG optimizer)
        if let oxipng = findTool("oxipng") {
            let oxiURL = tmp.appendingPathComponent("qf-oxi-\(tok).png")
            defer { try? FileManager.default.removeItem(at: oxiURL) }
            if runTool(oxipng, arguments: ["-o", "3", "--strip", "safe", "--quiet", "--out", oxiURL.path, inURL.path]),
               let data = try? Data(contentsOf: oxiURL), !data.isEmpty {
                results.append(CompressionCandidateResult(data: data, fileExtension: "png", algorithmName: "oxipng (Rust无损PNG)"))
            }
        }

        // 2. Lossy perceptual 256-color quantization (TinyPNG algorithm) when lossless == false
        if !lossless {
            if let pngquant = findTool("pngquant") {
                let pqURL = tmp.appendingPathComponent("qf-pq-\(tok).png")
                defer { try? FileManager.default.removeItem(at: pqURL) }
                let maxQ = max(45, min(98, Int(round(quality * 100))))
                let minQ = max(25, maxQ - 20)
                if runTool(pngquant, arguments: ["--quality=\(minQ)-\(maxQ)", "--speed", "3", "--strip", "--force", "--output", pqURL.path, inURL.path]) {
                    var label = "pngquant (TinyPNG量化算法)"
                    if let oxipng = findTool("oxipng") {
                        _ = runTool(oxipng, arguments: ["-o", "2", "--strip", "safe", "--quiet", pqURL.path])
                        label = "pngquant + oxipng"
                    }
                    if let data = try? Data(contentsOf: pqURL), !data.isEmpty {
                        results.append(CompressionCandidateResult(data: data, fileExtension: "png", algorithmName: label))
                    }
                }
            } else if let ffmpeg = findTool("ffmpeg") {
                // High-efficiency 256-color palette quantization with alpha preservation via FFmpeg!
                let ffURL = tmp.appendingPathComponent("qf-ffpal-\(tok).png")
                defer { try? FileManager.default.removeItem(at: ffURL) }
                let maxColors = max(64, min(256, Int(round(64 + quality * 192))))
                let filter = "[0:v]split[a][b];[a]palettegen=max_colors=\(maxColors):reserve_transparent=1:stats_mode=single[p];[b][p]paletteuse=dither=sierra2_4a"
                if runTool(ffmpeg, arguments: ["-y", "-loglevel", "error", "-i", inURL.path, "-filter_complex", filter, "-compression_level", "9", ffURL.path]),
                   let data = try? Data(contentsOf: ffURL), !data.isEmpty {
                    results.append(CompressionCandidateResult(data: data, fileExtension: "png", algorithmName: "FFmpeg 调色板量化PNG"))
                }
            }
        } else if findTool("oxipng") == nil, let ffmpeg = findTool("ffmpeg") {
            // Lossless max zlib compression via FFmpeg when oxipng is not installed
            let ffURL = tmp.appendingPathComponent("qf-ffloss-\(tok).png")
            defer { try? FileManager.default.removeItem(at: ffURL) }
            if runTool(ffmpeg, arguments: ["-y", "-loglevel", "error", "-i", inURL.path, "-compression_level", "9", ffURL.path]),
               let data = try? Data(contentsOf: ffURL), !data.isEmpty {
                results.append(CompressionCandidateResult(data: data, fileExtension: "png", algorithmName: "FFmpeg 高压缩率PNG"))
            }
        }

        return results
    }

    private static func encodeWebPCandidate(cgImage: CGImage, qualityInt: Int, lossless: Bool) -> CompressionCandidateResult? {
        guard let pngBase = encodeImageIOCandidate(cgImage: cgImage, utType: UTType.png.identifier, ext: "png", quality: nil, label: "PNG") else {
            return nil
        }
        let tmp = FileManager.default.temporaryDirectory
        let tok = UUID().uuidString
        let inURL = tmp.appendingPathComponent("qf-in-\(tok).png")
        let outURL = tmp.appendingPathComponent("qf-out-\(tok).webp")
        defer {
            try? FileManager.default.removeItem(at: inURL)
            try? FileManager.default.removeItem(at: outURL)
        }
        guard (try? pngBase.data.write(to: inURL)) != nil else { return nil }

        if let cwebp = findTool("cwebp") {
            var args = ["-quiet", "-mt"]
            if lossless {
                args.append(contentsOf: ["-lossless", "-z", "6"])
            } else {
                // Method 6 + auto-filter + sharp_yuv: Google libwebp's highest quality/size efficiency mode
                args.append(contentsOf: ["-m", "6", "-af", "-sharp_yuv", "-q", "\(qualityInt)"])
            }
            args.append(contentsOf: [inURL.path, "-o", outURL.path])
            if runTool(cwebp, arguments: args), let data = try? Data(contentsOf: outURL), !data.isEmpty {
                return CompressionCandidateResult(data: data, fileExtension: "webp", algorithmName: lossless ? "cwebp (无损WebP)" : "cwebp -m6 (WebP最优算法)")
            }
        }

        if let ffmpeg = findTool("ffmpeg") {
            var args = ["-y", "-loglevel", "error", "-i", inURL.path, "-c:v", "libwebp"]
            if lossless {
                args.append(contentsOf: ["-lossless", "1"])
            } else {
                args.append(contentsOf: ["-quality", "\(qualityInt)", "-compression_level", "6"])
            }
            args.append(outURL.path)
            if runTool(ffmpeg, arguments: args), let data = try? Data(contentsOf: outURL), !data.isEmpty {
                return CompressionCandidateResult(data: data, fileExtension: "webp", algorithmName: "FFmpeg libwebp")
            }
        }
        return nil
    }

    private static func encodeAVIFCandidate(cgImage: CGImage, qualityInt: Int, lossless: Bool) -> CompressionCandidateResult? {
        guard let avifenc = findTool("avifenc"),
              let pngBase = encodeImageIOCandidate(cgImage: cgImage, utType: UTType.png.identifier, ext: "png", quality: nil, label: "PNG") else {
            return nil
        }
        let tmp = FileManager.default.temporaryDirectory
        let tok = UUID().uuidString
        let inURL = tmp.appendingPathComponent("qf-in-\(tok).png")
        let outURL = tmp.appendingPathComponent("qf-out-\(tok).avif")
        defer {
            try? FileManager.default.removeItem(at: inURL)
            try? FileManager.default.removeItem(at: outURL)
        }
        guard (try? pngBase.data.write(to: inURL)) != nil else { return nil }

        // avifenc 1.x uses -q 0..100 and -s 6 (speed 6 balances fast batch encoding + superior AV1 compression)
        let avifQ = lossless ? 100 : max(25, min(92, qualityInt - 6))
        var args = ["-s", "6", "-j", "all", "-q", "\(avifQ)"]
        if lossless {
            args.append("--lossless")
        }
        args.append(contentsOf: [inURL.path, outURL.path])

        let (ok, stderrText) = runToolWithStderr(avifenc, arguments: args)
        if ok, let data = try? Data(contentsOf: outURL), !data.isEmpty {
            if lossless && stderrText.localizedCaseInsensitiveContains("warning") {
                return nil
            }
            return CompressionCandidateResult(data: data, fileExtension: "avif", algorithmName: lossless ? "avifenc (真无损AVIF)" : "avifenc (AV1超强压缩)")
        }
        return nil
    }

    // MARK: - Helpers

    private static func imageHasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            return true
        }
    }

    /// Converts a CGImage into a binary PPM (P6) buffer composited over white for `cjpeg`.
    private static func makePPMData(from image: CGImage) -> Data? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }

        let bytesPerRow = w * 4
        var rgba = [UInt8](repeating: 255, count: bytesPerRow * h)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let header = "P6\n\(w) \(h)\n255\n"
        var out = Data(capacity: header.utf8.count + w * h * 3)
        out.append(contentsOf: header.utf8)

        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        var dst = 0
        var src = 0
        let totalPixels = w * h
        for _ in 0..<totalPixels {
            rgb[dst] = rgba[src]
            rgb[dst + 1] = rgba[src + 1]
            rgb[dst + 2] = rgba[src + 2]
            dst += 3
            src += 4
        }
        out.append(contentsOf: rgb)
        return out
    }

    private static func findTool(_ name: String) -> String? {
        let paths = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        for p in paths where FileManager.default.isExecutableFile(atPath: p) {
            return p
        }
        return nil
    }

    private static func runTool(_ executable: String, arguments: [String], timeoutSeconds: TimeInterval = 45) -> Bool {
        runToolWithStderr(executable, arguments: arguments, timeoutSeconds: timeoutSeconds).ok
    }

    private static func runToolWithStderr(_ executable: String, arguments: [String], timeoutSeconds: TimeInterval = 45) -> (ok: Bool, stderr: String) {
        if Task.isCancelled { return (false, "") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = FileHandle.nullDevice

        final class DataBox: @unchecked Sendable { var data = Data() }
        let errBox = DataBox()
        let stderrGroup = DispatchGroup()
        let exitSem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSem.signal()
        }

        stderrGroup.enter()
        do {
            try process.run()
        } catch {
            stderrGroup.leave()
            return (false, "")
        }
        DispatchQueue.global(qos: .utility).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            stderrGroup.leave()
        }

        // Poll exit semaphore briefly so Task cancellation or timeout terminates hung encoder cleanly!
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while exitSem.wait(timeout: .now() + 0.15) == .timedOut {
            if Task.isCancelled || Date() >= deadline {
                if process.isRunning {
                    process.terminate()
                    _ = exitSem.wait(timeout: .now() + 1.0)
                    if process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                        _ = exitSem.wait(timeout: .now() + 0.5)
                    }
                }
                if stderrGroup.wait(timeout: .now() + 1.0) == .timedOut {
                    try? stderrPipe.fileHandleForReading.close()
                }
                return (false, "")
            }
        }
        if stderrGroup.wait(timeout: .now() + 2.0) == .timedOut {
            // Never read `errBox.data` concurrently while the background reader may still be writing,
            // and never accept an encoder output with incomplete diagnostics!
            try? stderrPipe.fileHandleForReading.close()
            return (false, "")
        }
        let errText = String(data: errBox.data, encoding: .utf8) ?? ""
        return (!Task.isCancelled && process.terminationStatus == 0, errText)
    }

    /// Overwrites an exact pre-verified inode directly via a pinned `O_RDWR | O_NOFOLLOW` descriptor (`fstat` -> `write` -> `ftruncate`),
    /// guaranteeing a newly swapped file at the same path can NEVER be clobbered.
    private static func overwriteVerifiedInodeInPlace(url: URL, expectedId: (dev: Int32, ino: UInt64), data: Data) -> Bool {
        let fd = open(url.path, O_RDWR | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_dev == expectedId.dev,
              st.st_ino == expectedId.ino else {
            return false
        }

        guard lseek(fd, 0, SEEK_SET) == 0 else { return false }
        let writtenOk: Bool = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return data.isEmpty }
            var totalWritten = 0
            while totalWritten < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: totalWritten), rawBuf.count - totalWritten)
                if n <= 0 {
                    if errno == EINTR { continue }
                    return false
                }
                totalWritten += n
            }
            return true
        }
        guard writtenOk, ftruncate(fd, off_t(data.count)) == 0 else { return false }
        _ = fsync(fd)
        return true
    }

    /// Unlinks `url` relative to its pinned parent directory FD ONLY if `fstatat` still matches `expectedId`.
    private static func unlinkIfInodeMatches(url: URL, expectedId: (dev: Int32, ino: UInt64)) -> String? {
        let dirPath = url.deletingLastPathComponent().path
        let fileName = url.lastPathComponent
        let dirFD = open(dirPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard dirFD >= 0 else { return "父目录无法校验" }
        defer { close(dirFD) }

        var st = stat()
        guard fstatat(dirFD, fileName, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
            return errno == ENOENT ? nil : "原文件无法校验"
        }
        guard st.st_dev == expectedId.dev && st.st_ino == expectedId.ino else {
            return "原文件在处理期间已发生变更"
        }
        guard unlinkat(dirFD, fileName, 0) == 0 else {
            return String(cString: strerror(errno))
        }
        return nil
    }
}
