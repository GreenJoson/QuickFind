import AppKit
import Foundation

@MainActor
public final class SearchViewModel: ObservableObject {
    @Published public var query: String = "" {
        didSet { handleQueryChanged() }
    }

    @Published public var options = SearchOptions() {
        didSet {
            if !isEffectivelyTranslating {
                triggerSearch()
            }
        }
    }

    // File Search State
    @Published public private(set) var matches: [SearchMatch] = []
    @Published public private(set) var totalMatches: Int = 0
    @Published public private(set) var elapsedMs: Double = 0
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var noticeMessage: String?
    @Published public var selectedIndex: Int = 0

    // Index Stats
    @Published public private(set) var indexedCount: Int = 0
    @Published public private(set) var isIndexing: Bool = false
    @Published public private(set) var lastIndexDuration: Double = 0
    @Published public var toastMessage: String?

    // Translation State
    @Published public var isTranslationMode: Bool = false {
        didSet { handleQueryChanged() }
    }
    @Published public var translationTarget: TranslationTargetLanguage = .auto {
        didSet {
            if isEffectivelyTranslating {
                scheduleTranslation(immediate: true)
            }
        }
    }
    @Published public private(set) var translationResults: [TranslationResult] = []
    @Published public private(set) var isTranslating: Bool = false

    public let fileIndex: FileIndex
    public let settings: AppSettings
    public let homePath: String = FileManager.default.homeDirectoryForCurrentUser.path

    public var onRequestDismiss: (() -> Void)?
    public var onRequestOpenSettings: (() -> Void)?
    public var onRequestOpenCleaner: (() -> Void)?
    public var onRequestQuickLook: ((URL) -> Void)?
    public var onRequestOpenInImageViewer: ((URL) -> Void)?
    public var onTranslationModeChanged: ((Bool) -> Void)?

    private var toastTask: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    private var translationGeneration: UInt64 = 0
    private var isSearchInFlight: Bool = false
    private var matchesBelongToQuery: String = ""
    var isSearchVisible: () -> Bool = { true }
    private var refreshPending = false
    private var refreshTask: Task<Void, Never>?
    private var lastAutoRefreshTime: CFAbsoluteTime = 0

    func refreshIfNeeded() {
        guard refreshPending, !isSearchInFlight, isSearchVisible(), !isEffectivelyTranslating else { return }
        triggerSearch()
    }

