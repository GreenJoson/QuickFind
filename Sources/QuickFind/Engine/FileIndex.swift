import Darwin
import Foundation

private final class ScanAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [FileEntry]
    private var lastPublishTime: CFAbsoluteTime = 0

    init(initial: [FileEntry]) {
        self.items = initial
        self.items.reserveCapacity(120_000)
    }

    func append(_ batch: [FileEntry]) {
        lock.lock()
        items.append(contentsOf: batch)
        lock.unlock()
    }

    func snapshotIfDue(force: Bool, minInterval: CFAbsoluteTime = 0.4) -> [FileEntry]? {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        if !force && (now - lastPublishTime) < minInterval {
            return nil
        }
        lastPublishTime = now
        return items
    }
}

public final class FileIndex: @unchecked Sendable {
    public struct Stats: Sendable {
        public let count: Int
        public let isIndexing: Bool
        public let lastIndexedAt: Date?
        public let lastDurationSeconds: Double
    }

    private let lock = NSLock()
    private var entries: [FileEntry] = []
    private var pathToIndex: [String: Int] = [:]
    private var deletedTombstones: Set<String> = []
    private var liveAdditionsDuringScan: [String: FileEntry] = [:]
    private var currentConfig: IndexConfig

    private let scanQueue = DispatchQueue(label: "app.quickfind.scan", qos: .utility)
    private let searchQueue = DispatchQueue(label: "app.quickfind.search", qos: .userInteractive)
    private let persistenceQueue = DispatchQueue(label: "app.quickfind.persist", qos: .background)

    private var watcher: FSEventsWatcher?
    private var reindexTimer: DispatchSourceTimer?
    private var scanGeneration: UInt64 = 0
    private var searchGeneration: UInt64 = 0
    private var pendingPersistWorkItem: DispatchWorkItem?

    public var onStatsChanged: (@Sendable (Stats) -> Void)?

    private var isIndexing = false
    private var lastIndexedAt: Date?
    private var lastDurationSeconds: Double = 0
    private var lastEventId: UInt64 = 0

    private struct IndexCheckpointMeta: Codable {
        let lastEventId: UInt64
        let roots: [String]
        let excludedNames: [String]
        let excludedSubpaths: [String]
        let includeHiddenFiles: Bool
        let savedAt: Date

        func matches(_ config: IndexConfig) -> Bool {
            roots == config.roots
                && Set(excludedNames) == config.excludedNames
                && excludedSubpaths == config.excludedSubpaths
                && includeHiddenFiles == config.includeHiddenFiles
        }
    }

    /// Folders that macOS TCC may pause `opendir()` on while waiting for user approval.
    /// Each scans on its own isolated thread so a TCC prompt NEVER blocks `Projects` or other folders.
    private static let tccProtectedNames: Set<String> = [
        "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Library"
    ]

    private static let skippedBundleSuffixes: [String] = [
        ".app",
        ".framework",
        ".xcframework",
        ".bundle",
        ".kext",
        ".pvm",
        ".vmwarevm",
        ".photoslibrary",
        ".musiclibrary",
        ".tvlibrary",
        ".xcodeproj",
        ".xcworkspace"
    ]

    public init(config: IndexConfig) {
        self.currentConfig = config
        self.watcher = FSEventsWatcher { [weak self] records in
            self?.handleFSEvents(records)
        }
    }

    public func start(autoReindexMinutes: Int = 30) {
        let loaded = loadCacheFromDisk()
        let savedMeta = loadCheckpointMetaFromDisk()

        let canResumeIncrementally: Bool
        if loaded,
           let meta = savedMeta,
           meta.matches(currentConfig),
           meta.lastEventId > 0,
           meta.lastEventId != UInt64(kFSEventStreamEventIdSinceNow) {
            let ageDays = Date().timeIntervalSince(meta.savedAt) / 86_400.0
            canResumeIncrementally = ageDays >= 0 && ageDays < 14.0
        } else {
            canResumeIncrementally = false
        }

        configureAutoReindex(minutes: autoReindexMinutes)

        if canResumeIncrementally, let meta = savedMeta {
            lock.lock()
            lastEventId = meta.lastEventId
            lastIndexedAt = meta.savedAt
            lock.unlock()
            notifyStats()
            // Resume kernel FSEvents from exact saved event ID — replays ONLY changes made while app was quit!
            watcher?.start(paths: currentConfig.roots, sinceWhen: FSEventStreamEventId(meta.lastEventId))
        } else {
            if loaded {
                notifyStats()
            }
            let baselineId = FSEventsWatcher.currentKernelEventId()
            lock.lock()
            lastEventId = baselineId
            lock.unlock()
            watcher?.start(paths: currentConfig.roots)
            rebuildIndex(config: currentConfig)
        }
    }

