import Foundation

public struct FileEntry: Identifiable, Hashable, Sendable {
    public let path: String
    public let name: String
    public let lowerName: String
    public let lowerPath: String
    // 普通文件无需为稀疏的应用别名或自定义父目录保留两份字符串。
    private final class Details: Hashable, Sendable {
        let alias: String
        let parent: String?

        init(alias: String, parent: String?) {
            self.alias = alias
            self.parent = parent
        }

        static func == (lhs: Details, rhs: Details) -> Bool {
            lhs.alias == rhs.alias && lhs.parent == rhs.parent
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(alias)
            hasher.combine(parent)
        }
    }
    private let details: Details?
    public var lowerAlias: String { details?.alias ?? "" }
    // 父目录只在展示结果时使用，避免缓存恢复时为每条记录再分配一份路径。
    public var parentPath: String {
        details?.parent ?? (path == "/" ? "/" : (path as NSString).deletingLastPathComponent)
    }
    let asciiName: Bool
    let asciiPath: Bool
    let basicPath: Bool
    public let isDirectory: Bool
    // 利用原布局中 Int64 前的对齐空间。全 1 表示不能排除，交给完整匹配器。
    let namePairMask: UInt32
    public let size: Int64
    public let modifiedAt: TimeInterval

    public var id: String { path }
    public var isApplication: Bool { isDirectory && lowerName.hasSuffix(".app") }

    public init(
        path: String,
        name: String,
        parentPath: String? = nil,
        isDirectory: Bool,
        size: Int64,
        modifiedAt: TimeInterval,
        aliasName: String? = nil
    ) {
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
        let asciiName = name.utf8.allSatisfy { $0 < 128 }
        let asciiPath = path.utf8.allSatisfy { $0 < 128 }
        self.asciiName = asciiName
        self.asciiPath = asciiPath
        self.basicPath = asciiPath || Self.isBasicLiteral(path)
        self.name = asciiName ? name : name.precomposedStringWithCanonicalMapping
        self.lowerName = Self.fold(self.name, ascii: asciiName)
        self.lowerPath = Self.fold(path, ascii: asciiPath)
        let alias = aliasName.map { Self.normalizeConfusableHyphens($0.precomposedStringWithCanonicalMapping).lowercased() } ?? ""
        let simpleName = asciiName || Self.isBasicLiteral(self.name)
        namePairMask = simpleName && alias.isEmpty ? Self.pairMask(lowerName) : .max
        let parent = parentPath.flatMap { $0 == (path as NSString).deletingLastPathComponent ? nil : $0 }
        details = alias.isEmpty && parent == nil ? nil : Details(alias: alias, parent: parent)
    }

    // ASCII 和基本汉字在规范化后可以按字节排除。组合字符等其他情况保留原匹配语义。
    static func isBasicLiteral(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.value < 128 || (0x4E00...0x9FFF).contains($0.value) }
    }

    var rankingNameLength: Int {
        asciiName && namePairMask != .max ? name.utf8.count : name.count
    }

    // 连续字节对映射到 32 位。碰撞只会多做一次精确检查，不会丢弃真匹配。
    static func pairMask(_ text: String) -> UInt32 {
        var mask: UInt32 = 0
        var previous: UInt32 = 0
        var first = true
        for byte in text.utf8 {
            // Swift 将 CRLF 视为一个字符，不能用字节偏移计分。
            if byte == 13 { return .max }
            if !first {
                let pair = (previous << 8) | UInt32(byte)
                mask |= 1 &<< ((pair &* 0x9E3779B1) >> 27)
            }
            previous = UInt32(byte)
            first = false
        }
        return mask
    }

    // 保留完整路径搜索的热数据。已经规范化的小写字符串直接共享原始缓冲区。
    private static func fold(_ value: String, ascii: Bool) -> String {
        if ascii {
            return value.utf8.contains(where: { (65...90).contains($0) }) ? value.lowercased() : value
        }
        let folded = normalizeConfusableHyphens(value.precomposedStringWithCanonicalMapping).lowercased()
        return folded.utf8.elementsEqual(value.utf8) ? value : folded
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
        let parentPath = self.parentPath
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
