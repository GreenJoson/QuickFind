import Darwin
import Foundation

private final class IndexCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    var isCancelled: Bool { lock.withLock { cancelled } }
}

private final class ScanAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [FileEntry]
    private var published = 0
    private var lastPublishTime: CFAbsoluteTime = 0

    init(initial: [FileEntry]) { items = initial }

    func append(_ batch: [FileEntry], publish: Bool) -> [FileEntry] {
        lock.withLock {
            items.append(contentsOf: batch)
            guard publish, batch.isEmpty || CFAbsoluteTimeGetCurrent() - lastPublishTime >= 2 else { return [] }
            lastPublishTime = CFAbsoluteTimeGetCurrent()
            defer { published = items.count }
            return Array(items[published...])
        }
    }

    func take() -> [FileEntry] {
        lock.withLock {
            defer { items = [] }
            return items
        }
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
    private var scanToken = IndexCancellation()
    private let searchLock = NSLock()
    private var searchToken = IndexCancellation()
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
    private var cacheChanges = IndexCacheChanges()
    private var recoveryPending = false
    private var contentRevision: UInt64 = 0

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

    public func start(autoReindexMinutes: Int = IndexConfig.defaultReindexMinutes) {
        var loaded = loadAtomicCacheFromDisk()
        if loaded.loaded && loaded.meta?.matches(currentConfig) != true {
            lock.withLock { entries = []; pathToIndex = [:] }
            loaded = (false, 0, nil)
        }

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

    /// 退出时先停止监听，再同步保存尚未持久化的完整状态。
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
            guard let self, !self.lock.withLock({ self.scanWorkersActive }) else { return }
            self.rebuildIndex()
        }
        timer.resume()
        reindexTimer = timer
    }

    public func updateConfig(_ config: IndexConfig, forceRebuild: Bool = false) {
        let shouldRebuild: Bool
        lock.lock()
        shouldRebuild = forceRebuild || (config != currentConfig)
        if shouldRebuild {
            if currentConfig != config {
                scanToken.cancel()
                scanGeneration &+= 1
                contentRevision &+= 1
                entries = []
                pathToIndex = [:]
            }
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
        scanToken.cancel()
        let token = IndexCancellation()
        scanToken = token
        let coldStart = entries.isEmpty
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

            let isCancelled: @Sendable () -> Bool = { token.isCancelled }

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

            // 热重建继续服务上一份完整索引，首次扫描只发布新增批次。
            let absorbBatch: @Sendable ([FileEntry]) -> Void = { [weak self] batch in
                guard let self, !isCancelled() else { return }
                let delta = accumulator.append(batch, publish: coldStart)
                guard !delta.isEmpty else { return }
                self.lock.lock()
                guard self.scanGeneration == gen else { self.lock.unlock(); return }
                for item in delta where self.pathToIndex[item.path] == nil
                    && !self.deletedTombstones.contains(item.path)
                    && !self.deletedDirPrefixesDuringScan.contains(where: { item.path.hasPrefix($0) }) {
                    self.pathToIndex[item.path] = self.entries.count
                    self.entries.append(item)
                }
                self.contentRevision &+= 1
                self.lock.unlock()
                self.notifyStats()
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

            // Step 3: Fixed 2-worker background pool for TCC-protected folders
            if !discovery.tccDirs.isEmpty {
                if coldStart { absorbBatch([]) }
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
                        }
                    }
                }

                // 权限弹窗可能长时间阻塞，等待期间仍能搜索已发布的内容。
                tccGroup.notify(queue: self.scanQueue) { [weak self] in
                    self?.finishScan(accumulator, generation: gen, started: startTime, eventID: preScanEventId)
                }
            } else {
                self.finishScan(accumulator, generation: gen, started: startTime, eventID: preScanEventId)
            }
        }
    }

    private func finishScan(_ accumulator: ScanAccumulator, generation: UInt64,
                            started: CFAbsoluteTime, eventID: UInt64) {
        guard lock.withLock({ scanGeneration == generation }) else { return }
        var next = accumulator.take()
        var lookup = [String: Int](minimumCapacity: next.count)
        for (i, item) in next.enumerated() { lookup[item.path] = i }

        // 在锁外应用扫描期间的事件。构建过程中到达的变化在下一轮合并，最后一次性交换。
        while true {
            lock.lock()
            guard scanGeneration == generation else { lock.unlock(); return }
            if deletedTombstones.isEmpty && deletedDirPrefixesDuringScan.isEmpty && liveAdditionsDuringScan.isEmpty {
                contentRevision &+= 1
                swap(&entries, &next)
                swap(&pathToIndex, &lookup)
                isIndexing = false
                scanWorkersActive = false
                lastIndexedAt = Date()
                lastDurationSeconds = CFAbsoluteTimeGetCurrent() - started
                lastEventId = eventID
                let recover = recoveryPending
                isCheckpointComplete = watcherActive && !recover
                cacheChanges.resetForRebuild()
                lock.unlock()
                notifyStats()
                if recover {
                    scanQueue.async { [weak self] in self?.recoverDroppedEvents() }
                } else {
                    scheduleSaveCacheToDisk(delay: 2)
                }
                return
            }
            let deleted = deletedTombstones
            let directories = deletedDirPrefixesDuringScan
            let added = liveAdditionsDuringScan
            deletedTombstones = []
            deletedDirPrefixesDuringScan = []
            liveAdditionsDuringScan = [:]
            lock.unlock()

            if !directories.isEmpty {
                next.removeAll { item in
                    var prefix = item.path[...]
                    while let slash = prefix.lastIndex(of: "/") {
                        if directories.contains(String(prefix[...slash])) { return true }
                        prefix = prefix[..<slash]
                    }
                    return false
                }
                lookup.removeAll(keepingCapacity: true)
                for (i, item) in next.enumerated() { lookup[item.path] = i }
            }
            for path in deleted {
                guard let idx = lookup.removeValue(forKey: path) else { continue }
                let tail = next.removeLast()
                if idx < next.count {
                    next[idx] = tail
                    lookup[tail.path] = idx
                }
            }
            for (path, item) in added {
                if let idx = lookup[path] {
                    next[idx] = item
                } else {
                    lookup[path] = next.count
                    next.append(item)
                }
            }
        }
    }

    public func cancelSearch() {
        searchLock.withLock { searchToken.cancel() }
    }

    // 分片只保留快照下标和排序键，避免在排序中复制文件记录、反复计算字符数。
    private struct Candidate {
        let index: Int
        let score: Int
        let nameLength: Int
        var pathLength = 0
    }

    public func search(
        query: String,
        options: SearchOptions,
        limit: Int = 250,
        completion: @escaping @Sendable (SearchOutcome) -> Void
    ) {
        let token = IndexCancellation()
        searchLock.withLock {
            searchToken.cancel()
            searchToken = token
        }
        searchQueue.async { [weak self] in
            guard !token.isCancelled, limit > 0 else {
                if limit <= 0 { completion(.empty) }
                return
            }
            let start = CFAbsoluteTimeGetCurrent()

            // Direct filesystem path resolution (`/private/tmp/...`, `~/...`, `file:///...`)
            // Works immediately for ANY path on disk even outside indexed roots!
            let directResolution = DirectPathResolver.resolve(rawQuery: query, options: options, limit: limit,
                isCancelled: { token.isCancelled })

            guard !token.isCancelled else { return }
            if let direct = directResolution, direct.matches.count == limit,
               Set(direct.matches.map { $0.entry.path }).count == direct.matches.count {
                completion(SearchOutcome(matches: direct.matches, totalMatches: direct.matches.count,
                    elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, noticeMessage: direct.noticeMessage))
                return
            }
            guard let self else { return }
            let snapshot = self.lock.withLock { self.entries }
            do {
                let compiled = try CompiledQuery.compile(rawQuery: query, options: options)
                if compiled.isEmpty && directResolution == nil {
                    completion(.empty)
                    return
                }

                let literal = compiled.nameLiteral
                let requiredPairs = literal?.requiredPairs ?? 0
                let totalCount = snapshot.count
                let chunkCount = max(1, min(8, totalCount / 16_384 + 1))
                let chunkSize = (totalCount + chunkCount - 1) / chunkCount

                let chunkLock = NSLock()
                var chunkMatches: [[Candidate]] = Array(repeating: [], count: chunkCount)
                var chunkTotals: [Int] = Array(repeating: 0, count: chunkCount)

                DispatchQueue.concurrentPerform(iterations: chunkCount) { chunkIdx in
                    let startIdx = chunkIdx * chunkSize
                    let endIdx = min(totalCount, startIdx + chunkSize)
                    guard startIdx < endIdx else { return }

                    var localTop: [Candidate] = []
                    localTop.reserveCapacity(min(limit * 4, 512))
                    var localMinScore = Int.min
                    var localTotal = 0

                    for i in startIdx..<endIdx {
                        if (i &- startIdx) & 0x7FF == 0 && token.isCancelled { return }

                        if snapshot[i].namePairMask & requiredPairs != requiredPairs { continue }
                        let entry = snapshot[i]
                        if let score = compiled.searchScore(entry: entry, options: options, literal: literal) {
                            localTotal += 1
                            if localTop.count < limit * 2 || score >= localMinScore {
                                localTop.append(Candidate(index: i, score: score, nameLength: entry.rankingNameLength))
                                if localTop.count >= limit * 4 {
                                    localTop.sort { lhs, rhs in
                                        if lhs.score != rhs.score { return lhs.score > rhs.score }
                                        return lhs.nameLength < rhs.nameLength
                                    }
                                    localTop.removeSubrange(limit..<localTop.count)
                                    localMinScore = localTop.last?.score ?? Int.min
                                }
                            }
                        }
                    }

                    for i in localTop.indices {
                        localTop[i].pathLength = snapshot[localTop[i].index].path.count
                    }
                    chunkLock.lock()
                    chunkMatches[chunkIdx] = localTop
                    chunkTotals[chunkIdx] = localTotal
                    chunkLock.unlock()
                }

                if token.isCancelled { return }

                var totalMatches = chunkTotals.reduce(0, +)
                var topMatches: [Candidate] = []
                topMatches.reserveCapacity(chunkMatches.reduce(0) { $0 + $1.count })
                for part in chunkMatches {
                    topMatches.append(contentsOf: part)
                }

                topMatches.sort { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    if lhs.nameLength != rhs.nameLength {
                        return lhs.nameLength < rhs.nameLength
                    }
                    return lhs.pathLength < rhs.pathLength
                }

                // Real-time stat/lstat on only the top displayed results:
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
                        if token.isCancelled { return }
                        let entry = snapshot[match.index]
                        if seenPaths.contains(entry.path) { continue }
                        var st = stat()
                        if stat(entry.path, &st) == 0 || lstat(entry.path, &st) == 0 {
                            seenPaths.insert(entry.path)
                            let isDir = (st.st_mode & S_IFMT) == S_IFDIR
                            let hydrated = FileEntry(
                                path: entry.path,
                                name: entry.name,
                                isDirectory: isDir,
                                size: isDir ? 0 : Int64(st.st_size),
                                modifiedAt: TimeInterval(st.st_mtimespec.tv_sec)
                            )
                            verifiedMatches.append(SearchMatch(
                                entry: hydrated,
                                score: match.score,
                                highlightRanges: compiled.match(entry: entry, options: options)?.1 ?? []
                            ))
                            if verifiedMatches.count >= limit {
                                break
                            }
                        } else if errno == ENOENT || errno == ENOTDIR {
                            stalePaths.append(entry.path)
                            totalMatches = max(0, totalMatches - 1)
                        }
                    }
                }

                guard !token.isCancelled else { return }
                if !stalePaths.isEmpty {
                    self.pruneMissingPaths(stalePaths)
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
        pruneMissingPaths(paths)
    }

    // 调用前后均持有 lock。扫描数组时放开锁，让查询仍能拿到完整快照。
    private func descendantsLocked(of paths: Set<String>) -> [String] {
        guard !paths.isEmpty else { return [] }
        while true {
            let revision = contentRevision
            let snapshot = entries
            lock.unlock()
            let children = Self.collectDescendants(in: snapshot, of: paths)
            lock.lock()
            if revision == contentRevision { return children }
        }
    }

    private static func collectDescendants(in snapshot: [FileEntry], of paths: Set<String>) -> [String] {
        let prefixes = paths.map { $0 + "/" }
        var children: [String] = []
        for entry in snapshot {
            if prefixes.count <= 4 {
                if prefixes.contains(where: { entry.path.hasPrefix($0) }) { children.append(entry.path) }
            } else {
                var part = entry.path[...]
                while let slash = part.lastIndex(of: "/") {
                    part = part[..<slash]
                    if paths.contains(String(part)) { children.append(entry.path); break }
                }
            }
        }
        return children
    }

    private func pruneMissingPaths(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        let missingSet = Set(paths)

        lock.lock()
        let directories = missingSet.filter { pathToIndex[$0].map { entries[$0].isDirectory } ?? true }
        let children = descendantsLocked(of: directories)
        let beforeCount = entries.count
        for p in missingSet {
            if scanWorkersActive {
                recordRemovalDuringScan(p, directory: directories.contains(p))
            }
            if let idx = pathToIndex[p] { removeEntryBySwapLocked(at: idx, path: p) }
        }
        for child in children {
            if let idx = pathToIndex[child] { removeEntryBySwapLocked(at: idx, path: child) }
        }
        let changed = entries.count != beforeCount
        if changed { contentRevision &+= 1 }
        lock.unlock()

        if changed {
            notifyStats()
            scheduleSaveCacheToDisk(delay: 30.0)
        }
    }

    /// O(1) swap-with-last removal while holding `lock`, avoiding O(N) array shifts and 500K-entry dictionary rebuilds!
    @inline(__always)
    private func removeEntryBySwapLocked(at idx: Int, path: String) {
        cacheChanges.record(idx)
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

    private func recoverDroppedEvents() {
        lock.lock()
        guard recoveryPending, !scanWorkersActive else { lock.unlock(); return }
        recoveryPending = false
        lock.unlock()
        rebuildIndex()
    }

    private func recordRemovalDuringScan(_ path: String, directory: Bool) {
        deletedTombstones.insert(path)
        liveAdditionsDuringScan.removeValue(forKey: path)
        guard directory else { return }
        let prefix = path + "/"
        deletedDirPrefixesDuringScan.insert(prefix)
        for key in liveAdditionsDuringScan.keys.filter({ $0.hasPrefix(prefix) }) {
            liveAdditionsDuringScan.removeValue(forKey: key)
        }
    }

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
        lock.unlock()

        let exclusions = CompiledExclusions(config: config)
        let rootsSet = Set((config.roots + ["/Applications", "/System/Applications"]).map {
            ($0 as NSString).standardizingPath
        })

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

            if (rec.flags & globalDroppedFlags) != 0 {
                needsFullRescan = true
                continue
            }
            // macOS 仅在文件仍存在时才会把 /private/tmp 等折叠成 /tmp。
            // 使用扫描根的拼写，确保删除、改名事件与原始键一致。
            var std = (rec.path as NSString).standardizingPath
            if std.hasPrefix("/private/tmp/") || std.hasPrefix("/private/var/") || std.hasPrefix("/private/etc/") {
                let short = String(std.dropFirst("/private".count))
                if rootsSet.contains(where: { short == $0 || short.hasPrefix($0 + "/") }) {
                    std = short
                }
            }
            if Self.isExcludedPath(std, exclusions: exclusions) { continue }
            if rootsSet.contains(std) {
                if (rec.flags & mustScanFlag) != 0 { needsFullRescan = true }
                continue
            }
            mergedFlagsByPath[std] = (mergedFlagsByPath[std] ?? 0) | rec.flags
        }

        if needsFullRescan {
            lock.lock()
            if sawWrapped { lastEventId = 0 }
            if sawRootChanged || sawWrapped { watcherActive = false }
            isCheckpointComplete = false
            isReplayingHistory = false
            let queueRecovery = !recoveryPending
            recoveryPending = true
            let delay = max(0, 30 - (CFAbsoluteTimeGetCurrent() - lastFullScanTriggeredAt))
            lock.unlock()
            if queueRecovery {
                scanQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.recoverDroppedEvents()
                }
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
                let name = (path as NSString).lastPathComponent
                guard !name.isEmpty else { continue }
                if !exclusions.includeHiddenFiles && name.hasPrefix(".") { continue }

                let isRealDir = isDir && !isSymlink
                let alias = Self.localizedAppAlias(forPath: path, name: name, isDirectory: isRealDir)
                let entry = FileEntry(
                    path: path,
                    name: name,
                    isDirectory: isRealDir,
                    size: isDir ? 0 : Int64(st.st_size),
                    modifiedAt: TimeInterval(st.st_mtimespec.tv_sec),
                    aliasName: alias
                )
                additionsOrUpdates.append(entry)

                if isRealDir && !Self.isSkippedBundle(name) && ((flags & (renamedFlag | mustScanFlag | UInt32(kFSEventStreamEventFlagItemCreated))) != 0) {
                    candidateSubtreeDirs.append(path)
                }
            } else if errno == ENOENT || errno == ENOTDIR {
                removals.append(path)
            }
        }

        // 目录移动和合并事件要补全全部子项，避免仅保留前几批。
        if !candidateSubtreeDirs.isEmpty {
            var dirsToScan: [String] = []
            lock.lock()
            for dir in candidateSubtreeDirs {
                if pathToIndex[dir] == nil || ((mergedFlagsByPath[dir] ?? 0) & mustScanFlag) != 0 {
                    dirsToScan.append(dir)
                }
            }
            lock.unlock()

            var scanned: [String] = []
            for dir in dirsToScan.sorted(by: { $0.utf8.count < $1.utf8.count }) {
                if scanned.contains(where: { dir.hasPrefix($0) }) { continue }
                scanned.append(dir + "/")
                Self.scanDirectoryBFS(
                    root: dir,
                    exclusions: exclusions,
                    isCancelled: { false }
                ) { batch in
                    additionsOrUpdates.append(contentsOf: batch)
                }
            }
        }

        // Apply index mutations in O(1) per file AND advance lastEventId atomically together!
        var hadMutations = false
        lock.lock()
        guard config == currentConfig else { lock.unlock(); return }
        if !removals.isEmpty {
            let directories = Set(removals.filter { path in
                pathToIndex[path].map { entries[$0].isDirectory }
                    ?? ((mergedFlagsByPath[path] ?? 0) & UInt32(kFSEventStreamEventFlagItemIsDir) != 0)
            })
            let children = descendantsLocked(of: directories)
            guard config == currentConfig else { lock.unlock(); return }
            let previousCount = entries.count
            for path in removals {
                if scanWorkersActive { recordRemovalDuringScan(path, directory: directories.contains(path)) }
                if let idx = pathToIndex[path] { removeEntryBySwapLocked(at: idx, path: path) }
            }
            for child in children {
                if let idx = pathToIndex[child] { removeEntryBySwapLocked(at: idx, path: child) }
            }
            hadMutations = entries.count != previousCount
        }

        for item in additionsOrUpdates {
            deletedTombstones.remove(item.path)
            if scanWorkersActive {
                liveAdditionsDuringScan[item.path] = item
            }
            if let existingIdx = pathToIndex[item.path], existingIdx < entries.count {
                let previous = entries[existingIdx]
                if previous.size == item.size && previous.modifiedAt == item.modifiedAt
                    && previous.isDirectory == item.isDirectory && previous.lowerAlias == item.lowerAlias
                    && previous.path.utf8.elementsEqual(item.path.utf8) { continue }
                cacheChanges.record(existingIdx)
                entries[existingIdx] = item
            } else {
                cacheChanges.record(entries.count)
                pathToIndex[item.path] = entries.count
                entries.append(item)
            }
            hadMutations = true
        }

        if hadMutations { contentRevision &+= 1 }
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
                cacheChanges.record(entries.count)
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
            if self.pendingPersistWorkItem != nil && delay >= 30 { return }
            self.pendingPersistWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.pendingPersistWorkItem = nil
                self?.saveCacheToDisk()
            }
            self.pendingPersistWorkItem = work
            self.persistenceQueue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private var deltaURL: URL { cacheDirectoryURL.appendingPathComponent("index_v2.delta") }

    // 串行持久化。完整快照与增量各自原子替换，旧增量不能覆盖更新的基线。
    private func saveCacheToDisk() {
        lock.lock()
        guard cacheChanges.dirty, isCheckpointComplete, watcherActive, !scanWorkersActive,
              !isReplayingHistory, !recoveryPending, lastEventId > 0 else {
            lock.unlock()
            return
        }
        let cfg = currentConfig
        let evId = lastEventId
        let changes = cacheChanges
        // 增量保存只拷贝变更槽，避免下一次事件写入触发整个 entries 数组的写时复制。
        let count = entries.count
        let snapshot = changes.baseDate == nil ? entries : []
        var rows: [Int: IndexDelta.Row] = [:]
        for slot in changes.slots where slot < count {
            rows[slot] = IndexDelta.Row(entries[slot])
        }
        let date = Date()
        if changes.baseDate == nil {
            cacheChanges = IndexCacheChanges(baseDate: date)
        } else {
            cacheChanges.dirty = false
        }
        lock.unlock()

        do {
            if let baseDate = changes.baseDate {
                let delta = IndexDelta(baseDate: baseDate, eventID: evId, count: count, rows: rows)
                try JSONEncoder().encode(delta).write(to: deltaURL, options: .atomic)
            } else {
                let meta = IndexCheckpointMeta(lastEventId: evId, expectedEntryCount: snapshot.count,
                    roots: cfg.roots, excludedNames: cfg.excludedNames.sorted(),
                    excludedSubpaths: cfg.excludedSubpaths, includeHiddenFiles: cfg.includeHiddenFiles,
                    savedAt: date)
                try IndexSnapshotCodec.writeSnapshot(to: cacheFileURL, snapshot, metadata: meta)
                try? FileManager.default.removeItem(at: deltaURL)
            }
        } catch {
            lock.withLock { cacheChanges.resetForRebuild() }
            NSLog("QuickFind 索引缓存写入失败，下一次保存将重建完整快照")
        }
    }

    private static func cachedEntry(path: String, directory: Bool, size: Int64, modified: TimeInterval) -> FileEntry {
        let name = path.utf8.lastIndex(of: 47).map {
            String(decoding: path.utf8[path.utf8.index(after: $0)...], as: UTF8.self)
        } ?? path
        return FileEntry(path: path, name: name, isDirectory: directory, size: size, modifiedAt: modified,
            aliasName: localizedAppAlias(forPath: path, name: name, isDirectory: directory))
    }

    private func loadAtomicCacheFromDisk() -> (loaded: Bool, count: Int, meta: IndexCheckpointMeta?) {
        guard let (loaded, changes, parsedMeta) = IndexSnapshotCodec.read(
            from: cacheFileURL, deltaURL: deltaURL, makeEntry: Self.cachedEntry
        ) else { return (false, 0, nil) }
        var lookup: [String: Int] = Dictionary(minimumCapacity: loaded.count)
        for (idx, item) in loaded.enumerated() {
            lookup[item.path] = idx
        }

        lock.lock()
        cacheChanges = changes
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