    private func scheduleRefresh() {
        guard refreshPending, !isSearchInFlight, refreshTask == nil, isSearchVisible() else { return }
        let delay = max(0, 1.5 - (CFAbsoluteTimeGetCurrent() - lastAutoRefreshTime))
        refreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.refreshTask = nil
            self?.refreshIfNeeded()
        }
    }

    public init(fileIndex: FileIndex, settings: AppSettings? = nil) {
        self.fileIndex = fileIndex
        self.settings = settings ?? AppSettings.shared

        fileIndex.onStatsChanged = { [weak self] stats in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let wasIndexing = self.isIndexing
                self.indexedCount = stats.count
                self.isIndexing = stats.isIndexing
                self.lastIndexDuration = stats.lastDurationSeconds

                guard !self.isEffectivelyTranslating,
                      !self.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }

                self.refreshPending = true
                guard self.isSearchVisible() else { return }
                if !stats.isIndexing && wasIndexing {
                    self.refreshIfNeeded()
                } else {
                    self.scheduleRefresh()
                }
            }
        }
    }

    public var isEffectivelyTranslating: Bool {
        isTranslationMode || TranslationService.extractTranslationPrefix(query) != nil
    }

    public var translationInputText: String {
        if let extracted = TranslationService.extractTranslationPrefix(query) {
            return extracted
        }
        return query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var displayedEntries: [SearchMatch] {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return matches
        }
        return recentEntries()
    }

    public var selectedEntry: FileEntry? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Never allow file actions (open / ⌘Delete) to act on stale matches from a previous query!
        if !trimmed.isEmpty && matchesBelongToQuery != query {
            return nil
        }
        let list = displayedEntries
        guard !list.isEmpty, selectedIndex >= 0, selectedIndex < list.count else {
            return nil
        }
        return list[selectedIndex].entry
    }

    private func handleQueryChanged() {
        if isEffectivelyTranslating {
            scheduleTranslation(immediate: false)
        } else {
            translationGeneration &+= 1
            translationTask?.cancel()
            isTranslating = false
            translationResults = []
            triggerSearch()
        }
    }

    public func toggleTranslationMode() {
        isTranslationMode.toggle()
        onTranslationModeChanged?(isTranslationMode)
        showToast(isTranslationMode ? "已切换到翻译模式 (⌘T 返回搜文件)" : "已切换回本地文件搜索")
    }

    public func scheduleTranslation(immediate: Bool) {
        translationGeneration &+= 1
        translationTask?.cancel()
        let payload = translationInputText

        guard !payload.isEmpty else {
            isTranslating = false
            translationResults = []
            return
        }

        let gen = translationGeneration
        let target = translationTarget
        let config = settings.snapshotTranslationConfig()

        translationTask = Task { @MainActor [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 280_000_000)
            }
            guard !Task.isCancelled, let self = self, self.translationGeneration == gen else { return }

            self.isTranslating = true
            self.translationResults = []

            let order: [TranslationEngineKind] = [.deepseek, .google, .youdao, .myMemory, .systemDict]

            await TranslationService.shared.translateAll(
                text: payload,
                target: target,
                config: config
            ) { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self = self,
                          self.translationGeneration == gen,
                          self.isEffectivelyTranslating,
                          self.translationInputText == payload else { return }
                    var updated = self.translationResults.filter { $0.id != result.id }
                    updated.append(result)
                    updated.sort { lhs, rhs in
                        let lOrd = order.firstIndex(of: lhs.engine) ?? 99
                        let rOrd = order.firstIndex(of: rhs.engine) ?? 99
                        if lOrd != rOrd { return lOrd < rOrd }
                        return lhs.displayTitle < rhs.displayTitle
                    }
                    self.translationResults = updated
                }
            }

            if self.translationGeneration == gen {
                self.isTranslating = false
            }
        }
    }

    public func copyTranslation(_ result: TranslationResult) {
        guard !result.text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result.text, forType: .string)
        showToast("已复制 \(result.displayTitle) 译文")
    }

    public func copyTranslationAt(index: Int) {
        let valid = translationResults.filter { !$0.text.isEmpty }
        guard index >= 0, index < valid.count else { return }
        copyTranslation(valid[index])
    }

    public func copyPrimaryTranslation() {
        if let first = translationResults.first(where: { !$0.text.isEmpty }) {
            copyTranslation(first)
        } else {
            scheduleTranslation(immediate: true)
        }
    }

    public func speakTranslation(_ result: TranslationResult) {
        guard !result.text.isEmpty else { return }
        SpeechSpeaker.shared.speak(result.text, languageCode: result.targetLang)
    }

    // MARK: - File Search Actions

    public func recentEntries() -> [SearchMatch] {
        settings.recentPaths.compactMap { path -> SearchMatch? in
            if let existing = fileIndex.entry(for: path) {
                return SearchMatch(entry: existing, score: 0)
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
                return nil
            }
            let nsPath = path as NSString
            let entry = FileEntry(
                path: path,
                name: nsPath.lastPathComponent,
                parentPath: nsPath.deletingLastPathComponent,
                isDirectory: isDir.boolValue,
                size: 0,
                modifiedAt: 0
            )
            return SearchMatch(entry: entry, score: 0)
        }
    }

    public func triggerSearch() {
        refreshTask?.cancel()
        refreshTask = nil
        refreshPending = false
        lastAutoRefreshTime = CFAbsoluteTimeGetCurrent()
        let currentQuery = query
        let currentOptions = options
        let limit = settings.maxResults

        if currentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            isSearchInFlight = false
            fileIndex.cancelSearch()
            matchesBelongToQuery = ""
            matches = []
            totalMatches = 0
            elapsedMs = 0
            errorMessage = nil
            noticeMessage = nil
            selectedIndex = 0
            return
        }

        isSearchInFlight = true
        if matchesBelongToQuery != currentQuery {
            selectedIndex = 0
        }
        fileIndex.search(query: currentQuery, options: currentOptions, limit: limit) { [weak self] outcome in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard self.query == currentQuery, self.options == currentOptions else { return }
                self.isSearchInFlight = false
                defer { self.scheduleRefresh() }
                self.matchesBelongToQuery = currentQuery
                self.matches = outcome.matches
                self.totalMatches = outcome.totalMatches
                self.elapsedMs = outcome.elapsedMs
                self.errorMessage = outcome.errorMessage
                self.noticeMessage = outcome.noticeMessage
                if self.matches.isEmpty {
                    self.selectedIndex = 0
                } else if self.selectedIndex >= self.matches.count {
                    self.selectedIndex = max(0, self.matches.count - 1)
                }
            }
        }
    }

    /// Completes the search box to the currently selected path when pressing Tab in direct-path mode.
    public func autocompleteSelectedPath() -> Bool {
        guard !isEffectivelyTranslating,
              DirectPathResolver.isDirectPathQuery(query),
              let entry = selectedEntry else {
            return false
        }
        let completed = entry.isDirectory
            ? (entry.path == "/" ? "/" : entry.path + "/")
            : entry.path
        if query != completed {
            query = completed
            selectedIndex = 0
            return true
        }
        return false
    }

    /// Instantly verify currently displayed matches when the window re-appears (<0.2ms),
    /// removing any files that were deleted externally in Finder or Terminal.
    public func verifyVisibleMatchesOnShow() {
        guard !isEffectivelyTranslating, !matches.isEmpty else { return }
        var missingPaths: [String] = []
        var kept: [SearchMatch] = []
        kept.reserveCapacity(matches.count)

        for m in matches {
            if access(m.entry.path, F_OK) == 0 {
                kept.append(m)
            } else {
                missingPaths.append(m.entry.path)
            }
        }

        if !missingPaths.isEmpty {
            matches = kept
            totalMatches = max(kept.count, totalMatches - missingPaths.count)
            if selectedIndex >= matches.count {
                selectedIndex = max(0, matches.count - 1)
            }
            fileIndex.removePathsImmediately(missingPaths)
        }
    }

    public func moveSelection(delta: Int) {
        guard !isEffectivelyTranslating else { return }
        let count = displayedEntries.count
        guard count > 0 else { return }
        let next = selectedIndex + delta
        if next < 0 {
            selectedIndex = count - 1
        } else if next >= count {
            selectedIndex = 0
        } else {
            selectedIndex = next
        }
    }

    public func openSelected() {
        if isEffectivelyTranslating {
            copyPrimaryTranslation()
            return
        }
        guard let entry = selectedEntry else { return }
        open(entry)
    }

    public func openInImageViewer(_ entry: FileEntry) {
        let url = URL(fileURLWithPath: entry.path)
        onRequestOpenInImageViewer?(url)
    }

    public func open(_ entry: FileEntry) {
        settings.recordRecentOpen(entry.path)
        let url = URL(fileURLWithPath: entry.path)
        NSWorkspace.shared.open(url)
        onRequestDismiss?()
    }

    /// 供结果行拖出使用。索引可能滞后于磁盘，拖拽前确认文件仍在，避免目标应用收到无效路径。
    func draggableURL(for entry: FileEntry) -> URL? {
        guard FileManager.default.fileExists(atPath: entry.path) else {
            showToast("文件已不存在：\(entry.name)")
            return nil
        }
        return URL(fileURLWithPath: entry.path)
    }

    public func revealSelectedInFinder() {
        guard !isEffectivelyTranslating, let entry = selectedEntry else { return }
        revealInFinder(entry)
    }

    public func revealInFinder(_ entry: FileEntry) {
        settings.recordRecentOpen(entry.path)
        let url = URL(fileURLWithPath: entry.path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        onRequestDismiss?()
    }

    public func copySelectedPath() {
        if isEffectivelyTranslating {
            copyPrimaryTranslation()
            return
        }
        guard let entry = selectedEntry else { return }
        copyPath(entry)
    }

    public func copyPath(_ entry: FileEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.path, forType: .string)
        showToast("已复制路径")
    }

    public func copyName(_ entry: FileEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.name, forType: .string)
        showToast("已复制文件名")
    }

    public func openInTerminal(_ entry: FileEntry) {
        let folderPath = entry.isDirectory ? entry.path : entry.parentPath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", "Terminal", folderPath]
        try? process.run()
        onRequestDismiss?()
    }

    public func moveSelectedToTrash() {
        guard !isEffectivelyTranslating, let entry = selectedEntry else { return }
        moveToTrash(entry)
    }

    public func moveToTrash(_ entry: FileEntry) {
        let url = URL(fileURLWithPath: entry.path)
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            // If file was already removed externally, still purge it from UI & index!
            if FileManager.default.fileExists(atPath: entry.path) {
                showToast("删除失败：\(error.localizedDescription)")
                return
            }
        }

        // Immediately purge from UI list (0 ms!) and from FileIndex + tombstones
        let dirPrefix = entry.path + "/"
        let removedCount = matches.reduce(0) { acc, m in
            (m.entry.path == entry.path || m.entry.path.hasPrefix(dirPrefix)) ? acc + 1 : acc
        }
        matches.removeAll { m in
            m.entry.path == entry.path || m.entry.path.hasPrefix(dirPrefix)
        }
        settings.recentPaths.removeAll { p in
            p == entry.path || p.hasPrefix(dirPrefix)
        }
        totalMatches = max(matches.count, totalMatches - max(1, removedCount))
        if selectedIndex >= matches.count {
            selectedIndex = max(0, matches.count - 1)
        }

        fileIndex.removePathsImmediately([entry.path])
        showToast("已移到废纸篓：\(entry.name)")
    }

    public func quickLookSelected() {
        guard !isEffectivelyTranslating, let entry = selectedEntry else { return }
        onRequestQuickLook?(URL(fileURLWithPath: entry.path))
    }

    public func toggleRegexMode() {
        options.regexMode.toggle()
        showToast(options.regexMode ? "已开启纯正则模式" : "已切回智能匹配模式")
    }

    public func toggleCaseSensitive() {
        options.caseSensitive.toggle()
        showToast(options.caseSensitive ? "区分大小写" : "忽略大小写")
    }

    public func toggleMatchFullPath() {
        options.matchFullPath.toggle()
        showToast(options.matchFullPath ? "匹配完整路径" : "仅匹配文件名")
    }

    public func rebuildIndex() {
        fileIndex.updateConfig(settings.snapshotConfig(), forceRebuild: true)
        showToast("正在后台重建索引…")
    }

    public func showToast(_ text: String) {
        toastMessage = text
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if !Task.isCancelled {
                self?.toastMessage = nil
            }
        }
    }
}
