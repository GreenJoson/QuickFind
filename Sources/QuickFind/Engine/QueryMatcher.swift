import Foundation

public enum FileTypeFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case filesOnly = "文件"
    case directoriesOnly = "文件夹"

    public var id: String { rawValue }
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
    enum TokenMatcher: Sendable {
        case substring(needle: String, caseSensitive: Bool, matchPath: Bool)
        case regex(NSRegularExpression, matchPath: Bool, requiredLowerLiterals: [String])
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
                clauses.append(Clause(matcher: .regex(regex, matchPath: matchPath, requiredLowerLiterals: literals), negated: negated))
            } else {
                let needle = options.caseSensitive ? token : lowerToken
                clauses.append(Clause(
                    matcher: .substring(needle: needle, caseSensitive: options.caseSensitive, matchPath: matchPath),
                    negated: negated
                ))
            }
        }

        return CompiledQuery(clauses: clauses, isEmpty: clauses.isEmpty)
    }

    /// Evaluate an entry; returns (score, highlightRangesInName) or nil if it does not match.
    public func match(entry: FileEntry, options: SearchOptions) -> (Int, [Range<String.Index>])? {
        switch options.typeFilter {
        case .all:
            break
        case .filesOnly:
            if entry.isDirectory { return nil }
        case .directoriesOnly:
            if !entry.isDirectory { return nil }
        }

        var score = 0
        var highlights: [Range<String.Index>] = []

        for clause in clauses {
            let result = evaluate(clause.matcher, entry: entry)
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

        // Shorter filenames & shallower paths rank slightly higher
        score -= min(entry.name.count, 120)
        if entry.isApplication {
            // Prioritize macOS Applications (.app) cleanly above regular files & folders for instant app launching!
            score += 50_000
            if entry.path.hasPrefix("/Applications/") || entry.path.hasPrefix("/System/Applications/") {
                score += 2_000
            }
        } else if entry.isDirectory {
            score += 15
        }
        return (score, mergeRanges(highlights))
    }

    private func evaluate(_ matcher: TokenMatcher, entry: FileEntry) -> (matched: Bool, score: Int, nameHighlightRange: Range<String.Index>?) {
        switch matcher {
        case .directoryOnly:
            return (entry.isDirectory, 50, nil)
        case .fileOnly:
            return (!entry.isDirectory, 50, nil)
        case .extensions(let exts):
            return (!entry.isDirectory && exts.contains(entry.fileExtension), 120, nil)
        case .substring(let needle, let caseSensitive, let matchPath):
            let target: String
            if matchPath {
                target = caseSensitive ? entry.path : entry.lowerPath
            } else {
                target = caseSensitive ? entry.name : entry.lowerName
            }
            if let range = target.range(of: needle) {
                var tokenScore = 100
                if !matchPath {
                    let appStemMatch = entry.isApplication && !caseSensitive && target == (needle + ".app")
                    if target == needle || appStemMatch {
                        tokenScore += 1000
                    } else if range.lowerBound == target.startIndex {
                        tokenScore += 450
                    } else {
                        let offset = target.distance(from: target.startIndex, to: range.lowerBound)
                        tokenScore += max(0, 120 - offset * 4)
                    }
                }
                let nameRange: Range<String.Index>? = matchPath ? nil : mapRange(range, from: target, to: entry.name)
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
                for lit in requiredLowerLiterals where !lowerHaystack.contains(lit) {
                    return (false, 0, nil)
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
            let highlight = (!matchPath) ? Range(first.range, in: entry.name) : nil
            return (true, tokenScore, highlight)
        }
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