    /// Flushes the binary index and latest FSEvents checkpoint to disk synchronously (e.g. before app termination).
    public func flushCacheSynchronously() {
        persistenceQueue.sync {
            pendingPersistWorkItem?.cancel()
            pendingPersistWorkItem = nil
            saveCacheToDisk()
        }
    }

    public func configureAutoReindex(minutes: Int) {
        reindexTimer?.cancel()
        reindexTimer = nil
        guard minutes > 0 else { return }

        let timer = DispatchSource.makeTimerSource(queue: scanQueue)
        let interval = DispatchTimeInterval.seconds(minutes * 60)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(15))
        timer.setEventHandler { [weak self] in
            self?.rebuildIndex()
        }
        timer.resume()
        reindexTimer = timer
    }

    public func updateConfig(_ config: IndexConfig, forceRebuild: Bool = false) {
        let shouldRebuild: Bool
        lock.lock()
        shouldRebuild = forceRebuild || (config != currentConfig)
        currentConfig = config
        lock.unlock()

        if shouldRebuild {
            watcher?.start(paths: config.roots)
            rebuildIndex(config: config)
        }
    }

    public func rebuildIndex(config: IndexConfig? = nil) {
        let preScanEventId = FSEventsWatcher.currentKernelEventId()
        lock.lock()
        if let config = config {
            currentConfig = config
        }
        let activeConfig = currentConfig
        scanGeneration &+= 1
        let gen = scanGeneration
        lastEventId = max(lastEventId, preScanEventId)
        deletedTombstones.removeAll()
        liveAdditionsDuringScan.removeAll()
        isIndexing = true
        lock.unlock()

        notifyStats()

        scanQueue.async { [weak self] in
            guard let self = self else { return }
            let startTime = CFAbsoluteTimeGetCurrent()

            let isCancelled: @Sendable () -> Bool = { [weak self] in
                guard let self = self else { return true }
                self.lock.lock()
                let cancelled = self.scanGeneration != gen
                self.lock.unlock()
                return cancelled
            }

            // Step 1: Discover top-level entries & split fast user dirs vs TCC-protected dirs
            let discovery = Self.discoverTopLevel(config: activeConfig, isCancelled: isCancelled)
            guard !isCancelled() else { return }

            // Expand one level inside fastDirs so large folders like ~/Projects split across all CPU cores!
            var expandedFastDirs: [String] = []
            var initialEntries = discovery.rootEntries
            for fastDir in discovery.fastDirs {
                let (children, subDirs) = Self.listSingleDirectory(dirPath: fastDir, config: activeConfig)
                initialEntries.append(contentsOf: children)
                expandedFastDirs.append(contentsOf: subDirs)
            }

            let accumulator = ScanAccumulator(initial: initialEntries)

            let publishProgress: @Sendable (_ force: Bool, _ markComplete: Bool) -> Void = { [weak self] force, markComplete in
                guard let self = self, !isCancelled() else { return }
                guard let snapshot = accumulator.snapshotIfDue(force: force) else { return }

                self.lock.lock()
                guard self.scanGeneration == gen else {
                    self.lock.unlock()
                    return
                }
                let tombstones = self.deletedTombstones
                let liveAdds = self.liveAdditionsDuringScan
                var mergedSnapshot: [FileEntry]
                if tombstones.isEmpty {
                    mergedSnapshot = snapshot
                } else {
                    let prefixes = tombstones.map { $0 + "/" }
                    mergedSnapshot = snapshot.filter { item in
                        if tombstones.contains(item.path) { return false }
                        for p in prefixes where item.path.hasPrefix(p) { return false }
                        return true
                    }
                }
                if !liveAdds.isEmpty {
                    let existingPaths = Set(mergedSnapshot.map(\.path))
                    for (p, item) in liveAdds where !existingPaths.contains(p) && !tombstones.contains(p) {
                        mergedSnapshot.append(item)
                    }
                }
                self.entries = mergedSnapshot
                if markComplete {
                    var dict: [String: Int] = Dictionary(minimumCapacity: mergedSnapshot.count)
                    for (idx, item) in mergedSnapshot.enumerated() {
                        dict[item.path] = idx
                    }
                    self.pathToIndex = dict
                    self.liveAdditionsDuringScan.removeAll()
                    self.isIndexing = false
                    self.lastIndexedAt = Date()
                    self.lastDurationSeconds = CFAbsoluteTimeGetCurrent() - startTime
                } else {
                    // Never leave stale index mappings pointing to swapped entries during incremental scan
                    self.pathToIndex.removeAll(keepingCapacity: true)
                }
                self.lock.unlock()

                self.notifyStats()
                if markComplete || force {
                    self.scheduleSaveCacheToDisk()
                }
            }

            let absorbBatch: @Sendable ([FileEntry]) -> Void = { batch in
                guard !batch.isEmpty, !isCancelled() else { return }
                accumulator.append(batch)
                publishProgress(false, false)
            }

            // Step 2: Parallel zero-lstat BFS across expanded fast directories (Projects/*, Data/*, etc.)
            if !expandedFastDirs.isEmpty {
                let fastGroup = DispatchGroup()
                let semaphore = DispatchSemaphore(value: 8)
                for dirPath in expandedFastDirs {
                    if isCancelled() { break }
                    fastGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        semaphore.wait()
                        defer {
                            semaphore.signal()
                            fastGroup.leave()
                        }
                        Self.scanDirectoryBFS(
                            root: dirPath,
                            config: activeConfig,
                            isCancelled: isCancelled,
                            onBatch: absorbBatch
                        )
                    }
                }
                fastGroup.wait()
            }

            guard !isCancelled() else { return }

            // Fast user directories (Projects, Data, etc.) are now 100% indexed & cached!
            publishProgress(true, discovery.tccDirs.isEmpty)

            // Step 3: Isolated detached workers for TCC-protected folders (Desktop, Documents, Downloads, Movies, Music, Pictures, Library)
            if !discovery.tccDirs.isEmpty {
                let tccGroup = DispatchGroup()
                for dirPath in discovery.tccDirs {
                    if isCancelled() { break }
                    tccGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        defer { tccGroup.leave() }
                        Self.scanDirectoryBFS(
                            root: dirPath,
                            config: activeConfig,
                            isCancelled: isCancelled,
                            onBatch: absorbBatch
                        )
                        publishProgress(true, false)
                    }
                }

                let waitResult = tccGroup.wait(timeout: .now() + 4.0)
                if !isCancelled() {
                    publishProgress(true, true)
                }

                if waitResult == .timedOut {
                    tccGroup.notify(queue: self.scanQueue) {
                        if !isCancelled() {
                            publishProgress(true, true)
                        }
                    }
                }
            }
        }
    }

    public func search(
        query: String,
        options: SearchOptions,
        limit: Int = 250,
        completion: @escaping @Sendable (SearchOutcome) -> Void
    ) {
        lock.lock()
        searchGeneration &+= 1
        let gen = searchGeneration
        let snapshot = entries
        lock.unlock()

        searchQueue.async { [weak self] in
            let start = CFAbsoluteTimeGetCurrent()

            // Direct filesystem path resolution (`/private/tmp/...`, `~/...`, `file:///...`)
            // Works immediately for ANY path on disk even outside indexed roots!
            let directResolution = DirectPathResolver.resolve(rawQuery: query, options: options, limit: limit)

            do {
                let compiled = try CompiledQuery.compile(rawQuery: query, options: options)
                if compiled.isEmpty && directResolution == nil {
                    completion(.empty)
                    return
                }

                let totalCount = snapshot.count
                let chunkCount = max(1, min(8, totalCount / 16_384 + 1))
                let chunkSize = (totalCount + chunkCount - 1) / chunkCount

                let chunkLock = NSLock()
                var chunkMatches: [[SearchMatch]] = Array(repeating: [], count: chunkCount)
                var chunkTotals: [Int] = Array(repeating: 0, count: chunkCount)
                var aborted = false

                DispatchQueue.concurrentPerform(iterations: chunkCount) { chunkIdx in
                    let startIdx = chunkIdx * chunkSize
                    let endIdx = min(totalCount, startIdx + chunkSize)
                    guard startIdx < endIdx else { return }

                    var localTop: [SearchMatch] = []
                    localTop.reserveCapacity(min(limit * 4, 512))
                    var localMinScore = Int.min
                    var localTotal = 0

                    for i in startIdx..<endIdx {
                        if (i &- startIdx) & 0x1FFF == 0, let self = self {
                            self.lock.lock()
                            let stale = self.searchGeneration != gen
                            self.lock.unlock()
                            if stale {
                                chunkLock.lock()
                                aborted = true
                                chunkLock.unlock()
                                return
                            }
                        }

                        let entry = snapshot[i]
                        if let (score, ranges) = compiled.match(entry: entry, options: options) {
                            localTotal += 1
                            if localTop.count < limit * 2 || score >= localMinScore {
                                localTop.append(SearchMatch(entry: entry, score: score, highlightRanges: ranges))
                                if localTop.count >= limit * 4 {
                                    localTop.sort { lhs, rhs in
                                        if lhs.score != rhs.score { return lhs.score > rhs.score }
                                        return lhs.entry.name.count < rhs.entry.name.count
                                    }
                                    localTop.removeSubrange(limit..<localTop.count)
                                    localMinScore = localTop.last?.score ?? Int.min
                                }
                            }
                        }
                    }

                    chunkLock.lock()
                    chunkMatches[chunkIdx] = localTop
                    chunkTotals[chunkIdx] = localTotal
                    chunkLock.unlock()
                }

                if aborted { return }

                var totalMatches = chunkTotals.reduce(0, +)
                var topMatches: [SearchMatch] = []
                topMatches.reserveCapacity(chunkMatches.reduce(0) { $0 + $1.count })
                for part in chunkMatches {
                    topMatches.append(contentsOf: part)
                }

                topMatches.sort { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    if lhs.entry.name.count != rhs.entry.name.count {
                        return lhs.entry.name.count < rhs.entry.name.count
                    }
                    return lhs.entry.path.count < rhs.entry.path.count
                }

                // Real-time stat/lstat on only the top displayed results (<0.5ms):
                // 1) Guarantees deleted "ghost" files NEVER appear
                // 2) Hydrates live file size & modification date without slowing down full-disk scanning!
                var verifiedMatches: [SearchMatch] = []
                verifiedMatches.reserveCapacity(min((directResolution?.matches.count ?? 0) + topMatches.count, limit))
                var seenPaths: Set<String> = []

                if let directMatches = directResolution?.matches {
                    for dm in directMatches {
                        if seenPaths.insert(dm.entry.path).inserted {
                            verifiedMatches.append(dm)
                            if verifiedMatches.count >= limit { break }
                        }
                    }
                }

                var stalePaths: [String] = []

                if verifiedMatches.count < limit {
                    for match in topMatches {
                        if seenPaths.contains(match.entry.path) { continue }
                        var st = stat()
                        if stat(match.entry.path, &st) == 0 || lstat(match.entry.path, &st) == 0 {
                            seenPaths.insert(match.entry.path)
                            let isDir = (st.st_mode & S_IFMT) == S_IFDIR
                            let hydrated = FileEntry(
                                path: match.entry.path,
                                name: match.entry.name,
                                parentPath: match.entry.parentPath,
                                isDirectory: isDir,
                                size: isDir ? 0 : Int64(st.st_size),
                                modifiedAt: TimeInterval(st.st_mtimespec.tv_sec)
                            )
                            verifiedMatches.append(SearchMatch(
                                entry: hydrated,
                                score: match.score,
                                highlightRanges: match.highlightRanges
                            ))
                            if verifiedMatches.count >= limit {
                                break
                            }
                        } else {
                            stalePaths.append(match.entry.path)
                            totalMatches = max(0, totalMatches - 1)
                        }
                    }
                }

                if !stalePaths.isEmpty {
                    self?.pruneMissingPaths(stalePaths)
                }

                let combinedTotal = max(verifiedMatches.count, totalMatches + (directResolution?.matches.count ?? 0))
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                completion(SearchOutcome(
                    matches: verifiedMatches,
                    totalMatches: directResolution != nil ? verifiedMatches.count : combinedTotal,
                    elapsedMs: elapsedMs,
                    errorMessage: nil,
                    noticeMessage: directResolution?.noticeMessage
                ))
            } catch {
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                if let direct = directResolution, !direct.matches.isEmpty {
                    completion(SearchOutcome(
                        matches: direct.matches,
                        totalMatches: direct.matches.count,
                        elapsedMs: elapsedMs,
                        errorMessage: nil,
                        noticeMessage: direct.noticeMessage
                    ))
                } else {
                    completion(SearchOutcome(
                        matches: [],
                        totalMatches: 0,
                        elapsedMs: elapsedMs,
                        errorMessage: "正则语法未完成：\(error.localizedDescription)"
                    ))
                }
            }
        }
    }

    public func entry(for path: String) -> FileEntry? {
        lock.lock()
        defer { lock.unlock() }
        if let idx = pathToIndex[path], idx < entries.count {
            return entries[idx]
        }
        return entries.first { $0.path == path }
    }

    public func currentStats() -> Stats {
        lock.lock()
        defer { lock.unlock() }
        return Stats(
            count: entries.count,
            isIndexing: isIndexing,
            lastIndexedAt: lastIndexedAt,
            lastDurationSeconds: lastDurationSeconds
        )
    }

    public func removePathsImmediately(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        lock.lock()
        for p in paths {
            deletedTombstones.insert(p)
        }
        lock.unlock()
        pruneMissingPaths(paths)
    }

    private func pruneMissingPaths(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        let missingSet = Set(paths)
        let dirPrefixes = paths.map { $0 + "/" }

        lock.lock()
        let beforeCount = entries.count
        entries.removeAll { item in
            if missingSet.contains(item.path) { return true }
            for prefix in dirPrefixes where item.path.hasPrefix(prefix) {
                return true
            }
            return false
        }
        let changed = entries.count != beforeCount
        if changed {
            pathToIndex.removeAll(keepingCapacity: true)
            for (idx, item) in entries.enumerated() {
                pathToIndex[item.path] = idx
            }
        }
        lock.unlock()

        if changed {
            notifyStats()
            scheduleSaveCacheToDisk()
        }
    }

    // MARK: - Incremental FSEvents Updates (O(1) per file, zero redundant tree re-scans!)

    private func handleFSEvents(_ records: [FSEventRecord]) {
        let historyDoneFlag = UInt32(kFSEventStreamEventFlagHistoryDone)
        let droppedFlags = UInt32(
            kFSEventStreamEventFlagKernelDropped
            | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagEventIdsWrapped
            | kFSEventStreamEventFlagRootChanged
        )

        var maxSeenId: UInt64 = 0
        var needsFullRescan = false
        var sawHistoryDone = false

        for rec in records {
            if rec.eventId > maxSeenId && rec.eventId != UInt64(kFSEventStreamEventIdSinceNow) {
                maxSeenId = rec.eventId
            }
            if (rec.flags & historyDoneFlag) != 0 {
                sawHistoryDone = true
            }
            if (rec.flags & droppedFlags) != 0 {
                needsFullRescan = true
            }
        }

        lock.lock()
        if maxSeenId > lastEventId {
            lastEventId = maxSeenId
        }
        let config = currentConfig
        let knownPathsSnapshot = pathToIndex
        lock.unlock()

        if needsFullRescan {
            rebuildIndex(config: config)
            return
        }

        let rootsSet = Set(config.roots.map { ($0 as NSString).standardizingPath })

        // Deduplicate by standardized path, OR-ing event flags (skipping HistoryDone sentinel)
        var mergedFlagsByPath: [String: UInt32] = [:]
        mergedFlagsByPath.reserveCapacity(records.count)
        for rec in records {
            if (rec.flags & historyDoneFlag) != 0 { continue }
            let std = (rec.path as NSString).standardizingPath
            mergedFlagsByPath[std] = (mergedFlagsByPath[std] ?? 0) | rec.flags
        }

        var additionsOrUpdates: [FileEntry] = []
        var removals: [String] = []
        var removedDirPrefixes: [String] = []

        let mustScanFlag = UInt32(kFSEventStreamEventFlagMustScanSubDirs)
        let renamedFlag = UInt32(kFSEventStreamEventFlagItemRenamed)

        for (path, flags) in mergedFlagsByPath {
            if rootsSet.contains(path) { continue }
            if Self.isExcludedPath(path, config: config) { continue }

            var st = stat()
            if lstat(path, &st) == 0 {
                let isDir = (st.st_mode & S_IFMT) == S_IFDIR
                let isSymlink = (st.st_mode & S_IFMT) == S_IFLNK
                let parent = (path as NSString).deletingLastPathComponent
                let name = (path as NSString).lastPathComponent
                guard !name.isEmpty else { continue }
                if !config.includeHiddenFiles && name.hasPrefix(".") { continue }

                let entry = FileEntry(
                    path: path,
                    name: name,
                    parentPath: parent,
                    isDirectory: isDir && !isSymlink,
                    size: isDir ? 0 : Int64(st.st_size),
                    modifiedAt: TimeInterval(st.st_mtimespec.tv_sec)
                )
                additionsOrUpdates.append(entry)

                // IMPORTANT: With kFSEventStreamCreateFlagFileEvents, FSEvents already sends individual events
                // for every new/modified file! NEVER recursively scan an already-indexed parent directory when
                // its mtime changes — ONLY scan inside a brand-new renamed-in directory (or MustScanSubDirs),
                // capped to 4,000 entries so the FSEvents serial queue NEVER stalls!
                let isBrandNewDir = isDir && !isSymlink && !Self.isSkippedBundle(name) && (knownPathsSnapshot[path] == nil)
                let needsSubtree = isBrandNewDir && ((flags & (renamedFlag | mustScanFlag)) != 0)
                if needsSubtree {
                    var subCount = 0
                    Self.scanDirectoryBFS(
                        root: path,
                        config: config,
                        isCancelled: { subCount >= 4000 }
                    ) { batch in
                        additionsOrUpdates.append(contentsOf: batch)
                        subCount += batch.count
                    }
                }
            } else {
                removals.append(path)
                removedDirPrefixes.append(path + "/")
            }
        }

        guard !additionsOrUpdates.isEmpty || !removals.isEmpty else {
            if sawHistoryDone || maxSeenId > 0 {
                scheduleSaveCacheToDisk()
            }
            return
        }

        lock.lock()
        let removalSet = Set(removals)
        if !removalSet.isEmpty {
            for r in removalSet {
                liveAdditionsDuringScan.removeValue(forKey: r)
            }
            entries.removeAll { item in
                if removalSet.contains(item.path) { return true }
                for prefix in removedDirPrefixes where item.path.hasPrefix(prefix) {
                    return true
                }
                return false
            }
            pathToIndex.removeAll(keepingCapacity: true)
            for (idx, item) in entries.enumerated() {
                pathToIndex[item.path] = idx
            }
        }

        // Ensure pathToIndex is populated if this arrived before initial pathToIndex build
        if pathToIndex.isEmpty && !entries.isEmpty {
            var dict: [String: Int] = Dictionary(minimumCapacity: entries.count + additionsOrUpdates.count)
            for (idx, item) in entries.enumerated() {
                dict[item.path] = idx
            }
            pathToIndex = dict
        }

        for item in additionsOrUpdates {
            deletedTombstones.remove(item.path)
            if isIndexing {
                liveAdditionsDuringScan[item.path] = item
            }
            if let existingIdx = pathToIndex[item.path], existingIdx < entries.count {
                entries[existingIdx] = item
            } else {
                pathToIndex[item.path] = entries.count
                entries.append(item)
            }
        }
        lock.unlock()

        notifyStats()
        scheduleSaveCacheToDisk()
    }

    // MARK: - Zero-lstat High-Speed BFS POSIX Scanner

    private struct TopLevelDiscovery {
        let rootEntries: [FileEntry]
        let fastDirs: [String]
        let tccDirs: [String]
    }

    private static func discoverTopLevel(config: IndexConfig, isCancelled: () -> Bool) -> TopLevelDiscovery {
        var rootEntries: [FileEntry] = []
        var fastDirs: [String] = []
        var tccDirs: [String] = []

        for rawRoot in config.roots {
            let root = (rawRoot as NSString).standardizingPath
            guard let dir = opendir(root) else { continue }
            defer { closedir(dir) }

            while let direntPtr = readdir(dir) {
                if isCancelled() { return TopLevelDiscovery(rootEntries: [], fastDirs: [], tccDirs: []) }
                guard let name = decodeDirentName(direntPtr) else { continue }
                if name == "." || name == ".." { continue }
                if config.excludedNames.contains(name) { continue }
                if !config.includeHiddenFiles && name.hasPrefix(".") { continue }

                let childPath = root == "/" ? "/\(name)" : "\(root)/\(name)"
                if isExcludedSubpath(childPath, config: config) { continue }

                let (isDir, isSymlink) = classifyDirent(direntPtr, path: childPath)

                rootEntries.append(FileEntry(
                    path: childPath,
                    name: name,
                    parentPath: root,
                    isDirectory: isDir && !isSymlink,
                    size: 0,
                    modifiedAt: 0
                ))

                if isDir && !isSymlink && !isSkippedBundle(name) {
                    if tccProtectedNames.contains(name) {
                        tccDirs.append(childPath)
                    } else {
                        fastDirs.append(childPath)
                    }
                }
            }
        }

        return TopLevelDiscovery(rootEntries: rootEntries, fastDirs: fastDirs, tccDirs: tccDirs)
    }

    private static func listSingleDirectory(dirPath: String, config: IndexConfig) -> ([FileEntry], [String]) {
        var items: [FileEntry] = []
        var subDirs: [String] = []
        guard let dir = opendir(dirPath) else { return ([], []) }
        defer { closedir(dir) }

        while let direntPtr = readdir(dir) {
            guard let name = decodeDirentName(direntPtr) else { continue }
            if name == "." || name == ".." { continue }
            if config.excludedNames.contains(name) { continue }
            if !config.includeHiddenFiles && name.hasPrefix(".") { continue }

            let childPath = dirPath == "/" ? "/\(name)" : "\(dirPath)/\(name)"
            if isExcludedSubpath(childPath, config: config) { continue }

            let (isDir, isSymlink) = classifyDirent(direntPtr, path: childPath)
            items.append(FileEntry(
                path: childPath,
                name: name,
                parentPath: dirPath,
                isDirectory: isDir && !isSymlink,
                size: 0,
                modifiedAt: 0
            ))
            if isDir && !isSymlink && !isSkippedBundle(name) {
                subDirs.append(childPath)
            }
        }
        return (items, subDirs)
    }

    /// Breadth-first scan using `dirent.d_type` directly (zero `lstat` syscalls -> ~15x faster on APFS!).
    private static func scanDirectoryBFS(
        root: String,
        config: IndexConfig,
        isCancelled: () -> Bool,
        onBatch: ([FileEntry]) -> Void
    ) {
        var queue: [String] = [root]
        var head = 0
        var batch: [FileEntry] = []
        batch.reserveCapacity(4096)
        var checkCounter = 0

        while head < queue.count {
            let currentDir = queue[head]
            head += 1

            if head > 4096 && head * 2 >= queue.count {
                queue.removeFirst(head)
                head = 0
            }

            checkCounter &+= 1
            if checkCounter & 0x3F == 0, isCancelled() { return }

            guard let dir = opendir(currentDir) else { continue }

            while let direntPtr = readdir(dir) {
                guard let name = decodeDirentName(direntPtr) else { continue }
                if name == "." || name == ".." { continue }
                if config.excludedNames.contains(name) { continue }
                if !config.includeHiddenFiles && name.hasPrefix(".") { continue }

                let childPath = currentDir == "/" ? "/\(name)" : "\(currentDir)/\(name)"
                if isExcludedSubpath(childPath, config: config) { continue }

                let (isDir, isSymlink) = classifyDirent(direntPtr, path: childPath)

                batch.append(FileEntry(
                    path: childPath,
                    name: name,
                    parentPath: currentDir,
                    isDirectory: isDir && !isSymlink,
                    size: 0,
                    modifiedAt: 0
                ))

                if isDir && !isSymlink && !isSkippedBundle(name) {
                    queue.append(childPath)
                }

                if batch.count >= 4096 {
                    onBatch(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }
            closedir(dir)
        }

        if !batch.isEmpty {
            onBatch(batch)
        }
    }

    @inline(__always)
    private static func classifyDirent(_ ptr: UnsafeMutablePointer<dirent>, path: String) -> (isDir: Bool, isSymlink: Bool) {
        let dType = Int32(ptr.pointee.d_type)
        if dType == DT_DIR {
            return (true, false)
        }
        if dType == DT_REG {
            return (false, false)
        }
        if dType == DT_LNK {
            return (false, true)
        }
        if dType == DT_UNKNOWN {
            var st = stat()
            if lstat(path, &st) == 0 {
                let mode = st.st_mode & S_IFMT
                return (mode == S_IFDIR, mode == S_IFLNK)
            }
        }
        return (false, false)
    }

    @inline(__always)
    private static func isSkippedBundle(_ name: String) -> Bool {
        guard name.contains(".") else { return false }
        let lower = name.lowercased()
        for suffix in skippedBundleSuffixes where lower.hasSuffix(suffix) {
            return true
        }
        return false
    }

    @inline(__always)
    private static func decodeDirentName(_ ptr: UnsafeMutablePointer<dirent>) -> String? {
        let nameLen = Int(ptr.pointee.d_namlen)
        guard nameLen > 0 else { return nil }
        return withUnsafePointer(to: &ptr.pointee.d_name) { namePtr in
            namePtr.withMemoryRebound(to: UInt8.self, capacity: nameLen) { buf in
                String(decoding: UnsafeBufferPointer(start: buf, count: nameLen), as: UTF8.self)
            }
        }
    }

    private static func isExcludedPath(_ path: String, config: IndexConfig) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        for (idx, comp) in components.enumerated() {
            if config.excludedNames.contains(comp) { return true }
            if !config.includeHiddenFiles && comp.hasPrefix(".") { return true }
            // Skip files nested inside bundles (.app, .framework, .xcodeproj, etc.), matching full BFS scan
            if idx < components.count - 1 && isSkippedBundle(comp) { return true }
        }
        return isExcludedSubpath(path, config: config)
    }

    private static func isExcludedSubpath(_ path: String, config: IndexConfig) -> Bool {
        for sub in config.excludedSubpaths where !sub.isEmpty {
            if path.hasSuffix("/" + sub) || path.contains("/" + sub + "/") {
                return true
            }
        }
        return false
    }

    // MARK: - Fast Disk Cache Persistence

    private static var cacheFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("QuickFind", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("index_v1.bin")
    }

    private static var checkpointMetaURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("QuickFind", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("index_meta.json")
    }

    private func loadCheckpointMetaFromDisk() -> IndexCheckpointMeta? {
        guard let data = try? Data(contentsOf: Self.checkpointMetaURL) else { return nil }
        return try? JSONDecoder().decode(IndexCheckpointMeta.self, from: data)
    }

    private func scheduleSaveCacheToDisk() {
        persistenceQueue.async { [weak self] in
            guard let self = self else { return }
            self.pendingPersistWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.saveCacheToDisk()
            }
            self.pendingPersistWorkItem = work
            self.persistenceQueue.asyncAfter(deadline: .now() + 1.0, execute: work)
        }
    }

    private func saveCacheToDisk() {
        lock.lock()
        let snapshot = entries
        let cfg = currentConfig
        let evId = max(lastEventId, FSEventsWatcher.currentKernelEventId())
        lastEventId = evId
        lock.unlock()

        var data = Data()
        data.reserveCapacity(snapshot.count * 96)

        var magic: UInt32 = 0x5146_4931 // "QFI1"
        var count = UInt32(snapshot.count)
        data.append(Data(bytes: &magic, count: 4))
        data.append(Data(bytes: &count, count: 4))

        for entry in snapshot {
            let pathBytes = Array(entry.path.utf8)
            var pathLen = UInt16(min(pathBytes.count, Int(UInt16.max)))
            var flags: UInt8 = entry.isDirectory ? 1 : 0
            var size = entry.size
            var mtime = entry.modifiedAt

            data.append(Data(bytes: &pathLen, count: 2))
            data.append(Data(bytes: &flags, count: 1))
            data.append(Data(bytes: &size, count: 8))
            data.append(Data(bytes: &mtime, count: 8))
            data.append(contentsOf: pathBytes.prefix(Int(pathLen)))
        }

        try? data.write(to: Self.cacheFileURL, options: .atomic)

        let meta = IndexCheckpointMeta(
            lastEventId: evId,
            roots: cfg.roots,
            excludedNames: Array(cfg.excludedNames).sorted(),
            excludedSubpaths: cfg.excludedSubpaths,
            includeHiddenFiles: cfg.includeHiddenFiles,
            savedAt: Date()
        )
        if let metaData = try? JSONEncoder().encode(meta) {
            try? metaData.write(to: Self.checkpointMetaURL, options: .atomic)
        }
    }

    @discardableResult
    private func loadCacheFromDisk() -> Bool {
        guard let data = try? Data(contentsOf: Self.cacheFileURL), data.count >= 8 else {
            return false
        }

        var loaded: [FileEntry] = []
        let ok: Bool = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            let magic = base.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            guard magic == 0x5146_4931 else { return false }
            let count = Int(base.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
            loaded.reserveCapacity(count)

            var offset = 8
            let limit = rawBuf.count
            for _ in 0..<count {
                guard offset + 19 <= limit else { break }
                let pathLen = Int(base.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                let flags = base.loadUnaligned(fromByteOffset: offset + 2, as: UInt8.self)
                let size = base.loadUnaligned(fromByteOffset: offset + 3, as: Int64.self)
                let mtime = base.loadUnaligned(fromByteOffset: offset + 11, as: TimeInterval.self)
                offset += 19
                guard offset + pathLen <= limit else { break }

                let pathPtr = base.advanced(by: offset).assumingMemoryBound(to: UInt8.self)
                let path = String(decoding: UnsafeBufferPointer(start: pathPtr, count: pathLen), as: UTF8.self)
                offset += pathLen

                let nsPath = path as NSString
                let name = nsPath.lastPathComponent
                let parent = nsPath.deletingLastPathComponent
                loaded.append(FileEntry(
                    path: path,
                    name: name,
                    parentPath: parent,
                    isDirectory: (flags & 1) != 0,
                    size: size,
                    modifiedAt: mtime
                ))
            }
            return true
        }

        guard ok, !loaded.isEmpty else { return false }

        var lookup: [String: Int] = Dictionary(minimumCapacity: loaded.count)
        for (idx, item) in loaded.enumerated() {
            lookup[item.path] = idx
        }

        lock.lock()
        entries = loaded
        pathToIndex = lookup
        lock.unlock()
        return true
    }

    private func notifyStats() {
        let stats = currentStats()
        onStatsChanged?(stats)
    }
}
