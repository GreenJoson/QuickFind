import AppKit
import Foundation
import UniformTypeIdentifiers

public enum AssociableImageFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case jpg
    case webp
    case psd
    case heic
    case gif
    case bmp
    case tiff
    case svg
    case avif
    case ico

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .png: return "PNG (.png)"
        case .jpg: return "JPEG (.jpg / .jpeg)"
        case .webp: return "WebP (.webp)"
        case .psd: return "Photoshop (.psd)"
        case .heic: return "HEIC (.heic / .heif)"
        case .gif: return "GIF (.gif)"
        case .bmp: return "BMP (.bmp)"
        case .tiff: return "TIFF (.tif / .tiff)"
        case .svg: return "SVG (.svg)"
        case .avif: return "AVIF (.avif)"
        case .ico: return "ICO (.ico)"
        }
    }

    public var utTypeIdentifier: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpg: return UTType.jpeg.identifier
        case .webp: return "org.webmproject.webp"
        case .psd: return "com.adobe.photoshop-image"
        case .heic: return UTType.heic.identifier
        case .gif: return UTType.gif.identifier
        case .bmp: return UTType.bmp.identifier
        case .tiff: return UTType.tiff.identifier
        case .svg: return UTType.svg.identifier
        case .avif: return "public.avif"
        case .ico: return UTType.ico.identifier
        }
    }

    public var utType: UTType? {
        UTType(utTypeIdentifier) ?? UTType(filenameExtension: rawValue)
    }

    public var isCommonPhotoFormat: Bool {
        switch self {
        case .png, .jpg, .webp, .heic, .gif, .bmp, .tiff, .avif:
            return true
        case .psd, .svg, .ico:
            return false
        }
    }
}

public struct FormatAssociationStatus: Identifiable, Sendable {
    public let format: AssociableImageFormat
    public let currentAppName: String
    public let isQuickFindDefault: Bool

    public var id: String { format.id }
}

@MainActor
public enum ImageFileAssociationService {

    public static var quickFindAppURL: URL {
        let installed = URL(fileURLWithPath: "/Applications/QuickFind.app")
        if Bundle.main.bundleURL.pathExtension.lowercased() == "app" {
            return Bundle.main.bundleURL
        }
        if FileManager.default.fileExists(atPath: installed.path) {
            return installed
        }
        return Bundle.main.bundleURL
    }

    public static func inspectAll() -> [FormatAssociationStatus] {
        let myBundleId = Bundle.main.bundleIdentifier ?? "app.quickfind.macos"
        return AssociableImageFormat.allCases.map { fmt in
            guard let ut = fmt.utType,
                  let appURL = NSWorkspace.shared.urlForApplication(toOpen: ut) else {
                return FormatAssociationStatus(format: fmt, currentAppName: "未设置", isQuickFindDefault: false)
            }
            let appName = appURL.deletingPathExtension().lastPathComponent
            let bundleId = Bundle(url: appURL)?.bundleIdentifier ?? ""
            let isMine = bundleId == myBundleId || appName == "QuickFind"
            return FormatAssociationStatus(format: fmt, currentAppName: appName, isQuickFindDefault: isMine)
        }
    }

    public static func associateWithQuickFind(
        formats: [AssociableImageFormat]
    ) async -> (succeeded: [AssociableImageFormat], failed: [(AssociableImageFormat, String)]) {
        let appURL = quickFindAppURL
        var ok: [AssociableImageFormat] = []
        var errs: [(AssociableImageFormat, String)] = []

        for fmt in formats {
            guard let ut = fmt.utType else {
                errs.append((fmt, "系统未识别该 UTType"))
                continue
            }
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: ut)
                ok.append(fmt)
            } catch {
                errs.append((fmt, error.localizedDescription))
            }
        }
        return (ok, errs)
    }

    public static func restoreApplePreview(formats: [AssociableImageFormat]) async -> Int {
        let previewURL = URL(fileURLWithPath: "/System/Applications/Preview.app")
        guard FileManager.default.fileExists(atPath: previewURL.path) else { return 0 }
        var restored = 0
        for fmt in formats {
            guard let ut = fmt.utType else { continue }
            if (try? await NSWorkspace.shared.setDefaultApplication(at: previewURL, toOpen: ut)) != nil {
                restored += 1
            }
        }
        return restored
    }
}
