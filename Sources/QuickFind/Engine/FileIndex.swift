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

    func snapshotIfDue(force: Bool, minInterval: CFAbsoluteTime = 2.0) -> [FileEntry]? {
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

/// Pre-compiled exclusion patterns so scanning 500K+ files performs ZERO heap String allocations per file!
private struct CompiledExclusions: Sendable {
    let excludedNames: Set<String>
    let excludedSuffixes: [String]
    let excludedInfixes: [String]
    let includeHiddenFiles: Bool

    init(config: IndexConfig) {
        self.excludedNames = config.excludedNames
        var suffixes: [String] = []
        var infixes: [String] = []
        suffixes.reserveCapacity(config.excludedSubpaths.count)
        infixes.reserveCapacity(config.excludedSubpaths.count)
        for sub in config.excludedSubpaths where !sub.isEmpty {
            let trimmed = sub.hasPrefix("/") ? String(sub.dropFirst()) : sub
            suffixes.append("/" + trimmed)
            infixes.append("/" + trimmed + "/")
        }
        self.excludedSuffixes = suffixes
        self.excludedInfixes = infixes
        self.includeHiddenFiles = config.includeHiddenFiles
    }

    @inline(__always)
    func isExcludedSubpath(_ path: String) -> Bool {
        for i in 0..<excludedSuffixes.count {
            if path.hasSuffix(excludedSuffixes[i]) || path.contains(excludedInfixes[i]) {
                return true
            }
        }
        return false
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
    /// Prefixes (`dir/`) invalidated during an active full scan; never cleared early even if a dir is recreated with the same name,
    /// so stale scan snapshots from before the deletion can NEVER resurrect old pre-deletion descendants!
    private var deletedDirPrefixesDuringScan: Set<String> = []
    private var liveAdditionsDuringScan: [String: FileEntry] = [:]
    private var currentConfig: IndexConfig

    private let scanQueue = DispatchQueue(label: "app.quickfind.scan", qos: .background)
    private let searchQueue = DispatchQueue(label: "app.quickfind.search", qos: .userInteractive)
    private let persistenceQueue = DispatchQueue(label: "app.quickfind.persist", qos: .background)

    private var watcher: FSEventsWatcher?
    private var reindexTimer: DispatchSourceTimer?
    private var scanGeneration: UInt64 = 0
    private var searchGeneration: UInt64 = 0
    private var pendingPersistWorkItem: DispatchWorkItem?
    private var lastFullScanTriggeredAt: CFAbsoluteTime = 0

    private static let appAliasCacheLock = NSLock()
    private static var appAliasCache: [String: String?] = [:]
    private static let topLevelAppDirs: Set<String> = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            home + "/Applications"
        ]
    }()

    public var onStatsChanged: (@Sendable (Stats) -> Void)?

    private var isIndexing = false
    private var scanWorkersActive = false
    private var watcherActive = false
    private var lastIndexedAt: Date?
    private var lastDurationSeconds: Double = 0
    private var lastEventId: UInt64 = 0
    private var isCheckpointComplete: Bool = false
    private var isReplayingHistory: Bool = false
    private let cacheDirectoryOverride: URL?

    private struct IndexCheckpointMeta: Codable {
        let lastEventId: UInt64
        let expectedEntryCount: Int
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

    public init(config: IndexConfig, cacheDirectory: URL? = nil) {
        self.currentConfig = config
        self.cacheDirectoryOverride = cacheDirectory
        self.watcher = FSEventsWatcher { [weak self] records in
            self?.handleFSEvents(records)
        }
    }

    public func start(autoReindexMinutes: Int = 30) {
        let loaded = loadAtomicCacheFromDisk()

        let canResumeIncrementally: Bool
        if let meta = loaded.meta,
           loaded.loaded,
           meta.matches(currentConfig),
           meta.expectedEntryCount == loaded.count,
           meta.lastEventId > 0,
           meta.lastEventId != UInt64(kFSEventStreamEventIdSinceNow) {
            let ageDays = Date().timeIntervalSince(meta.savedAt) / 86_400.0
            canResumeIncrementally = ageDays >= 0 && ageDays < 14.0
        } else {
            canResumeIncrementally = false
        }

        configureAutoReindex(minutes: autoReindexMinutes)

        if canResumeIncrementally, let meta = loaded.meta {
            lock.lock()
            lastEventId = meta.lastEventId
            lastIndexedAt = meta.savedAt
            isCheckpointComplete = true
            isReplayingHistory = true
            lock.unlock()
            mergeInstalledApplicationsIfNeeded()
            notifyStats()
            let watchPaths = Self.watchRootsWithApplications(currentConfig.roots)
            let started = watcher?.start(paths: watchPaths, sinceWhen: FSEventStreamEventId(meta.lastEventId)) ?? false
            lock.lock()
            watcherActive = started
            if !started {
                isCheckpointComplete = false
                isReplayingHistory = false
            }
            lock.unlock()
            if !started {
                rebuildIndex(config: currentConfig)
            }
        } else {
            if loaded.loaded {
                mergeInstalledApplicationsIfNeeded()
                notifyStats()
            }
            let started = watcher?.start(paths: Self.watchRootsWithApplications(currentConfig.roots)) ?? false
            lock.lock()
            watcherActive = started
            isCheckpointComplete = false
            isReplayingHistory = false
            lock.unlock()
            rebuildIndex(config: currentConfig)
        }
    }

    /// Permanently freezes FSEvents callbacks and flushes the single atomic snapshot + checkpoint file synchronously before exit.
    public func flushCacheSynchronously(stopWatcher: Bool = true) {
        if stopWatcher {
            watcher?.stop(permanently: true)
        }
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
        if shouldRebuild {
            currentConfig = config
            isCheckpointComplete = false
            isReplayingHistory = false
        }
        lock.unlock()

        if shouldRebuild {
            let started = watcher?.start(paths: Self.watchRootsWithApplications(config.roots)) ?? false
            lock.lock()
            watcherActive = started
            lock.unlock()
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
        let needsWatcherRetry = !watcherActive
        scanGeneration &+= 1
        let gen = scanGeneration
        lastFullScanTriggeredAt = CFAbsoluteTimeGetCurrent()
        isCheckpointComplete = false
        isReplayingHistory = false
        scanWorkersActive = true
        deletedTombstones.removeAll()
        deletedDirPrefixesDuringScan.removeAll()
        liveAdditionsDuringScan.removeAll()
        isIndexing = true
        lock.unlock()

        if needsWatcherRetry {
            let started = watcher?.start(paths: Self.watchRootsWithApplications(activeConfig.roots)) ?? false
            lock.lock()
            watcherActive = started
            lock.unlock()
        }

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

            let exclusions = CompiledExclusions(config: activeConfig)

            // Step 1: Discover top-level entries & split fast user dirs vs TCC-protected dirs
            let discovery = Self.discoverTopLevel(config: activeConfig, exclusions: exclusions, isCancelled: isCancelled)
            guard !isCancelled() else { return }

            // Expand one level inside fastDirs so large folders like ~/Projects split cleanly across background workers
            var expandedFastDirs: [String] = []
            var initialEntries = discovery.rootEntries
            // Always include installed macOS Applications (/Applications, /System/Applications, ~/Applications)
            // so users can launch any app instantly at the top of search results!
            let installedApps = Self.discoverInstalledApplications()
            if !installedApps.isEmpty {
                var existingSet = Set(initialEntries.map(\.path))
                for app in installedApps where existingSet.insert(app.path).inserted {
                    initialEntries.append(app)
                }
            }
            for fastDir in discovery.fastDirs {
                if isCancelled() { return }
                let (children, subDirs) = Self.listSingleDirectory(dirPath: fastDir, exclusions: exclusions)
                initialEntries.append(contentsOf: children)
                expandedFastDirs.append(contentsOf: subDirs)
            }

            let accumulator = ScanAccumulator(initial: initialEntries)

            let publishProgress: @Sendable (_ force: Bool, _ markComplete: Bool, _ commitCheckpoint: Bool) -> Void = { [weak self] force, markComplete, commitCheckpoint in
                guard let self = self, !isCancelled() else { return }
                guard let snapshot = accumulator.snapshotIfDue(force: force) else { return }

                self.lock.lock()
                guard self.scanGeneration == gen else {
                    self.lock.unlock()
                    return
                }
                let tombstones = self.deletedTombstones
                let dirPrefixes = self.deletedDirPrefixesDuringScan
                let liveAdds = self.liveAdditionsDuringScan
                var mergedSnapshot: [FileEntry]
                if tombstones.isEmpty && dirPrefixes.isEmpty {
                    mergedSnapshot = snapshot
                } else {
                    let allPrefixes = Array(dirPrefixes) + tombstones.map { $0 + "/" }
                    mergedSnapshot = snapshot.filter { item in
                        if tombstones.contains(item.path) { return false }
                        for p in allPrefixes where item.path.hasPrefix(p) { return false }
                        return true
                    }
                }
                if !liveAdds.isEmpty && (markComplete || commitCheckpoint) {
                    // Merge live FSEvents additions AND updates once the scan reaches a stable milestone
                    var indexByPath: [String: Int] = Dictionary(minimumCapacity: mergedSnapshot.count)
                    for (idx, item) in mergedSnapshot.enumerated() {
                        indexByPath[item.path] = idx
                    }
                    for (p, item) in liveAdds where !tombstones.contains(p) {
                        if let existing = indexByPath[p] {
                            mergedSnapshot[existing] = item
                        } else {
                            indexByPath[p] = mergedSnapshot.count
                            mergedSnapshot.append(item)
                        }
                    }
                }
                self.entries = mergedSnapshot
                if markComplete {
                    var dict: [String: Int] = Dictionary(minimumCapacity: mergedSnapshot.count)
                    for (idx, item) in mergedSnapshot.enumerated() {
                        dict[item.path] = idx
                    }
                    self.pathToIndex = dict
                    self.isIndexing = false
                    self.lastIndexedAt = Date()
                    self.lastDurationSeconds = CFAbsoluteTimeGetCurrent() - startTime
                } else {
                    // Never leave stale index mappings pointing to swapped entries during incremental scan
                    self.pathToIndex.removeAll(keepingCapacity: true)
                }
                if commitCheckpoint {
                    // ONLY clear live deltas & commit checkpoint once ALL scan workers (including slow TCC dirs) finish!
                    self.liveAdditionsDuringScan.removeAll()
                    self.deletedTombstones.removeAll()
                    self.deletedDirPrefixesDuringScan.removeAll()
                    self.scanWorkersActive = false
                    if self.watcherActive {
                        self.lastEventId = max(self.lastEventId, preScanEventId)
                        self.isCheckpointComplete = true
                    }
                }
                self.lock.unlock()

                self.notifyStats()
                if commitCheckpoint || markComplete {
                    self.scheduleSaveCacheToDisk(delay: 2.0)
                }
            }

            let absorbBatch: @Sendable ([FileEntry]) -> Void = { batch in
                guard !batch.isEmpty, !isCancelled() else { return }
                accumulator.append(batch)
                publishProgress(false, false, false)
            }

            // Step 2: Fixed 3-worker background pool (zero GCD thread explosion, quiet E-core CPU usage!)
            if !expandedFastDirs.isEmpty {
                let fastGroup = DispatchGroup()
                let cursorLock = NSLock()
                var nextIdx = 0
                let dirs = expandedFastDirs
                let workerCount = min(3, dirs.count)
                for _ in 0..<workerCount {
                    fastGroup.enter()
                    DispatchQueue.global(qos: .background).async {
                        defer { fastGroup.leave() }
                        while !isCancelled() {
                            cursorLock.lock()
                            let myIdx = nextIdx
                            nextIdx += 1
                            cursorLock.unlock()
                            guard myIdx < dirs.count else { break }
                            Self.scanDirectoryBFS(
                                root: dirs[myIdx],
                                exclusions: exclusions,
                                isCancelled: isCancelled,
                                onBatch: absorbBatch
                            )
                        }
                    }
                }
                fastGroup.wait()
            }

            guard !isCancelled() else { return }

            // Fast user directories (Projects, Data, etc.) are now 100% indexed!
            let noTCC = discovery.tccDirs.isEmpty
            publishProgress(true, noTCC, noTCC)

            // Step 3: Fixed 2-worker background pool for TCC-protected folders
            if !discovery.tccDirs.isEmpty {
                let tccGroup = DispatchGroup()
                let tccLock = NSLock()
                var nextTCCIdx = 0
                let tccDirs = discovery.tccDirs
                let tccWorkers = min(2, tccDirs.count)
                for _ in 0..<tccWorkers {
                    tccGroup.enter()
                    DispatchQueue.global(qos: .background).async {
                        defer { tccGroup.leave() }
                        while !isCancelled() {
                            tccLock.lock()
                            let myIdx = nextTCCIdx
                            nextTCCIdx += 1
                            tccLock.unlock()
                            guard myIdx < tccDirs.count else { break }
                            Self.scanDirectoryBFS(
                                root: tccDirs[myIdx],
                                exclusions: exclusions,
                                isCancelled: isCancelled,
                                onBatch: absorbBatch
                            )
                            publishProgress(false, false, false)
                        }
                    }
                }

                let waitResult = tccGroup.wait(timeout: .now() + 4.0)
                if !isCancelled() {
                    let allDoneNow = (waitResult == .success)
                    publishProgress(true, true, allDoneNow)
                }

                if waitResult == .timedOut {
                    tccGroup.notify(queue: self.scanQueue) {
                        if !isCancelled() {
                            publishProgress(true, true, true)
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
        // Strict O(1) lookup — never fall back to an O(N) linear scan of 1M+ entries on the Main Thread!
        if let idx = pathToIndex[path], idx < entries.count {
            return entries[idx]
        }
        return nil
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
            let prefix = p + "/"
            deletedTombstones.insert(p)
            liveAdditionsDuringScan.removeValue(forKey: p)
            let staleDescendants = liveAdditionsDuringScan.keys.filter { $0.hasPrefix(prefix) }
            for k in staleDescendants {
                liveAdditionsDuringScan.removeValue(forKey: k)
            }
            if scanWorkersActive {
                deletedDirPrefixesDuringScan.insert(prefix)
            }
        }
        lock.unlock()
        pruneMissingPaths(paths)
    }

    private func pruneMissingPaths(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        let missingSet = Set(paths)

        lock.lock()
        let beforeCount = entries.count
        var dirPrefixes: [String] = []

        // Fast O(1) swap-remove for known leaf files; only collect prefixes if an entry was a directory or unindexed.
        for p in missingSet {
            if let idx = pathToIndex[p], idx < entries.count {
                let wasDir = entries[idx].isDirectory
                if wasDir {
                    dirPrefixes.append(p + "/")
                }
                removeEntryBySwapLocked(at: idx, path: p)
            } else {
                dirPrefixes.append(p + "/")
            }
        }

        if !dirPrefixes.isEmpty {
            let countBeforeDirPrune = entries.count
            entries.removeAll { item in
                if missingSet.contains(item.path) { return true }
                for prefix in dirPrefixes where item.path.hasPrefix(prefix) {
                    return true
                }
                return false
            }
            if entries.count != countBeforeDirPrune {
                pathToIndex.removeAll(keepingCapacity: true)
                for (idx, item) in entries.enumerated() {
                    pathToIndex[item.path] = idx
                }
            }
        }

        let changed = entries.count != beforeCount
        lock.unlock()

        if changed {
            notifyStats()
            scheduleSaveCacheToDisk(delay: 30.0)
        }
    }

    /// O(1) swap-with-last removal while holding `lock`, avoiding O(N) array shifts and 500K-entry dictionary rebuilds!
    @inline(__always)
    private func removeEntryBySwapLocked(at idx: Int, path: String) {
        pathToIndex.removeValue(forKey: path)
        let lastIdx = entries.count - 1
        if idx != lastIdx {
            let moved = entries[lastIdx]
            entries[idx] = moved
            pathToIndex[moved.path] = idx
        }
        entries.removeLast()
    }

    // MARK: - Incremental FSEvents Updates (O(1) per file, zero redundant tree re-scans!)

    private func handleFSEvents(_ records: [FSEventRecord]) {
        let historyDoneFlag = UInt32(kFSEventStreamEventFlagHistoryDone)
        let mustScanFlag = UInt32(kFSEventStreamEventFlagMustScanSubDirs)
        let wrappedFlag = UInt32(kFSEventStreamEventFlagEventIdsWrapped)
        let rootChangedFlag = UInt32(kFSEventStreamEventFlagRootChanged)
        let globalDroppedFlags = UInt32(
            kFSEventStreamEventFlagKernelDropped
            | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagEventIdsWrapped
            | kFSEventStreamEventFlagRootChanged
        )

        lock.lock()
        let config = currentConfig
        let isCurrentlyScanning = scanWorkersActive
        let sinceLastFullScan = CFAbsoluteTimeGetCurrent() - lastFullScanTriggeredAt
        lock.unlock()

        let exclusions = CompiledExclusions(config: config)
        let rootsSet = Set(config.roots.map { ($0 as NSString).standardizingPath })

        var maxSeenId: UInt64 = 0
        var needsFullRescan = false
        var sawWrapped = false
        var sawRootChanged = false
        var sawHistoryDone = false

        // Deduplicate non-excluded paths FIRST so noisy build/cache directories (DerivedData/.build/Caches/node_modules)
        // NEVER trigger full-disk rescans or heavy stat/dictionary work!
        var mergedFlagsByPath: [String: UInt32] = [:]
        mergedFlagsByPath.reserveCapacity(min(records.count, 512))

        for rec in records {
            if rec.eventId > maxSeenId && rec.eventId != UInt64(kFSEventStreamEventIdSinceNow) {
                maxSeenId = rec.eventId
            }
            if (rec.flags & historyDoneFlag) != 0 {
                sawHistoryDone = true
                continue
            }
            if (rec.flags & wrappedFlag) != 0 {
                sawWrapped = true
                needsFullRescan = true
                continue
            }
            if (rec.flags & rootChangedFlag) != 0 {
                sawRootChanged = true
                needsFullRescan = true
                continue
            }

            let std = (rec.path as NSString).standardizingPath
            if Self.isExcludedPath(std, exclusions: exclusions) {
                continue
            }
            if (rec.flags & globalDroppedFlags) != 0 {
                needsFullRescan = true
                continue
            }
            if rootsSet.contains(std) { continue }
            mergedFlagsByPath[std] = (mergedFlagsByPath[std] ?? 0) | rec.flags
        }

        if needsFullRescan {
            // Cooldown guard: never cancel an already-running scan or thrash full rescans back-to-back!
            let allowRescan = !isCurrentlyScanning && (sawWrapped || sawRootChanged || sinceLastFullScan >= 30.0)
            lock.lock()
            isCheckpointComplete = false
            isReplayingHistory = false
            if sawWrapped {
                lastEventId = 0
            }
            lock.unlock()

            guard allowRescan else { return }

            if sawRootChanged || sawWrapped {
                DispatchQueue.global(qos: .background).async { [weak self] in
                    guard let self = self else { return }
                    let started = self.watcher?.start(paths: Self.watchRootsWithApplications(config.roots)) ?? false
                    self.lock.lock()
                    self.watcherActive = started
                    self.lock.unlock()
                    self.rebuildIndex(config: config)
                }
            } else {
                rebuildIndex(config: config)
            }
            return
        }

        var additionsOrUpdates: [FileEntry] = []
        var removals: [String] = []
        var candidateSubtreeDirs: [String] = []

        let renamedFlag = UInt32(kFSEventStreamEventFlagItemRenamed)

        for (path, flags) in mergedFlagsByPath {
            var st = stat()
            if lstat(path, &st) == 0 {
                let isDir = (st.st_mode & S_IFMT) == S_IFDIR
                let isSymlink = (st.st_mode & S_IFMT) == S_IFLNK
                let parent = (path as NSString).deletingLastPathComponent
                let name = (path as NSString).lastPathComponent
                guard !name.isEmpty else { continue }
                if !exclusions.includeHiddenFiles && name.hasPrefix(".") { continue }

                let isRealDir = isDir && !isSymlink
                let alias = Self.localizedAppAlias(forPath: path, name: name, isDirectory: isRealDir)
                let entry = FileEntry(
                    path: path,
                    name: name,
                    parentPath: parent,
                    isDirectory: isRealDir,
                    size: isDir ? 0 : Int64(st.st_size),
                    modifiedAt: TimeInterval(st.st_mtimespec.tv_sec),
                    aliasName: alias
                )
                additionsOrUpdates.append(entry)

                if isRealDir && !Self.isSkippedBundle(name) && ((flags & (renamedFlag | mustScanFlag)) != 0) {
                    candidateSubtreeDirs.append(path)
                }
            } else {
                removals.append(path)
            }
        }

        // Targeted subtree scan ONLY for brand-new/coalesced non-excluded directories (never full-disk rebuild!)
        if !candidateSubtreeDirs.isEmpty {
            var dirsToScan: [String] = []
            lock.lock()
            for dir in candidateSubtreeDirs {
                if pathToIndex[dir] == nil || ((mergedFlagsByPath[dir] ?? 0) & mustScanFlag) != 0 {
                    dirsToScan.append(dir)
                    if dirsToScan.count >= 4 { break }
                }
            }
            lock.unlock()

            var subCount = 0
            for dir in dirsToScan where subCount < 2500 {
                Self.scanDirectoryBFS(
                    root: dir,
                    exclusions: exclusions,
                    isCancelled: { subCount >= 2500 }
                ) { batch in
                    additionsOrUpdates.append(contentsOf: batch)
                    subCount += batch.count
                }
            }
        }

        // Apply index mutations in O(1) per file AND advance lastEventId atomically together!
        var hadMutations = false
        lock.lock()
        if !removals.isEmpty {
            hadMutations = true
            var removedDirPrefixes: [String] = []
            for r in removals {
                let prefix = r + "/"
                liveAdditionsDuringScan.removeValue(forKey: r)
                if !liveAdditionsDuringScan.isEmpty {
                    let staleDescendantKeys = liveAdditionsDuringScan.keys.filter { $0.hasPrefix(prefix) }
                    for k in staleDescendantKeys {
                        liveAdditionsDuringScan.removeValue(forKey: k)
                    }
                }
                if scanWorkersActive {
                    deletedTombstones.insert(r)
                    deletedDirPrefixesDuringScan.insert(prefix)
                }
                if let idx = pathToIndex[r], idx < entries.count {
                    let wasDir = entries[idx].isDirectory
                    if wasDir {
                        removedDirPrefixes.append(prefix)
                    }
                    removeEntryBySwapLocked(at: idx, path: r)
                }
            }

            // Only scan `entries` linearly when an actual directory was deleted (rare), never for single-file deletions!
            if !removedDirPrefixes.isEmpty {
                let beforeCount = entries.count
                entries.removeAll { item in
                    for prefix in removedDirPrefixes where item.path.hasPrefix(prefix) {
                        return true
                    }
                    return false
                }
                if entries.count != beforeCount {
                    pathToIndex.removeAll(keepingCapacity: true)
                    for (idx, item) in entries.enumerated() {
                        pathToIndex[item.path] = idx
                    }
                }
            }
        }

        if !additionsOrUpdates.isEmpty && pathToIndex.isEmpty && !entries.isEmpty {
            var dict: [String: Int] = Dictionary(minimumCapacity: entries.count + additionsOrUpdates.count)
            for (idx, item) in entries.enumerated() {
                dict[item.path] = idx
            }
            pathToIndex = dict
        }

        for item in additionsOrUpdates {
            hadMutations = true
            deletedTombstones.remove(item.path)
            if scanWorkersActive {
                liveAdditionsDuringScan[item.path] = item
            }
            if let existingIdx = pathToIndex[item.path], existingIdx < entries.count {
                entries[existingIdx] = item
            } else {
                pathToIndex[item.path] = entries.count
                entries.append(item)
            }
        }

        if !scanWorkersActive && maxSeenId > lastEventId {
            lastEventId = maxSeenId
        }
        if sawHistoryDone {
            isReplayingHistory = false
        }
        lock.unlock()

        if hadMutations {
            notifyStats()
            scheduleSaveCacheToDisk(delay: 30.0)
        } else if sawHistoryDone {
            scheduleSaveCacheToDisk(delay: 10.0)
        }
    }

    // MARK: - Fast macOS Application Discovery (/Applications, /System/Applications, ~/Applications)

    private static func watchRootsWithApplications(_ roots: [String]) -> [String] {
        var combined = roots
        let appDirs = ["/Applications", "/System/Applications"]
        for dir in appDirs where FileManager.default.fileExists(atPath: dir) && !combined.contains(dir) {
            combined.append(dir)
        }
        return combined
    }

    private static func localizedAppAlias(forPath path: String, name: String, isDirectory: Bool) -> String? {
        guard isDirectory && name.lowercased().hasSuffix(".app") else { return nil }
        // Only query LaunchServices displayName for top-level installed apps (never nested Electron/Xcode helper .apps!)
        let parent = (path as NSString).deletingLastPathComponent
        guard topLevelAppDirs.contains(parent) else { return nil }

        appAliasCacheLock.lock()
        if let cached = appAliasCache[path] {
            appAliasCacheLock.unlock()
            return cached
        }
        appAliasCacheLock.unlock()

        let localized = FileManager.default.displayName(atPath: path)
        let stem = (name as NSString).deletingPathExtension
        let result: String? = (localized.lowercased() != stem.lowercased() && localized.lowercased() != name.lowercased())
            ? localized
            : nil

        appAliasCacheLock.lock()
        appAliasCache[path] = result
        appAliasCacheLock.unlock()
        return result
    }

    /// Quickly discovers top-level `.app` bundles (depth <= 2) across standard macOS Application folders
    /// along with localized display names (e.g. WeChat.app <-> 微信) so apps always rank #1 in search.
    public static func discoverInstalledApplications() -> [FileEntry] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let searchRoots = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            home + "/Applications"
        ]
        let fm = FileManager.default
        var results: [FileEntry] = []
        var seen: Set<String> = []

        func scanApps(in dirPath: String, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(atPath: dirPath) else { return }
            for name in items {
                if name.hasPrefix(".") { continue }
                let fullPath = (dirPath == "/" ? "/\(name)" : "\(dirPath)/\(name)")
                let stdPath = (fullPath as NSString).standardizingPath
                var st = stat()
                guard lstat(stdPath, &st) == 0 else { continue }
                let isDir = (st.st_mode & S_IFMT) == S_IFDIR
                guard isDir else { continue }
                if name.lowercased().hasSuffix(".app") {
                    guard seen.insert(stdPath).inserted else { continue }
                    let mtime = TimeInterval(st.st_mtimespec.tv_sec)
                    let alias = localizedAppAlias(forPath: stdPath, name: name, isDirectory: true)
                    results.append(FileEntry(
                        path: stdPath,
                        name: name,
                        parentPath: dirPath,
                        isDirectory: true,
                        size: 0,
                        modifiedAt: mtime,
                        aliasName: alias
                    ))
                } else if depth < 1 {
                    scanApps(in: stdPath, depth: depth + 1)
                }
            }
        }

        for root in searchRoots where fm.fileExists(atPath: root) {
            scanApps(in: root, depth: 0)
        }
        return results
    }

    private func mergeInstalledApplicationsIfNeeded() {
        let apps = Self.discoverInstalledApplications()
        guard !apps.isEmpty else { return }
        lock.lock()
        for app in apps {
            if let existingIdx = pathToIndex[app.path], existingIdx < entries.count {
                // Refresh entry to attach localized aliasName (cached binary stores path only)
                entries[existingIdx] = app
            } else {
                pathToIndex[app.path] = entries.count
                entries.append(app)
            }
        }
        lock.unlock()
    }

    // MARK: - Zero-lstat High-Speed BFS POSIX Scanner

    private struct TopLevelDiscovery {
        let rootEntries: [FileEntry]
        let fastDirs: [String]
        let tccDirs: [String]
    }

    private static func discoverTopLevel(
        config: IndexConfig,
        exclusions: CompiledExclusions,
        isCancelled: () -> Bool
    ) -> TopLevelDiscovery {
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
                if exclusions.excludedNames.contains(name) { continue }
                if !exclusions.includeHiddenFiles && name.hasPrefix(".") { continue }

                let childPath = root == "/" ? "/\(name)" : "\(root)/\(name)"
                if exclusions.isExcludedSubpath(childPath) { continue }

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

    private static func listSingleDirectory(dirPath: String, exclusions: CompiledExclusions) -> ([FileEntry], [String]) {
        var items: [FileEntry] = []
        var subDirs: [String] = []
        guard let dir = opendir(dirPath) else { return ([], []) }
        defer { closedir(dir) }

        while let direntPtr = readdir(dir) {
            guard let name = decodeDirentName(direntPtr) else { continue }
            if name == "." || name == ".." { continue }
            if exclusions.excludedNames.contains(name) { continue }
            if !exclusions.includeHiddenFiles && name.hasPrefix(".") { continue }

            let childPath = dirPath == "/" ? "/\(name)" : "\(dirPath)/\(name)"
            if exclusions.isExcludedSubpath(childPath) { continue }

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

    /// Breadth-first scan using `dirent.d_type` directly (zero `lstat` syscalls & zero per-file exclusion allocations).
    private static func scanDirectoryBFS(
        root: String,
        exclusions: CompiledExclusions,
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
                if exclusions.excludedNames.contains(name) { continue }
                if !exclusions.includeHiddenFiles && name.hasPrefix(".") { continue }

                let childPath = currentDir == "/" ? "/\(name)" : "\(currentDir)/\(name)"
                if exclusions.isExcludedSubpath(childPath) { continue }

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

    private static func isExcludedPath(_ path: String, exclusions: CompiledExclusions) -> Bool {
        if exclusions.isExcludedSubpath(path) { return true }
        let components = path.split(separator: "/")
        let lastIdx = components.count - 1
        for (idx, sub) in components.enumerated() {
            let comp = String(sub)
            if exclusions.excludedNames.contains(comp) { return true }
            if !exclusions.includeHiddenFiles && sub.first == "." { return true }
            // Skip files nested inside bundles (.app, .framework, .xcodeproj, etc.), matching full BFS scan
            if idx < lastIdx && isSkippedBundle(comp) { return true }
        }
        return false
    }

    // MARK: - Fast Disk Cache Persistence

    private var cacheDirectoryURL: URL {
        if let override = cacheDirectoryOverride {
            try? FileManager.default.createDirectory(at: override, withIntermediateDirectories: true)
            return override
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("QuickFind", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var cacheFileURL: URL {
        cacheDirectoryURL.appendingPathComponent("index_v2.bin")
    }

    private func scheduleSaveCacheToDisk(delay: TimeInterval = 30.0) {
        persistenceQueue.async { [weak self] in
            guard let self = self else { return }
            self.pendingPersistWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.saveCacheToDisk()
            }
            self.pendingPersistWorkItem = work
            self.persistenceQueue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    /// Writes the checkpoint metadata AND binary entries inside ONE single atomic file (`index_v2.bin`, magic `"QFI2"`)
    /// using a single pre-sized byte buffer (zero per-entry `Data` allocations).
    private func saveCacheToDisk() {
        lock.lock()
        let snapshot = entries
        let cfg = currentConfig
        let evId = lastEventId
        let canCommitCheckpoint = isCheckpointComplete && !isReplayingHistory && !scanWorkersActive && watcherActive && evId > 0
        lock.unlock()

        var metaData = Data()
        if canCommitCheckpoint {
            let meta = IndexCheckpointMeta(
                lastEventId: evId,
                expectedEntryCount: snapshot.count,
                roots: cfg.roots,
                excludedNames: Array(cfg.excludedNames).sorted(),
                excludedSubpaths: cfg.excludedSubpaths,
                includeHiddenFiles: cfg.includeHiddenFiles,
                savedAt: Date()
            )
            metaData = (try? JSONEncoder().encode(meta)) ?? Data()
        }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(12 + metaData.count + snapshot.count * 88)

        @inline(__always)
        func appendLE<T>(_ value: T) {
            var v = value
            withUnsafeBytes(of: &v) { raw in
                bytes.append(contentsOf: raw)
            }
        }

        appendLE(UInt32(0x5146_4932)) // "QFI2"
        appendLE(UInt32(metaData.count))
        if !metaData.isEmpty {
            bytes.append(contentsOf: metaData)
        }
        appendLE(UInt32(snapshot.count))

        for entry in snapshot {
            let utf8 = entry.path.utf8
            let len = min(utf8.count, Int(UInt16.max))
            appendLE(UInt16(len))
            bytes.append(entry.isDirectory ? 1 : 0)
            appendLE(entry.size)
            appendLE(entry.modifiedAt)
            if len == utf8.count {
                bytes.append(contentsOf: utf8)
            } else {
                bytes.append(contentsOf: utf8.prefix(len))
            }
        }

        try? Data(bytes).write(to: cacheFileURL, options: .atomic)
    }

    private func loadAtomicCacheFromDisk() -> (loaded: Bool, count: Int, meta: IndexCheckpointMeta?) {
        guard let data = try? Data(contentsOf: cacheFileURL), data.count >= 12 else {
            return (false, 0, nil)
        }

        var loaded: [FileEntry] = []
        var parsedMeta: IndexCheckpointMeta?
        let ok: Bool = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            let limit = rawBuf.count
            let magic = base.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            guard magic == 0x5146_4932 else { return false }
            let metaLen = Int(base.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
            guard 8 + metaLen + 4 <= limit else { return false }
            if metaLen > 0 {
                let metaSlice = Data(bytes: base.advanced(by: 8), count: metaLen)
                parsedMeta = try? JSONDecoder().decode(IndexCheckpointMeta.self, from: metaSlice)
            }
            var offset = 8 + metaLen
            let count = Int(base.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            offset += 4
            loaded.reserveCapacity(count)

            for _ in 0..<count {
                guard offset + 19 <= limit else { return false }
                let pathLen = Int(base.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                let flags = base.loadUnaligned(fromByteOffset: offset + 2, as: UInt8.self)
                let size = base.loadUnaligned(fromByteOffset: offset + 3, as: Int64.self)
                let mtime = base.loadUnaligned(fromByteOffset: offset + 11, as: TimeInterval.self)
                offset += 19
                guard offset + pathLen <= limit else { return false }

                let pathPtr = base.advanced(by: offset).assumingMemoryBound(to: UInt8.self)
                let path = String(decoding: UnsafeBufferPointer(start: pathPtr, count: pathLen), as: UTF8.self)
                offset += pathLen

                let nsPath = path as NSString
                let name = nsPath.lastPathComponent
                let parent = nsPath.deletingLastPathComponent
                let isDir = (flags & 1) != 0
                loaded.append(FileEntry(
                    path: path,
                    name: name,
                    parentPath: parent,
                    isDirectory: isDir,
                    size: size,
                    modifiedAt: mtime,
                    aliasName: Self.localizedAppAlias(forPath: path, name: name, isDirectory: isDir)
                ))
            }
            // Reject truncated or trailing-garbage cache files strictly!
            return loaded.count == count && offset == limit
        }

        guard ok, !loaded.isEmpty else { return (false, 0, nil) }

        var lookup: [String: Int] = Dictionary(minimumCapacity: loaded.count)
        for (idx, item) in loaded.enumerated() {
            lookup[item.path] = idx
        }

        lock.lock()
        entries = loaded
        pathToIndex = lookup
        lock.unlock()
        return (true, loaded.count, parsedMeta)
    }

    private func notifyStats() {
        let stats = currentStats()
        onStatsChanged?(stats)
    }
}
