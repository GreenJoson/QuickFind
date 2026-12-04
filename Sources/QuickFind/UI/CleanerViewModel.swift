import AppKit
import Foundation

public enum CleanerTab: String, CaseIterable, Identifiable {
    case junkScan = "一键缓存清理"
    case appUninstaller = "软件连根卸载"
    case largeFiles = "大文件雷达"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .junkScan: return "sparkles"
        case .appUninstaller: return "trash.slash"
        case .largeFiles: return "externaldrive.badge.exclamationmark"
        }
    }
}

public enum UninstallerSubmode: String, CaseIterable, Identifiable {
    case installedApps = "已安装软件"
    case orphanResiduals = "已删软件孤儿残留"

    public var id: String { rawValue }
}

@MainActor
public final class CleanerViewModel: ObservableObject {
    @Published public var activeTab: CleanerTab = .junkScan
    @Published public var diskSpace: DiskSpaceInfo = .current()
    @Published public var permanentDelete: Bool = true
    @Published public var statusMessage: String?
    @Published public var errorMessage: String?
    @Published public private(set) var hasFullDiskAccess: Bool = DiskCleanerEngine.hasFullDiskAccess()

    // Tab 1: Junk Scan
    @Published public var selectedCategory: CleanCategory = .all
    @Published public var junkItems: [CleanRuleItem] = []
    @Published public var isScanningJunk: Bool = false
    @Published public var isCleaning: Bool = false

    // Tab 2: App Uninstaller & Orphan Residuals
    @Published public var uninstallerSubmode: UninstallerSubmode = .installedApps
    @Published public var appSearchText: String = ""
    @Published public var installedApps: [InstalledAppInfo] = []
    @Published public var selectedAppId: String?
    @Published public var orphanGroups: [OrphanResidualGroup] = []
    @Published public var isScanningApps: Bool = false

    // Tab 3: Large Files Radar
    @Published public var largeFilesMinMB: Int = 100 {
        didSet { scanLargeFiles() }
    }
    @Published public var largeFileCategory: LargeFileCategory = .all
    @Published public var largeFiles: [LargeFileItem] = []
    @Published public var isScanningLargeFiles: Bool = false

    private let fileIndex: FileIndex

    public init(fileIndex: FileIndex) {
        self.fileIndex = fileIndex
    }

    public func onAppear() {
        refreshPermissions()
        refreshDiskSpace()
        if junkItems.isEmpty && !isScanningJunk {
            scanJunk()
        }
    }

    public func refreshPermissions() {
        hasFullDiskAccess = DiskCleanerEngine.hasFullDiskAccess()
    }

    public func openFullDiskAccessSettings() {
        DiskCleanerEngine.openFullDiskAccessSettings()
    }

    public func recheckFullDiskAccessAndRescan() {
        refreshPermissions()
        if hasFullDiskAccess {
            scanJunk()
            if !installedApps.isEmpty {
                scanAppsIfNeeded(force: true)
            }
            statusMessage = "已获得完全磁盘访问权限，正在全量静默扫描（不再弹出允许提示）…"
        } else {
            statusMessage = "尚未检测到完全磁盘访问权限（请在系统设置开启 QuickFind 后，完全退出并重启 QuickFind 生效）"
        }
    }

    public func refreshDiskSpace() {
        diskSpace = DiskSpaceInfo.current()
    }

    // MARK: - Tab 1: Junk Scan Actions

    public var filteredJunkItems: [CleanRuleItem] {
        guard selectedCategory != .all else { return junkItems }
        return junkItems.filter { $0.category == selectedCategory }
    }

