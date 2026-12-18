import Darwin
import Foundation

public struct DirectPathResolution: Sendable {
    public let matches: [SearchMatch]
    public let noticeMessage: String?

    public init(matches: [SearchMatch], noticeMessage: String? = nil) {
        self.matches = matches
        self.noticeMessage = noticeMessage
    }
}

/// Resolves direct filesystem paths (`/private/tmp/...`, `/tmp/...`, `~/...`, `file:///...`)
/// directly on disk in <1 ms — even for directories outside QuickFind's indexed roots!
public enum DirectPathResolver {

    public static func isDirectPathQuery(_ rawQuery: String) -> Bool {
        extractRawPathCandidate(from: rawQuery) != nil
    }

    public static func resolve(
        rawQuery: String,
        options: SearchOptions,
        limit: Int = 250,
        isCancelled: () -> Bool = { false }
    ) -> DirectPathResolution? {
        guard let candidate = extractRawPathCandidate(from: rawQuery) else {
            return nil
        }

        let hasTrailingSlash = candidate.count > 1 && candidate.hasSuffix("/")
        let candidateVariants = buildCandidateVariants(candidate)

        // 1. Check if any variant points to an exact existing file or directory on disk
        for variant in candidateVariants {
            if let entry = statEntry(atPath: variant) {
                var results: [SearchMatch] = []
                let nameRange = entry.name.startIndex..<entry.name.endIndex

                if matchesTypeFilter(entry: entry, filter: options.typeFilter) {
                    results.append(SearchMatch(entry: entry, score: 1_000_000, highlightRanges: [nameRange]))
                }

                if entry.isDirectory {
                    let children = listDirectory(
                        atPath: entry.path,
                        nameFilter: nil,
                        options: options,
                        limit: max(1, limit - results.count),
                        isCancelled: isCancelled
                    )
                    results.append(contentsOf: children)
                }

                let hint = entry.isDirectory
                    ? "路径直达 · 按 ↵ 打开此目录，或用 ↑↓ 选择目录内文件（Tab 继续深入）"
                    : "路径直达 · 按 ↵ 直接打开该文件，⌘↵ 在 Finder 中显示"
                return DirectPathResolution(matches: results, noticeMessage: hint)
            }
        }

        // 2. If there is no trailing slash, check if parent directory exists and filter children by partial filename
        let primaryPath = candidateVariants[0]
        if !hasTrailingSlash {
            let nsPath = primaryPath as NSString
            let parentDir = nsPath.deletingLastPathComponent
            let partialName = nsPath.lastPathComponent

            let altParentDir = (candidateVariants.last! as NSString).deletingLastPathComponent
            let activeParent: String? = isExistingDirectory(parentDir)
                ? parentDir
                : (isExistingDirectory(altParentDir) ? altParentDir : nil)

            if let validParent = activeParent, !partialName.isEmpty {
                let matchedChildren = listDirectory(
                    atPath: validParent,
                    nameFilter: partialName,
                    options: options,
                    limit: limit,
                    isCancelled: isCancelled
                )
                if !matchedChildren.isEmpty {
                    return DirectPathResolution(
                        matches: matchedChildren,
                        noticeMessage: "目录补全 (\(abbreviateHome(validParent))) · 按 Tab 补全选中路径，按 ↵ 直接打开"
                    )
                }
            }
        }

        // 3. Target file/folder does not exist (e.g. temp file cleaned up) — walk up to nearest existing ancestor directory!
        for variant in candidateVariants {
            if let ancestor = nearestExistingAncestorDirectory(for: variant) {
                // Avoid falling all the way back to bare "/" unless user only typed a single top-level segment
                let slashCount = variant.filter { $0 == "/" }.count
                if ancestor == "/" && slashCount > 1 {
                    continue
                }
                if let ancestorEntry = statEntry(atPath: ancestor) {
                    var results: [SearchMatch] = [
                        SearchMatch(
                            entry: ancestorEntry,
                            score: 900_000,
                            highlightRanges: [ancestorEntry.name.startIndex..<ancestorEntry.name.endIndex]
                        )
                    ]
                    let children = listDirectory(
                        atPath: ancestorEntry.path,
                        nameFilter: nil,
                        options: options,
                        limit: max(1, limit - 1),
                        isCancelled: isCancelled
                    )
                    results.append(contentsOf: children)
                    return DirectPathResolution(
                        matches: results,
                        noticeMessage: "目标路径不存在，已为你定位到最近存在的上级目录：\(abbreviateHome(ancestor))"
                    )
                }
            }
        }

        return nil
    }

