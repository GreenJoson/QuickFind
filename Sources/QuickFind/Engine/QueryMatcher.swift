import Foundation

public enum FileTypeFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case filesOnly = "文件"
    case directoriesOnly = "文件夹"

    public var id: String { rawValue }

    fileprivate func accepts(_ entry: FileEntry) -> Bool {
        switch self {
        case .all: return true
        case .filesOnly: return !entry.isDirectory
        case .directoriesOnly: return entry.isDirectory
        }
    }
}

public struct SearchOptions: Sendable, Equatable {
    public var regexMode: Bool
    public var caseSensitive: Bool
    public var matchFullPath: Bool
    public var typeFilter: FileTypeFilter

    public init(
        regexMode: Bool = false,
        caseSensitive: Bool = false,
        matchFullPath: Bool = false,
        typeFilter: FileTypeFilter = .all
    ) {
        self.regexMode = regexMode
        self.caseSensitive = caseSensitive
        self.matchFullPath = matchFullPath
        self.typeFilter = typeFilter
    }
}

public struct CompiledQuery: Sendable {
    // 编译时决定哪些字面量可安全地做 ASCII 快速排除。
    enum LiteralFilter: Sendable {
        case bytes, requiresUnicode, standard

        init(_ value: String) {
            if !value.isEmpty && value.utf8.allSatisfy({ $0 < 128 }) {
                self = .bytes
            } else if value.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
                self = .requiresUnicode
            } else {
                self = .standard
            }
        }
    }

    enum TokenMatcher: Sendable {
        case substring(needle: String, caseSensitive: Bool, matchPath: Bool, filter: LiteralFilter)
        case regex(NSRegularExpression, matchPath: Bool, requiredLowerLiterals: [(String, LiteralFilter)])
        case extensions(Set<String>)
        case directoryOnly
        case fileOnly
    }

    struct Clause: Sendable {
        let matcher: TokenMatcher
        let negated: Bool
    }

    let clauses: [Clause]
    public let isEmpty: Bool

    public static func compile(rawQuery: String, options: SearchOptions) throws -> CompiledQuery {
        let trimmed = FileEntry.normalizeConfusableHyphens(rawQuery.precomposedStringWithCanonicalMapping)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return CompiledQuery(clauses: [], isEmpty: true)
        }

        // In explicit regex mode, compile the entire raw query as one regex
        if options.regexMode {
            let regexOpts: NSRegularExpression.Options = options.caseSensitive ? [] : [.caseInsensitive]
            let regex = try NSRegularExpression(pattern: trimmed, options: regexOpts)
            return CompiledQuery(
                clauses: [Clause(matcher: .regex(regex, matchPath: options.matchFullPath, requiredLowerLiterals: []), negated: false)],
                isEmpty: false
            )
        }

        let tokens = tokenize(trimmed)
        var clauses: [Clause] = []
        clauses.reserveCapacity(tokens.count)

        for var token in tokens {
            guard !token.isEmpty else { continue }

            var negated = false
            if token.hasPrefix("!"), token.count > 1 {
                negated = true
                token.removeFirst()
            }

            let lowerToken = token.lowercased()

            // Built-in prefixes
            if lowerToken == "dir:" || lowerToken == "folder:" || lowerToken == "is:dir" {
                clauses.append(Clause(matcher: .directoryOnly, negated: negated))
                continue
            }
            if lowerToken == "file:" || lowerToken == "is:file" {
                clauses.append(Clause(matcher: .fileOnly, negated: negated))
                continue
            }
            if lowerToken.hasPrefix("ext:"), token.count > 4 {
                let rawExts = String(lowerToken.dropFirst(4))
                let exts = Set(
                    rawExts
                        .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "|" })
                        .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
                        .filter { !$0.isEmpty }
                )
                if !exts.isEmpty {
                    clauses.append(Clause(matcher: .extensions(exts), negated: negated))
                    continue
                }
            }
            if lowerToken.hasPrefix("re:"), token.count > 3 {
                let pattern = String(token.dropFirst(3))
                let regexOpts: NSRegularExpression.Options = options.caseSensitive ? [] : [.caseInsensitive]
                let regex = try NSRegularExpression(pattern: pattern, options: regexOpts)
                clauses.append(Clause(matcher: .regex(regex, matchPath: options.matchFullPath, requiredLowerLiterals: []), negated: negated))
                continue
            }

            let matchPath = options.matchFullPath || token.contains("/")
            let regexOpts: NSRegularExpression.Options = options.caseSensitive ? [] : [.caseInsensitive]

            if looksLikeRegex(token) {
                let regex = try NSRegularExpression(pattern: token, options: regexOpts)
                clauses.append(Clause(matcher: .regex(regex, matchPath: matchPath, requiredLowerLiterals: []), negated: negated))
            } else if token.contains("*") || token.contains("?") {
                let pattern = globToRegexPattern(token, matchPath: matchPath)
                let regex = try NSRegularExpression(pattern: pattern, options: regexOpts)
                let literals = token
                    .lowercased()
                    .split(whereSeparator: { $0 == "*" || $0 == "?" })
                    .map(String.init)
                    .filter { !$0.isEmpty }
                clauses.append(Clause(matcher: .regex(regex, matchPath: matchPath, requiredLowerLiterals: literals.map { ($0, LiteralFilter($0)) }), negated: negated))
            } else {
                let needle = options.caseSensitive ? token : lowerToken
                clauses.append(Clause(
                    matcher: .substring(needle: needle, caseSensitive: options.caseSensitive, matchPath: matchPath, filter: LiteralFilter(needle)),
                    negated: negated
                ))
            }
        }

        return CompiledQuery(clauses: clauses, isEmpty: clauses.isEmpty)
    }

    // 单个正向文件名词可直接在 ASCII 中定位并计分。其他条件和高亮仍走完整匹配。
    struct NameLiteral {
        let needle: String
        let requiredPairs: UInt32
        let caseSensitive: Bool
        let requiresUnicode: Bool
    }

    var nameLiteral: NameLiteral? {
        guard clauses.count == 1, !clauses[0].negated,
              case let .substring(needle, sensitive, false, filter) = clauses[0].matcher,
              FileEntry.isBasicLiteral(needle) else { return nil }
        return NameLiteral(needle: needle, requiredPairs: FileEntry.pairMask(needle.lowercased()),
                           caseSensitive: sensitive, requiresUnicode: filter == .requiresUnicode)
    }

    @inline(__always)
    func searchScore(entry: FileEntry, options: SearchOptions, literal: NameLiteral?) -> Int? {
        guard let literal, entry.namePairMask != .max else {
            return match(entry: entry, options: options, highlightsEnabled: false)?.0
        }
        guard !(literal.requiresUnicode && entry.asciiName), options.typeFilter.accepts(entry) else { return nil }
        let target = literal.caseSensitive ? entry.name : entry.lowerName
        let needle = literal.needle
        let offset = Self.byteOffset(target, needle)
        if offset == -1 { return nil }
        // 汉字的字节偏移与字符偏移不同，只用字节排除，命中后按原规则计分。
        guard entry.asciiName, let offset else {
            return match(entry: entry, options: options, highlightsEnabled: false)?.0
        }
        let score = Self.nameScore(target, needle, caseSensitive: literal.caseSensitive, entry: entry, offset: offset)
        return Self.rankedScore(score, entry: entry, nameLength: target.utf8.count)
    }

    /// Evaluate an entry; returns (score, highlightRangesInName) or nil if it does not match.
    public func match(entry: FileEntry, options: SearchOptions, highlightsEnabled: Bool = true) -> (Int, [Range<String.Index>])? {
        guard options.typeFilter.accepts(entry) else { return nil }

        var score = 0
        var highlights: [Range<String.Index>] = []

        for clause in clauses {
            let result = evaluate(clause.matcher, entry: entry, highlightsEnabled: highlightsEnabled)
            if clause.negated {
                if result.matched { return nil }
            } else {
                if !result.matched { return nil }
                score += result.score
                if let range = result.nameHighlightRange {
                    highlights.append(range)
                }
            }
        }

        return (Self.rankedScore(score, entry: entry, nameLength: entry.name.count),
                highlightsEnabled ? mergeRanges(highlights) : [])
    }

    private static func rankedScore(_ base: Int, entry: FileEntry, nameLength: Int) -> Int {
        var score = base - min(nameLength, 120)
        if entry.isApplication {
            // Prioritize macOS Applications (.app) cleanly above regular files & folders for instant app launching!
            score += 50_000
            if entry.path.hasPrefix("/Applications/") || entry.path.hasPrefix("/System/Applications/") {
                score += 2_000
            }
        } else if entry.isDirectory {
            score += 15
        }
        return score
    }

    private static func nameScore(_ target: String, _ needle: String, caseSensitive: Bool,
                                  entry: FileEntry, offset: Int) -> Int {
        if target == needle || (entry.isApplication && !caseSensitive && target == needle + ".app") {
            return 1100
        }
        if offset == 0 { return 550 }
        return 100 + max(0, 120 - offset * 4)
    }

    private func evaluate(_ matcher: TokenMatcher, entry: FileEntry, highlightsEnabled: Bool) -> (matched: Bool, score: Int, nameHighlightRange: Range<String.Index>?) {
        switch matcher {
        case .directoryOnly:
            return (entry.isDirectory, 50, nil)
        case .fileOnly:
            return (!entry.isDirectory, 50, nil)
        case .extensions(let exts):
            return (!entry.isDirectory && exts.contains(entry.fileExtension), 120, nil)
        case .substring(let needle, let caseSensitive, let matchPath, let filter):
            let target: String
            if matchPath {
                target = caseSensitive ? entry.path : entry.lowerPath
            } else {
                target = caseSensitive ? entry.name : entry.lowerName
            }
            // 路径匹配没有位置加分或文件名高亮，字节命中后无需再扫描一次。
            if matchPath, entry.basicPath, filter == .bytes, let offset = Self.byteOffset(target, needle) {
                return offset < 0 ? (false, 0, nil) : (true, 100, nil)
            }
            // 别名可能含中文，即便应用文件名是 ASCII 也要完整匹配。
            if matchPath ? entry.asciiPath : (entry.asciiName && entry.lowerAlias.isEmpty) {
                switch filter {
                case .requiresUnicode: return (false, 0, nil)
                case .bytes where Self.byteOffset(target, needle) == -1: return (false, 0, nil)
                default: break
                }
            }
            if let range = target.range(of: needle) {
                var tokenScore = 100
                if !matchPath {
                    let offset = target.distance(from: target.startIndex, to: range.lowerBound)
                    tokenScore = Self.nameScore(target, needle, caseSensitive: caseSensitive, entry: entry, offset: offset)
                }
                let nameRange: Range<String.Index>? = matchPath || !highlightsEnabled ? nil : mapRange(range, from: target, to: entry.name)
                return (true, tokenScore, nameRange)
            }
            // Also match localized macOS Application display name (e.g. "微信" -> WeChat.app, "终端" -> Terminal.app)
            if !matchPath && !entry.lowerAlias.isEmpty {
                let aliasNeedle = caseSensitive ? needle.lowercased() : needle
                if let aliasRange = entry.lowerAlias.range(of: aliasNeedle) {
                    var tokenScore = 100
                    if entry.lowerAlias == aliasNeedle {
                        tokenScore += 1000
                    } else if aliasRange.lowerBound == entry.lowerAlias.startIndex {
                        tokenScore += 450
                    }
                    return (true, tokenScore, nil)
                }
            }
            return (false, 0, nil)

        case .regex(let regex, let matchPath, let requiredLowerLiterals):
            if !requiredLowerLiterals.isEmpty {
                let lowerHaystack = matchPath ? entry.lowerPath : entry.lowerName
                let ascii = matchPath ? entry.asciiPath : entry.asciiName
                for (literal, filter) in requiredLowerLiterals {
                    switch filter {
                    case .requiresUnicode where ascii: return (false, 0, nil)
                    case .bytes where ascii:
                        guard Self.byteOffset(lowerHaystack, literal) != -1 else { return (false, 0, nil) }
                    default:
                        guard lowerHaystack.contains(literal) else { return (false, 0, nil) }
                    }
                }
            }
            let target = matchPath ? entry.path : entry.name
            let nsRange = NSRange(target.startIndex..<target.endIndex, in: target)
            guard let first = regex.firstMatch(in: target, options: [], range: nsRange) else {
                return (false, 0, nil)
            }
            var tokenScore = 200
            if first.range.location == 0 {
                tokenScore += 350
            }
            if first.range.length == nsRange.length {
                tokenScore += 600
            }
            let highlight = (highlightsEnabled && !matchPath) ? Range(first.range, in: entry.name) : nil
            return (true, tokenScore, highlight)
        }
    }

    // -1 表示确定未命中，nil 表示没有连续存储，需要回退到字符串匹配。
    @inline(__always)
    private static func byteOffset(_ text: String, _ needle: String) -> Int? {
        guard text.utf8.count >= needle.utf8.count else { return -1 }
        return text.utf8.withContiguousStorageIfAvailable { bytes in
            needle.utf8.withContiguousStorageIfAvailable { pattern -> Int in
                guard let hit = memmem(bytes.baseAddress!, bytes.count, pattern.baseAddress!, pattern.count) else { return -1 }
                return UnsafeRawPointer(bytes.baseAddress!).distance(to: hit)
            }
        } ?? nil
    }

    private func mapRange(_ range: Range<String.Index>, from source: String, to target: String) -> Range<String.Index>? {
        let startOffset = source.distance(from: source.startIndex, to: range.lowerBound)
        let length = source.distance(from: range.lowerBound, to: range.upperBound)
        guard startOffset >= 0,
              startOffset + length <= target.count else {
            return nil
        }
        let start = target.index(target.startIndex, offsetBy: startOffset)
        let end = target.index(start, offsetBy: length)
        return start..<end
    }

    private func mergeRanges(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        guard ranges.count > 1 else { return ranges }
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = [sorted[0]]
        for r in sorted.dropFirst() {
            let last = merged[merged.count - 1]
            if r.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                merged.append(r)
            }
        }
        return merged
    }

    /// Detect regex intent so users can type `^foo`, `\.txt$`, `foo|bar`, `[0-9]+`, `\d+` without toggling anything.
    static func looksLikeRegex(_ token: String) -> Bool {
        if token.hasPrefix("^") || token.hasSuffix("$") {
            return true
        }
        if token.contains("|") {
            return true
        }
        if token.contains("\\d") || token.contains("\\w") || token.contains("\\s")
            || token.contains("\\.") || token.contains("\\b") {
            return true
        }
        if token.contains(".*") || token.contains(".+") {
            return true
        }
        if (token.contains("[") && token.contains("]")) || (token.contains("(") && token.contains(")")) {
            return true
        }
        if token.contains("{") && token.contains("}") {
            return true
        }
        return false
    }

    /// Convert glob wildcard pattern (`*.txt`, `demo*.apk`, `xx?.log`) to a regex pattern.
    /// Does not force `^` at start so `test*.apk` also matches `DemoApp-test-1.apk` (prefix matches still rank highest).
    static func globToRegexPattern(_ glob: String, matchPath: Bool) -> String {
        var result = ""
        for ch in glob {
            switch ch {
            case "*":
                result.append(".*")
            case "?":
                result.append(".")
            case ".", "+", "(", ")", "[", "]", "{", "}", "^", "$", "|", "\\":
                result.append("\\")
                result.append(ch)
            default:
                result.append(ch)
            }
        }
        if !matchPath && !glob.hasSuffix("*") {
            result.append("$")
        }
        return result
    }

    /// Split query into tokens, respecting double-quoted phrases.
    static func tokenize(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false

        for ch in input {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}
