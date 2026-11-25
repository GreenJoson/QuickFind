import Foundation

public struct DiskSpaceInfo: Sendable {
    public let totalBytes: Int64
    public let availableBytes: Int64
    public let rawFreeBytes: Int64

    public var usedBytes: Int64 {
        max(0, totalBytes - availableBytes)
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public static func current() -> DiskSpaceInfo {
        let homeURL = URL(fileURLWithPath: NSHomeDirectory())
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        if let values = try? homeURL.resourceValues(forKeys: keys) {
            let total = Int64(values.volumeTotalCapacity ?? 0)
            let importantAvail = values.volumeAvailableCapacityForImportantUsage ?? 0
            let rawAvail = Int64(values.volumeAvailableCapacity ?? 0)
            let avail = importantAvail > 0 ? importantAvail : rawAvail
            return DiskSpaceInfo(totalBytes: total, availableBytes: avail, rawFreeBytes: rawAvail)
        }
        return DiskSpaceInfo(totalBytes: 0, availableBytes: 0, rawFreeBytes: 0)
    }
}

public enum CleanCategory: String, CaseIterable, Identifiable, Sendable {
    case all = "全部类别"
    case aiTools = "AI 与编辑器"
    case devTools = "开发与编译缓存"
    case dailyApps = "日常办公/社交/影音"
    case systemJunk = "系统缓存与废纸篓"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .aiTools: return "sparkles"
        case .devTools: return "hammer"
        case .dailyApps: return "app.badge.checkmark"
        case .systemJunk: return "trash"
        }
    }
}

public enum CleanSafetyLevel: String, Sendable {
    case safeCache = "安全纯缓存"
    case reviewRecommended = "按需确认"
}

public struct CleanRuleItem: Identifiable, Sendable {
    public let id: String
    public let category: CleanCategory
    public let title: String
    public let subtitle: String
    public let safety: CleanSafetyLevel
    public let iconSymbol: String
    public let matchedPaths: [String]
    public let sizeBytes: Int64
    public let recreateEmptyDirs: Bool
    public var isSelected: Bool

    public init(
        id: String,
        category: CleanCategory,
        title: String,
        subtitle: String,
        safety: CleanSafetyLevel,
        iconSymbol: String,
        matchedPaths: [String],
        sizeBytes: Int64,
        recreateEmptyDirs: Bool = false,
        isSelected: Bool
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.safety = safety
        self.iconSymbol = iconSymbol
        self.matchedPaths = matchedPaths
        self.sizeBytes = sizeBytes
        self.recreateEmptyDirs = recreateEmptyDirs
        self.isSelected = isSelected
    }
}

public struct AppResidualItem: Identifiable, Sendable {
    public var id: String { path }
    public let path: String
    public let kindLabel: String
    public let sizeBytes: Int64
    public let isAppBundle: Bool
    public var isSelected: Bool

    public init(
        path: String,
        kindLabel: String,
        sizeBytes: Int64,
        isAppBundle: Bool,
        isSelected: Bool = true
    ) {
        self.path = path
        self.kindLabel = kindLabel
        self.sizeBytes = sizeBytes
        self.isAppBundle = isAppBundle
        self.isSelected = isSelected
    }
}

public struct InstalledAppInfo: Identifiable, Sendable {
    public var id: String { appPath }
    public let name: String
    public let bundleId: String
    public let version: String
    public let appPath: String
    public let appSizeBytes: Int64
    public var residuals: [AppResidualItem]

    public var totalSizeBytes: Int64 {
        residuals.reduce(0) { $0 + $1.sizeBytes }
    }

    public var selectedSizeBytes: Int64 {
        residuals.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }
}

public struct OrphanResidualGroup: Identifiable, Sendable {
    public var id: String { bundleId }
    public let bundleId: String
    public var items: [AppResidualItem]
    public var isSelected: Bool

    public var totalSizeBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }
}

public enum LargeFileCategory: String, CaseIterable, Identifiable, Sendable {
    case all = "全部类型"
    case installers = "安装包 (.dmg/.pkg/.apk/.iso)"
    case archives = "压缩包 (.zip/.tar/.7z/.rar)"
    case videos = "视频影音 (.mp4/.mov/.mkv)"
    case dumpsAndDB = "开发转储/数据库 (.hprof/.sqlite)"
    case other = "其他大文件"

    public var id: String { rawValue }

    public static func classify(filename: String) -> LargeFileCategory {
        let lower = filename.lowercased()
        let ext = (lower as NSString).pathExtension
        switch ext {
        case "dmg", "pkg", "apk", "ipa", "iso", "ipsw":
            return .installers
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst":
            return .archives
        case "mp4", "mov", "mkv", "avi", "webm", "flv", "m4v", "wav", "flac":
            return .videos
        case "hprof", "core", "sqlite", "sqlite3", "db", "dump", "bak":
            return .dumpsAndDB
        default:
            return .other
        }
    }
}

public struct LargeFileItem: Identifiable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let parentPath: String
    public let sizeBytes: Int64
    public let modifiedAt: TimeInterval
    public let category: LargeFileCategory
    public var isSelected: Bool

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

public enum CleanerByteFormatter {
    public static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