    public var selectedJunkBytes: Int64 {
        junkItems.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    public var selectedJunkCount: Int {
        junkItems.filter(\.isSelected).count
    }

    public func scanJunk() {
        guard !isScanningJunk else { return }
        isScanningJunk = true
        statusMessage = "正在扫描全盘缓存与常用软件垃圾…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scanned = DiskCleanerEngine.shared.scanJunkRules()
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.junkItems = scanned
                self.isScanningJunk = false
                let total = scanned.reduce(0) { $0 + $1.sizeBytes }
                self.statusMessage = scanned.isEmpty
                    ? "非常干净，未发现超过 1MB 的可清理缓存"
                    : "共发现 \(scanned.count) 项可清理空间，合计 \(CleanerByteFormatter.string(total))"
                self.refreshDiskSpace()
            }
        }
    }

    public func selectAllSafeJunk() {
        for i in junkItems.indices {
            junkItems[i].isSelected = (junkItems[i].safety == .safeCache)
        }
    }

    public func deselectAllJunk() {
        for i in junkItems.indices {
            junkItems[i].isSelected = false
        }
    }

    public func cleanSelectedJunk() {
        let chosen = junkItems.filter(\.isSelected)
        guard !chosen.isEmpty, !isCleaning else { return }

        isCleaning = true
        statusMessage = "正在清理选中的 \(chosen.count) 项缓存…"
        let perm = permanentDelete

        var targets: [(path: String, estimatedBytes: Int64, recreateEmptyDir: Bool)] = []
        for rule in chosen {
            let perPathEst = rule.sizeBytes / Int64(max(1, rule.matchedPaths.count))
            for p in rule.matchedPaths {
                targets.append((p, perPathEst, rule.recreateEmptyDirs))
            }
        }

        let chosenIds = Set(chosen.map(\.id))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let summary = DiskCleanerEngine.shared.executeClean(targets: targets, permanent: perm)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let removedSet = Set(summary.removedPaths)
                self.fileIndex.removePathsImmediately(summary.removedPaths)
                self.junkItems.removeAll { item in
                    chosenIds.contains(item.id) && item.matchedPaths.allSatisfy { removedSet.contains(($0 as NSString).standardizingPath) }
                }
                self.isCleaning = false
                self.refreshDiskSpace()
                if summary.errors.isEmpty {
                    self.statusMessage = "清理完成！已释放约 \(CleanerByteFormatter.string(summary.freedBytes)) 空间"
                } else {
                    self.statusMessage = "已释放 \(CleanerByteFormatter.string(summary.freedBytes))（部分跳过：\(summary.errors.first ?? "")）"
                }
            }
        }
    }

    // MARK: - Tab 2: App Uninstaller & Orphans

    public var filteredApps: [InstalledAppInfo] {
        let q = appSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return installedApps }
        return installedApps.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.bundleId.localizedCaseInsensitiveContains(q)
        }
    }

    public var selectedApp: InstalledAppInfo? {
        guard let id = selectedAppId else { return filteredApps.first }
        return installedApps.first { $0.id == id }
    }

    public func scanAppsIfNeeded(force: Bool = false) {
        if !force && !installedApps.isEmpty { return }
        guard !isScanningApps else { return }
        isScanningApps = true
        statusMessage = "正在深度扫描已安装软件及关联目录…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let apps = DiskCleanerEngine.shared.scanInstalledApps()
            let bundleIds = Set(apps.map(\.bundleId))
            let orphans = DiskCleanerEngine.shared.scanOrphanResiduals(installedBundleIds: bundleIds)

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.installedApps = apps
                self.orphanGroups = orphans
                if self.selectedAppId == nil || !apps.contains(where: { $0.id == self.selectedAppId }) {
                    self.selectedAppId = apps.first?.id
                }
                self.isScanningApps = false
                self.statusMessage = "已扫描 \(apps.count) 款应用，发现 \(orphans.count) 组已卸载软件的孤儿残留"
            }
        }
    }

    public func toggleAppResidual(appId: String, residualPath: String) {
        guard let appIdx = installedApps.firstIndex(where: { $0.id == appId }),
              let resIdx = installedApps[appIdx].residuals.firstIndex(where: { $0.path == residualPath }) else {
            return
        }
        installedApps[appIdx].residuals[resIdx].isSelected.toggle()
    }

    public func uninstallApp(appId: String, keepAppBundle: Bool) {
        guard let appIdx = installedApps.firstIndex(where: { $0.id == appId }) else { return }
        let app = installedApps[appIdx]

        // Prevent accidental self-uninstall of QuickFind while running
        if !keepAppBundle && app.bundleId == Bundle.main.bundleIdentifier {
            statusMessage = "不能卸载正在运行中的 QuickFind 自身"
            return
        }

        let itemsToRemove = app.residuals.filter { item in
            if keepAppBundle && item.isAppBundle { return false }
            return item.isSelected
        }
        guard !itemsToRemove.isEmpty else { return }

        isCleaning = true
        let perm = permanentDelete
        let targets = itemsToRemove.map { ($0.path, $0.sizeBytes, false) }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // If completely uninstalling, gracefully terminate the running app first so .app isn't locked
            if !keepAppBundle {
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleId)
                for proc in running {
                    proc.terminate()
                }
                if !running.isEmpty {
                    Thread.sleep(forTimeInterval: 0.35)
                    for proc in running where !proc.isTerminated {
                        proc.forceTerminate()
                    }
                }
            }

            let summary = DiskCleanerEngine.shared.executeClean(
                targets: targets,
                permanent: perm,
                allowAdminPrivilegeFallback: !keepAppBundle
            )

            let appBundleStillExists = !keepAppBundle && FileManager.default.fileExists(atPath: app.appPath)
            // Re-measure ONLY this single app (~1 ms) instead of rescanning all installed apps!
            let refreshedResiduals: [AppResidualItem] = (keepAppBundle || appBundleStillExists)
                ? DiskCleanerEngine.shared.discoverAppResiduals(
                    appPath: app.appPath,
                    appName: app.name,
                    bundleId: app.bundleId,
                    appSize: app.appSizeBytes
                )
                : []

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.fileIndex.removePathsImmediately(summary.removedPaths)
                self.isCleaning = false
                self.refreshDiskSpace()
                if keepAppBundle {
                    if let idx = self.installedApps.firstIndex(where: { $0.id == appId }) {
                        self.installedApps[idx].residuals = refreshedResiduals
                    }
                    self.errorMessage = summary.errors.first
                    let errSuffix = summary.errors.isEmpty ? "" : "（部分跳过：\(summary.errors.first ?? "")）"
                    self.statusMessage = "已重置 \(app.name) 的缓存与数据（释放 \(CleanerByteFormatter.string(summary.freedBytes))）\(errSuffix)"
                } else if appBundleStillExists {
                    if let idx = self.installedApps.firstIndex(where: { $0.id == appId }) {
                        self.installedApps[idx].residuals = refreshedResiduals
                    }
                    let msg = "卸载 \(app.name) 未完全成功：应用本体未能删除（\(summary.errors.first ?? "权限不足")）"
                    self.errorMessage = msg
                    self.statusMessage = msg
                } else {
                    self.installedApps.removeAll { $0.id == appId }
                    self.selectedAppId = self.installedApps.first?.id
                    if summary.errors.isEmpty {
                        self.errorMessage = nil
                        self.statusMessage = "已连根卸载 \(app.name)，共清理 \(summary.removedPaths.count) 处文件（\(CleanerByteFormatter.string(summary.freedBytes))）"
                    } else {
                        self.errorMessage = "\(app.name) 本体已卸载，但有 \(summary.errors.count) 处残留未能删除：\(summary.errors.first ?? "")"
                        self.statusMessage = "已卸载 \(app.name) 本体，部分残留跳过（\(summary.errors.count) 处）"
                    }
                }
            }
        }
    }

    public var selectedOrphanBytes: Int64 {
        orphanGroups.filter(\.isSelected).reduce(0) { $0 + $1.totalSizeBytes }
    }

    public func cleanSelectedOrphans() {
        let chosen = orphanGroups.filter(\.isSelected)
        guard !chosen.isEmpty, !isCleaning else { return }

        isCleaning = true
        let perm = permanentDelete
        let targets = chosen.flatMap { grp in
            grp.items.map { ($0.path, $0.sizeBytes, false) }
        }
        let chosenIds = Set(chosen.map(\.id))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let summary = DiskCleanerEngine.shared.executeClean(targets: targets, permanent: perm)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.fileIndex.removePathsImmediately(summary.removedPaths)
                self.orphanGroups.removeAll { chosenIds.contains($0.id) }
                self.isCleaning = false
                self.refreshDiskSpace()
                self.statusMessage = "已清理 \(chosen.count) 组孤儿残留，释放 \(CleanerByteFormatter.string(summary.freedBytes))"
            }
        }
    }

    // MARK: - Tab 3: Large Files Actions

    public var filteredLargeFiles: [LargeFileItem] {
        guard largeFileCategory != .all else { return largeFiles }
        return largeFiles.filter { $0.category == largeFileCategory }
    }

    public var selectedLargeFilesBytes: Int64 {
        largeFiles.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    public func scanLargeFiles() {
        guard !isScanningLargeFiles else { return }
        isScanningLargeFiles = true
        let minBytes = Int64(largeFilesMinMB) * 1_000_000
        statusMessage = "正在扫描 ≥ \(largeFilesMinMB) MB 的大文件…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let items = DiskCleanerEngine.shared.scanLargeFiles(minSizeBytes: minBytes)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.largeFiles = items
                self.isScanningLargeFiles = false
                let total = items.reduce(0) { $0 + $1.sizeBytes }
                self.statusMessage = "找到 \(items.count) 个 ≥ \(self.largeFilesMinMB) MB 的大文件（共 \(CleanerByteFormatter.string(total))）"
            }
        }
    }

    public func cleanSelectedLargeFiles() {
        let chosen = largeFiles.filter(\.isSelected)
        guard !chosen.isEmpty, !isCleaning else { return }

        isCleaning = true
        let perm = permanentDelete
        let targets = chosen.map { ($0.path, $0.sizeBytes, false) }
        let chosenPaths = Set(chosen.map(\.path))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let summary = DiskCleanerEngine.shared.executeClean(targets: targets, permanent: perm)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.fileIndex.removePathsImmediately(summary.removedPaths)
                self.largeFiles.removeAll { chosenPaths.contains($0.path) }
                self.isCleaning = false
                self.refreshDiskSpace()
                self.statusMessage = "已清理 \(summary.removedPaths.count) 个大文件，释放 \(CleanerByteFormatter.string(summary.freedBytes))"
            }
        }
    }

    public func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