    // MARK: - Candidate Parsing & Normalization

    static func extractRawPathCandidate(from rawQuery: String) -> String? {
        var s = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        // If copied from a narrow terminal/TUI that hard-wrapped a long path across lines, collapse line breaks
        if s.contains("\n") || s.contains("\r") {
            s = s.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined()
        }

        // Strip surrounding quotes or backticks when copied from terminal/markdown/chat
        if s.count >= 2 {
            if (s.hasPrefix("\"") && s.hasSuffix("\""))
                || (s.hasPrefix("'") && s.hasSuffix("'"))
                || (s.hasPrefix("`") && s.hasSuffix("`")) {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            }
        }

        if s.lowercased().hasPrefix("file://") {
            if let url = URL(string: s), url.isFileURL {
                s = url.path
            } else {
                let dropped = String(s.dropFirst("file://".count))
                s = dropped.removingPercentEncoding ?? dropped
            }
        }

        guard s.hasPrefix("/") || s == "~" || s.hasPrefix("~/") else {
            return nil
        }
        return s
    }

    private static func buildCandidateVariants(_ rawCandidate: String) -> [String] {
        var variants: [String] = []

        func addVariant(_ raw: String) {
            let expanded = (raw as NSString).expandingTildeInPath
            let cleaned = expanded.count > 1 && expanded.hasSuffix("/")
                ? String(expanded.dropLast())
                : expanded
            if !cleaned.isEmpty && !variants.contains(cleaned) {
                variants.append(cleaned)
            }
        }

        addVariant(rawCandidate)

        // Strip markdown/editor line suffixes like `:42`, `:42:10`, `#L42`, `#L10-L20`
        let strippedAnchor = stripLineNumberSuffix(rawCandidate)
        if strippedAnchor != rawCandidate {
            addVariant(strippedAnchor)
        }

        // Normalize typographic / non-breaking hyphens (U+2011 `‑` often emitted by LLMs in paths!)
        let hyphenNorm = FileEntry.normalizeConfusableHyphens(strippedAnchor)
        if hyphenNorm != strippedAnchor {
            addVariant(hyphenNorm)
        }
        let rawHyphenNorm = FileEntry.normalizeConfusableHyphens(rawCandidate)
        if rawHyphenNorm != rawCandidate {
            addVariant(rawHyphenNorm)
        }

        return variants
    }

    private static func stripLineNumberSuffix(_ path: String) -> String {
        var result = path
        if let hashRange = result.range(of: #"#L\d+(-L?\d+)?$"#, options: .regularExpression) {
            result = String(result[..<hashRange.lowerBound])
        } else if let colonRange = result.range(of: #":\d+(:\d+)?$"#, options: .regularExpression) {
            result = String(result[..<colonRange.lowerBound])
        }
        return result
    }

    // MARK: - Filesystem Helpers

    private static func statEntry(atPath path: String) -> FileEntry? {
        var st = stat()
        // Use stat() first so symlinks like `/tmp` -> `/private/tmp` resolve to their real target type
        if stat(path, &st) != 0 {
            guard lstat(path, &st) == 0 else { return nil }
        }
        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        let nsPath = path as NSString
        let rawName = nsPath.lastPathComponent
        let name = rawName.isEmpty ? "/" : rawName
        return FileEntry(
            path: path,
            name: name,
            isDirectory: isDir,
            size: isDir ? 0 : Int64(st.st_size),
            modifiedAt: TimeInterval(st.st_mtimespec.tv_sec)
        )
    }

