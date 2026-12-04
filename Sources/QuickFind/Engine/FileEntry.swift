import Foundation

public struct FileEntry: Identifiable, Hashable, Sendable {
    public let path: String
    public let name: String
    public let lowerName: String
    public let lowerPath: String
    public let lowerAlias: String
    public let parentPath: String
    public let isDirectory: Bool
    public let size: Int64
    public let modifiedAt: TimeInterval

    public var id: String { path }
    public var isApplication: Bool { isDirectory && lowerName.hasSuffix(".app") }

    public init(
        path: String,
        name: String,
        parentPath: String,
        isDirectory: Bool,
        size: Int64,
        modifiedAt: TimeInterval,
        aliasName: String? = nil
    ) {
        self.path = path
        let normalizedName = Self.normalizeConfusableHyphens(name.precomposedStringWithCanonicalMapping)
        self.name = name.precomposedStringWithCanonicalMapping
        self.lowerName = normalizedName.lowercased()
        self.lowerPath = Self.normalizeConfusableHyphens(path.precomposedStringWithCanonicalMapping).lowercased()
        if let alias = aliasName?.precomposedStringWithCanonicalMapping, !alias.isEmpty {
            self.lowerAlias = Self.normalizeConfusableHyphens(alias).lowercased()
        } else {
            self.lowerAlias = ""
        }
        self.parentPath = parentPath
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
    }

    /// Normalizes LLM/typographic dashes (U+2010..U+2014, U+2212) to ASCII '-' so pasted filenames always match.
    public static func normalizeConfusableHyphens(_ text: String) -> String {
        guard text.utf8.count != text.count else { return text }
        var changed = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2212, 0xFE63, 0xFF0D:
                changed = true
            default:
                break
            }
            if changed { break }
        }
        guard changed else { return text }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2212, 0xFE63, 0xFF0D:
                out.append("-")
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }

    public var fileExtension: String {
        if isDirectory { return "" }
        guard let dot = lowerName.lastIndex(of: "."), dot != lowerName.startIndex else {
            return ""
        }
        return String(lowerName[lowerName.index(after: dot)...])
    }

    public func displayParent(homePath: String) -> String {
        if parentPath == homePath {
            return "~"
        }
        if parentPath.hasPrefix(homePath + "/") {
            return "~" + parentPath.dropFirst(homePath.count)
        }
        return parentPath
    }

    public var formattedSize: String {
        if isApplication { return "应用程序" }
        if isDirectory { return "文件夹" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    public var formattedDate: String {
        guard modifiedAt > 0 else { return "" }
        let date = Date(timeIntervalSince1970: modifiedAt)
        return FileEntryDateFormatter.shared.string(from: date)
    }
}

private enum FileEntryDateFormatter {
    static let shared: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy/MM/dd HH:mm"
        return df
    }()
}

public struct SearchMatch: Identifiable, Sendable {
    public let entry: FileEntry
    public let score: Int
    public let highlightRanges: [Range<String.Index>]

    public var id: String { entry.path }

    public init(entry: FileEntry, score: Int, highlightRanges: [Range<String.Index>] = []) {
        self.entry = entry
        self.score = score
        self.highlightRanges = highlightRanges
    }
}

public struct SearchOutcome: Sendable {
    public let matches: [SearchMatch]
    public let totalMatches: Int
    public let elapsedMs: Double
    public let errorMessage: String?
    public let noticeMessage: String?

    public init(
        matches: [SearchMatch],
        totalMatches: Int,
        elapsedMs: Double,
        errorMessage: String? = nil,
        noticeMessage: String? = nil
    ) {
        self.matches = matches
        self.totalMatches = totalMatches
        self.elapsedMs = elapsedMs
        self.errorMessage = errorMessage
        self.noticeMessage = noticeMessage
    }

    public static let empty = SearchOutcome(matches: [], totalMatches: 0, elapsedMs: 0, errorMessage: nil, noticeMessage: nil)
}