    private static func isExistingDirectory(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var st = stat()
        guard stat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    private static func nearestExistingAncestorDirectory(for path: String) -> String? {
        var current = (path as NSString).deletingLastPathComponent
        var guardSteps = 0
        while !current.isEmpty && guardSteps < 64 {
            if isExistingDirectory(current) {
                return current
            }
            if current == "/" { break }
            let next = (current as NSString).deletingLastPathComponent
            if next == current { break }
            current = next
            guardSteps += 1
        }
        return nil
    }

    private static func listDirectory(
        atPath dirPath: String,
        nameFilter: String?,
        options: SearchOptions,
        limit: Int,
        isCancelled: () -> Bool
    ) -> [SearchMatch] {
        guard let dir = opendir(dirPath) else { return [] }
        defer { closedir(dir) }

        let filterNeedle: String? = nameFilter.map {
            let norm = FileEntry.normalizeConfusableHyphens($0.precomposedStringWithCanonicalMapping)
            return options.caseSensitive ? norm : norm.lowercased()
        }

        let optionalCompiled: CompiledQuery?
        if let nf = nameFilter, (nf.contains("*") || nf.contains("?") || CompiledQuery.looksLikeRegex(nf)) {
            optionalCompiled = try? CompiledQuery.compile(rawQuery: nf, options: options)
        } else {
            optionalCompiled = nil
        }

        var collected: [SearchMatch] = []

        var visited = 0
        while let direntPtr = readdir(dir) {
            visited += 1
            if visited & 127 == 0 && isCancelled() { return [] }
            let nameLen = Int(direntPtr.pointee.d_namlen)
            guard nameLen > 0 else { continue }
            let name = withUnsafePointer(to: &direntPtr.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: UInt8.self, capacity: nameLen) { buf in
                    String(decoding: UnsafeBufferPointer(start: buf, count: nameLen), as: UTF8.self)
                }
            }
            if name == "." || name == ".." || name == ".DS_Store" { continue }

            let childPath = dirPath == "/" ? "/\(name)" : "\(dirPath)/\(name)"
            guard let entry = statEntry(atPath: childPath) else { continue }
            guard matchesTypeFilter(entry: entry, filter: options.typeFilter) else { continue }

            if let compiled = optionalCompiled {
                if let (sc, ranges) = compiled.match(entry: entry, options: options) {
                    collected.append(SearchMatch(entry: entry, score: 800_000 + sc, highlightRanges: ranges))
                }
            } else if let needle = filterNeedle, !needle.isEmpty {
                let target = options.caseSensitive ? entry.name : entry.lowerName
                guard let range = target.range(of: needle) else { continue }
                var bonus = 700_000
                if target == needle {
                    bonus += 5_000
                } else if range.lowerBound == target.startIndex {
                    bonus += 2_000
                }
                let startOff = target.distance(from: target.startIndex, to: range.lowerBound)
                let len = target.distance(from: range.lowerBound, to: range.upperBound)
                var highlights: [Range<String.Index>] = []
                if startOff + len <= entry.name.count {
                    let s = entry.name.index(entry.name.startIndex, offsetBy: startOff)
                    let e = entry.name.index(s, offsetBy: len)
                    highlights = [s..<e]
                }
                collected.append(SearchMatch(entry: entry, score: bonus, highlightRanges: highlights))
            } else {
                let baseScore = entry.isDirectory ? 610_000 : 600_000
                collected.append(SearchMatch(entry: entry, score: baseScore))
            }
        }

        collected.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.entry.modifiedAt != rhs.entry.modifiedAt {
                return lhs.entry.modifiedAt > rhs.entry.modifiedAt
            }
            return lhs.entry.name.localizedStandardCompare(rhs.entry.name) == .orderedAscending
        }

        if collected.count > limit {
            return Array(collected.prefix(limit))
        }
        return collected
    }

    private static func matchesTypeFilter(entry: FileEntry, filter: FileTypeFilter) -> Bool {
        switch filter {
        case .all: return true
        case .filesOnly: return !entry.isDirectory
        case .directoriesOnly: return entry.isDirectory
        }
    }

    private static func abbreviateHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
