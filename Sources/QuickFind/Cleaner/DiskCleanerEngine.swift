import AppKit
import Darwin
import Foundation

public final class DiskCleanerEngine: @unchecked Sendable {
    public static let shared = DiskCleanerEngine()

    private let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// Zero-prompt check for macOS Full Disk Access (`Privacy_AllFiles`).
    /// Reading TCC.db only succeeds with Full Disk Access and NEVER triggers a TCC permission dialog.
    public static func hasFullDiskAccess() -> Bool {
        if access("/Library/Application Support/com.apple.TCC/TCC.db", R_OK) == 0 {
            return true
        }
        let userTCC = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/com.apple.TCC/TCC.db"
        return access(userTCC, R_OK) == 0
    }

    @MainActor
    public static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private func isTCCPopupPronePath(_ path: String) -> Bool {
        let containers = home + "/Library/Containers"
        let groupContainers = home + "/Library/Group Containers"
        let trash = home + "/.Trash"
        let safari = home + "/Library/Safari"
        let mail = home + "/Library/Mail"
        let messages = home + "/Library/Messages"
        return path == containers || path.hasPrefix(containers + "/")
            || path == groupContainers || path.hasPrefix(groupContainers + "/")
            || path == trash || path.hasPrefix(trash + "/")
            || path == safari || path.hasPrefix(safari + "/")
            || path == mail || path.hasPrefix(mail + "/")
            || path == messages || path.hasPrefix(messages + "/")
    }

    private struct RuleSpec {
        let id: String
        let category: CleanCategory
        let title: String
        let subtitle: String
        let safety: CleanSafetyLevel
        let iconSymbol: String
        let relativePaths: [String]
        let recreateEmptyDirs: Bool
    }

    // MARK: - 1. Smart Junk & App Cache Scanner

    public func scanJunkRules(onProgress: (@Sendable (String) -> Void)? = nil) -> [CleanRuleItem] {
        let hasFDA = Self.hasFullDiskAccess()
        let specs = buildRuleSpecs()
        let coveredPathsLock = NSLock()
        var coveredCacheTopFolders: Set<String> = []

        let resultsLock = NSLock()
        var foundItems: [CleanRuleItem] = []

        DispatchQueue.concurrentPerform(iterations: specs.count) { idx in
            let spec = specs[idx]
            onProgress?("正在扫描：\(spec.title)")

            var existingPaths: [String] = []
            var totalBytes: Int64 = 0

            for rel in spec.relativePaths {
                let rawFull = home + "/" + rel
                if !hasFDA && isTCCPopupPronePath(rawFull) {
                    continue
                }
                let expanded = expandSimpleGlob(rawFull)
                for p in expanded {
                    if !hasFDA && isTCCPopupPronePath(p) { continue }
                    guard FileManager.default.fileExists(atPath: p) else { continue }
                    let sz = Self.allocatedSize(ofPath: p)
                    if sz > 0 {
                        existingPaths.append(p)
                        totalBytes += sz

                        if p.hasPrefix(home + "/Library/Caches/") {
                            let rest = String(p.dropFirst((home + "/Library/Caches/").count))
                            if let topComp = rest.split(separator: "/").first {
                                coveredPathsLock.lock()
                                coveredCacheTopFolders.insert(String(topComp))
                                coveredPathsLock.unlock()
                            }
                        }
                    }
                }
            }

            // Only show rules that actually occupy >= 1 MB on disk
            if totalBytes >= 1_000_000, !existingPaths.isEmpty {
                let item = CleanRuleItem(
                    id: spec.id,
                    category: spec.category,
                    title: spec.title,
                    subtitle: spec.subtitle,
                    safety: spec.safety,
                    iconSymbol: spec.iconSymbol,
                    matchedPaths: existingPaths,
                    sizeBytes: totalBytes,
                    recreateEmptyDirs: spec.recreateEmptyDirs,
                    isSelected: spec.safety == .safeCache
                )
                resultsLock.lock()
                foundItems.append(item)
                resultsLock.unlock()
            }
        }

        // Also surface any other large app caches in ~/Library/Caches/* (>= 30 MB) not already covered above!
        let cachesRoot = home + "/Library/Caches"
        if let children = try? FileManager.default.contentsOfDirectory(atPath: cachesRoot) {
            var extraPaths: [String] = []
            var extraBytes: Int64 = 0
            for child in children {
                if child.hasPrefix(".") || child.hasPrefix("com.apple.") || coveredCacheTopFolders.contains(child) {
                    continue
                }
                let full = cachesRoot + "/" + child
                let sz = Self.allocatedSize(ofPath: full)
                if sz >= 30_000_000 {
                    extraPaths.append(full)
                    extraBytes += sz
                }
            }
            if extraBytes >= 30_000_000 {
                foundItems.append(CleanRuleItem(
                    id: "other-library-caches",
                    category: .systemJunk,
                    title: "其他应用通用缓存 (~/Library/Caches)",
                    subtitle: "包含 \(extraPaths.count) 个超过 30MB 的第三方软件缓存目录，不影响账号与配置",
                    safety: .safeCache,
                    iconSymbol: "internaldrive",
                    matchedPaths: extraPaths,
                    sizeBytes: extraBytes,
                    recreateEmptyDirs: false,
                    isSelected: true
                ))
            }
        }

        foundItems.sort { $0.sizeBytes > $1.sizeBytes }
        return foundItems
    }

    private func buildRuleSpecs() -> [RuleSpec] {
        [
            // --- AI 与编程助手 ---
            RuleSpec(
                id: "gemini-recordings",
                category: .aiTools,
                title: "Antigravity / Gemini 历史浏览器录屏与备份",
                subtitle: "清理 browser_recordings 录屏帧与旧版 antigravity-backup，保留登录凭据与对话",
                safety: .safeCache,
                iconSymbol: "video.slash",
                relativePaths: [
                    ".gemini/antigravity/browser_recordings",
                    ".gemini/antigravity-ide/browser_recordings",
                    ".gemini/antigravity-backup",
                    ".gemini/tmp"
                ],
                recreateEmptyDirs: true
            ),
            RuleSpec(
                id: "codex-cache-vis",
                category: .aiTools,
                title: "Codex 可视化缓存与生成图片缓存",
                subtitle: "清理 ~/.codex 下的 visualizations、generated_images 与 cache，保留会话记录",
                safety: .safeCache,
                iconSymbol: "sparkles.rectangle.stack",
                relativePaths: [
                    ".codex/cache",
                    ".codex/visualizations",
                    ".codex/generated_images"
                ],
                recreateEmptyDirs: true
            ),
            RuleSpec(
                id: "codex-worktrees",
                category: .aiTools,
                title: "Codex 历史临时分支工作树 (worktrees)",
                subtitle: "~/.codex/worktrees 下的旧任务独立代码检出（请确认无未提交代码后再勾选）",
                safety: .reviewRecommended,
                iconSymbol: "arrow.triangle.branch",
                relativePaths: [".codex/worktrees"],
                recreateEmptyDirs: true
            ),
            RuleSpec(
                id: "vscode-cursor-windsurf-cache",
                category: .aiTools,
                title: "VS Code / Cursor / Windsurf / Trae 编辑器运行缓存",
                subtitle: "清理编辑器 Cache、CachedData、插件安装包缓存与旧日志，不影响已装插件和配置",
                safety: .safeCache,
                iconSymbol: "chevron.left.forwardslash.chevron.right",
                relativePaths: [
                    "Library/Application Support/Code/Cache",
                    "Library/Application Support/Code/CachedData",
                    "Library/Application Support/Code/CachedExtensionVSIXs",
                    "Library/Application Support/Code/logs",
                    "Library/Application Support/Cursor/Cache",
                    "Library/Application Support/Cursor/CachedData",
                    "Library/Application Support/Cursor/CachedExtensionVSIXs",
                    "Library/Application Support/Cursor/logs",
                    "Library/Application Support/Windsurf/Cache",
                    "Library/Application Support/Windsurf/CachedData",
                    "Library/Application Support/Trae/Cache",
                    "Library/Application Support/Trae CN/Cache"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "claude-worktrees-logs",
                category: .aiTools,
                title: "Claude Code 缓存与临时工作树",
                subtitle: "清理 Claude 桌面/命令行日志缓存与临时 worktrees",
                safety: .reviewRecommended,
                iconSymbol: "bubble.left.and.sparkles.fill",
                relativePaths: [
                    "Library/Caches/com.anthropic.claudefordesktop",
                    "Library/Logs/Claude",
                    ".claude-worktrees"
                ],
                recreateEmptyDirs: false
            ),

            // --- 开发与编译缓存 ---
            RuleSpec(
                id: "dart-flutter-cache",
                category: .devTools,
                title: "Flutter / Dart 语法分析缓存 (.dartServer)",
                subtitle: "Dart Analysis Server AST 缓存，删除后下次打开项目会自动按需生成",
                safety: .safeCache,
                iconSymbol: "bolt.horizontal.circle",
                relativePaths: [
                    ".dartServer/.analysis-driver",
                    ".pub-cache/_temp"
                ],
                recreateEmptyDirs: true
            ),
            RuleSpec(
                id: "xcode-derived-data",
                category: .devTools,
                title: "Xcode 编译中间产物与模拟器缓存 (DerivedData)",
                subtitle: "清理 Xcode DerivedData、CoreSimulator 缓存与预览缓存，不影响源码与证书",
                safety: .safeCache,
                iconSymbol: "hammer.circle",
                relativePaths: [
                    "Library/Developer/Xcode/DerivedData",
                    "Library/Developer/CoreSimulator/Caches",
                    "Library/Developer/CoreSimulator/Temp",
                    "Library/Caches/com.apple.dt.Xcode"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "xcode-device-archives",
                category: .devTools,
                title: "Xcode 历史真机调试符号包与打包归档 (DeviceSupport / Archives)",
                subtitle: "旧 iOS 版本调试符号包与历史 Archive 包（无需回溯线上旧版崩溃符号时可清）",
                safety: .reviewRecommended,
                iconSymbol: "iphone.gen3.badge.play",
                relativePaths: [
                    "Library/Developer/Xcode/iOS DeviceSupport",
                    "Library/Developer/Xcode/watchOS DeviceSupport",
                    "Library/Developer/Xcode/Archives"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "gradle-android-maven",
                category: .devTools,
                title: "Android / Gradle / Maven 构建与依赖下载缓存",
                subtitle: "清理 ~/.gradle/caches、daemon 日志与 Android 构建缓存",
                safety: .safeCache,
                iconSymbol: "shippingbox",
                relativePaths: [
                    ".gradle/caches",
                    ".gradle/daemon",
                    ".android/cache",
                    ".android/build-cache"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "node-npm-pnpm-yarn-bun",
                category: .devTools,
                title: "Node.js 前端包管理器全局缓存 (npm / pnpm / Yarn / Bun)",
                subtitle: "清理离线 tarball 下载缓存（不影响各项目内的 node_modules）",
                safety: .safeCache,
                iconSymbol: "cube.box",
                relativePaths: [
                    ".npm/_cacache",
                    ".npm/_logs",
                    ".pnpm-store",
                    "Library/Caches/Yarn",
                    ".bun/install/cache"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "cargo-go-pods-pip-brew",
                category: .devTools,
                title: "Homebrew / CocoaPods / Cargo / Go / Pip 下载缓存",
                subtitle: "各语言包管理器与 Homebrew 已下载的历史安装包缓存",
                safety: .safeCache,
                iconSymbol: "tray.full",
                relativePaths: [
                    "Library/Caches/Homebrew",
                    "Library/Caches/CocoaPods",
                    ".cocoapods/repos",
                    ".cargo/registry/cache",
                    "Library/Caches/go-build",
                    "Library/Caches/pip",
                    ".cache"
                ],
                recreateEmptyDirs: true
            ),

            // --- 日常办公 / 社交 / 影音 / 浏览器 ---
            RuleSpec(
                id: "jianying-capcut-cache",
                category: .dailyApps,
                title: "剪映专业版 / CapCut 渲染与特效缓存",
                subtitle: "清理视频预览渲染帧、已下载特效缓存（不影响草稿工程本身）",
                safety: .safeCache,
                iconSymbol: "film.stack",
                relativePaths: [
                    "Movies/JianyingPro/User Data/Cache",
                    "Movies/CapCut/User Data/Cache",
                    "Library/Caches/com.lemon.lvpro",
                    "Library/Caches/com.lemon.lvoverseas"
                ],
                recreateEmptyDirs: true
            ),
            RuleSpec(
                id: "jietu-record-cache",
                category: .dailyApps,
                title: "腾讯截图 (Jietu) 历史录屏临时原片缓存",
                subtitle: "清理沙盒 Data/Library/Record 下录屏遗留的 .mov/.mp4 临时母片",
                safety: .safeCache,
                iconSymbol: "record.circle",
                relativePaths: [
                    "Library/Containers/com.tencent.JietuMac/Data/Library/Record",
                    "Library/Containers/com.tencent.JietuMac/Data/Library/Caches"
                ],
                recreateEmptyDirs: true
            ),
            RuleSpec(
                id: "wechat-safe-cache",
                category: .dailyApps,
                title: "微信 (WeChat) 网页与临时缩略图缓存",
                subtitle: "仅清理微信沙盒 Caches 与网页缓存，绝不触碰聊天记录数据库",
                safety: .safeCache,
                iconSymbol: "message",
                relativePaths: [
                    "Library/Containers/com.tencent.xinWeChat/Data/Library/Caches",
                    "Library/Containers/com.tencent.xinWeChat/Data/Library/WebKit"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "feishu-dingtalk-wecom-qq",
                category: .dailyApps,
                title: "飞书 / 钉钉 / 企业微信 / QQ 桌面端缓存",
                subtitle: "清理办公沟通软件网页容器与图片缓存，保留登录态与聊天记录",
                safety: .safeCache,
                iconSymbol: "person.2.wave.2",
                relativePaths: [
                    "Library/Caches/com.electron.lark",
                    "Library/Application Support/LarkShell/Cache",
                    "Library/Caches/com.alibaba.DingTalkMac",
                    "Library/Containers/com.tencent.WeWorkMac/Data/Library/Caches",
                    "Library/Containers/com.tencent.qq/Data/Library/Caches"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "telegram-discord-slack",
                category: .dailyApps,
                title: "Telegram / Discord / Slack 媒体缓存",
                subtitle: "清理群组自动下载的图片/视频本地缓存（云端随时可重看）",
                safety: .safeCache,
                iconSymbol: "paperplane",
                relativePaths: [
                    "Library/Group Containers/*.ru.keepcoder.Telegram/account-*/postbox/media",
                    "Library/Caches/ru.keepcoder.Telegram",
                    "Library/Application Support/discord/Cache",
                    "Library/Application Support/discord/Code Cache",
                    "Library/Application Support/Slack/Cache",
                    "Library/Application Support/Slack/Service Worker/CacheStorage"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "browsers-web-cache",
                category: .dailyApps,
                title: "浏览器网页图片与脚本缓存 (Chrome / Edge / Arc / Brave / Firefox)",
                subtitle: "仅清理磁盘静态缓存，不删除 Cookie、书签、历史记录与保存的密码",
                safety: .safeCache,
                iconSymbol: "globe",
                relativePaths: [
                    "Library/Caches/Google/Chrome",
                    "Library/Caches/Microsoft Edge",
                    "Library/Caches/company.thebrowser.Browser",
                    "Library/Caches/BraveSoftware",
                    "Library/Caches/Firefox",
                    "chrome-uxento-debug/Default/Cache",
                    "chrome-uxento-debug/Default/Code Cache"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "music-streaming-cache",
                category: .dailyApps,
                title: "网易云音乐 / QQ音乐 / Spotify 在线试听缓存",
                subtitle: "清理在线播放产生的音频缓存文件",
                safety: .safeCache,
                iconSymbol: "music.note.list",
                relativePaths: [
                    "Library/Containers/com.netease.163music/Data/Library/Caches",
                    "Library/Caches/com.netease.163music",
                    "Library/Containers/com.tencent.QQMusicMac/Data/Library/Caches",
                    "Library/Caches/com.spotify.client"
                ],
                recreateEmptyDirs: false
            ),
            RuleSpec(
                id: "doubao-cache",
                category: .dailyApps,
                title: "豆包桌面端与输入法缓存日志",
                subtitle: "清理豆包运行缓存与旧日志，不影响词库与快捷键设置",
                safety: .safeCache,
                iconSymbol: "waveform.circle",
                relativePaths: [
                    "Library/Caches/com.bytedance.doubao*",
                    "Library/Application Support/Doubao/Cache",
                    "Library/Logs/Doubao*"
                ],
                recreateEmptyDirs: false
            ),

            // --- 系统缓存 / 日志 / 废纸篓 ---
            RuleSpec(
                id: "system-logs-crash",
                category: .systemJunk,
                title: "应用运行日志与崩溃诊断报告 (~/Library/Logs)",
                subtitle: "清理旧软件运行日志与历史崩溃转储",
                safety: .safeCache,
                iconSymbol: "doc.text.below.ecg",
                relativePaths: [
                    "Library/Logs",
                    "Library/DiagnosticReports"
                ],
                recreateEmptyDirs: true
            ),
            RuleSpec(
                id: "macos-trash",
                category: .systemJunk,
                title: "系统废纸篓 (~/.Trash)",
                subtitle: "清空废纸篓中尚未彻底释放空间的已删文件",
                safety: .reviewRecommended,
                iconSymbol: "trash.circle",
                relativePaths: [".Trash"],
                recreateEmptyDirs: true
            )
        ]
    }

    // MARK: - 2. App Deep Uninstaller & Orphan Residuals

    public func scanInstalledApps() -> [InstalledAppInfo] {
        let appDirs = ["/Applications", home + "/Applications"]
        var appPaths: [String] = []

        for dir in appDirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for item in items {
                let full = dir + "/" + item
                if item.hasSuffix(".app") {
                    appPaths.append(full)
                } else {
                    // Check one subfolder level (e.g. /Applications/Utilities or vendor folders)
                    var isDir: ObjCBool = false
                    if item != "Utilities", FileManager.default.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue,
                       let subItems = try? FileManager.default.contentsOfDirectory(atPath: full) {
                        for sub in subItems where sub.hasSuffix(".app") {
                            appPaths.append(full + "/" + sub)
                        }
                    }
                }
            }
        }

        let lock = NSLock()
        var apps: [InstalledAppInfo] = []

        DispatchQueue.concurrentPerform(iterations: appPaths.count) { idx in
            let appPath = appPaths[idx]
            let plistPath = appPath + "/Contents/Info.plist"
            guard let plist = NSDictionary(contentsOfFile: plistPath),
                  let bundleId = plist["CFBundleIdentifier"] as? String,
                  !bundleId.hasPrefix("com.apple.") else {
                return
            }

            let rawName = (plist["CFBundleDisplayName"] as? String)
                ?? (plist["CFBundleName"] as? String)
                ?? ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
            let version = (plist["CFBundleShortVersionString"] as? String) ?? ""
            let appSize = Self.allocatedSize(ofPath: appPath)
            let residuals = self.discoverAppResiduals(appPath: appPath, appName: rawName, bundleId: bundleId, appSize: appSize)

            let info = InstalledAppInfo(
                name: rawName,
                bundleId: bundleId,
                version: version,
                appPath: appPath,
                appSizeBytes: appSize,
                residuals: residuals
            )

            lock.lock()
            apps.append(info)
            lock.unlock()
        }

        apps.sort { $0.totalSizeBytes > $1.totalSizeBytes }
        return apps
    }

    public func discoverAppResiduals(appPath: String, appName: String, bundleId: String, appSize: Int64) -> [AppResidualItem] {
        var items: [AppResidualItem] = [
            AppResidualItem(path: appPath, kindLabel: "应用程序本体 (.app)", sizeBytes: appSize, isAppBundle: true, isSelected: true)
        ]

        let hasFDA = Self.hasFullDiskAccess()
        let lib = home + "/Library"
        let cleanAppName = appName.trimmingCharacters(in: .whitespacesAndNewlines)

        // Exact direct paths by bundleId and appName
        var candidates: [(String, String)] = [
            ("\(lib)/Application Support/\(bundleId)", "应用支持数据"),
            ("\(lib)/Caches/\(bundleId)", "缓存目录"),
            ("\(lib)/Preferences/\(bundleId).plist", "偏好设置 (.plist)"),
            ("\(lib)/Saved Application State/\(bundleId).savedState", "窗口保存状态"),
            ("\(lib)/HTTPStorages/\(bundleId)", "网络存储缓存"),
            ("\(lib)/WebKit/\(bundleId)", "WebKit 缓存"),
            ("\(lib)/Cookies/\(bundleId).binarycookies", "Cookies"),
            ("\(lib)/Logs/\(bundleId)", "运行日志")
        ]
        if hasFDA {
            candidates.append(("\(lib)/Containers/\(bundleId)", "沙盒容器 (Container)"))
        }

        if cleanAppName.count >= 3 {
            candidates.append(("\(lib)/Application Support/\(cleanAppName)", "应用支持数据"))
            candidates.append(("\(lib)/Caches/\(cleanAppName)", "缓存目录"))
            candidates.append(("\(lib)/Logs/\(cleanAppName)", "运行日志"))
        }

        // Prefix/group matches in Group Containers & LaunchAgents & Preferences/ByHost
        if hasFDA {
            let groupDir = "\(lib)/Group Containers"
            if let groups = try? FileManager.default.contentsOfDirectory(atPath: groupDir) {
                for g in groups where g.localizedCaseInsensitiveContains(bundleId) {
                    candidates.append(("\(groupDir)/\(g)", "共享组容器 (Group Container)"))
                }
            }
        }

        let agentsDir = "\(lib)/LaunchAgents"
        if let agents = try? FileManager.default.contentsOfDirectory(atPath: agentsDir) {
            for a in agents where a.localizedCaseInsensitiveContains(bundleId) {
                candidates.append(("\(agentsDir)/\(a)", "开机自启守护项 (LaunchAgent)"))
            }
        }

        let byHostDir = "\(lib)/Preferences/ByHost"
        if let byHosts = try? FileManager.default.contentsOfDirectory(atPath: byHostDir) {
            for h in byHosts where h.hasPrefix(bundleId + ".") {
                candidates.append(("\(byHostDir)/\(h)", "主机偏好设置"))
            }
        }

        var seen: Set<String> = [appPath]
        for (path, label) in candidates {
            let std = (path as NSString).standardizingPath
            guard !seen.contains(std), FileManager.default.fileExists(atPath: std) else { continue }
            seen.insert(std)
            let sz = Self.allocatedSize(ofPath: std)
            items.append(AppResidualItem(path: std, kindLabel: label, sizeBytes: sz, isAppBundle: false, isSelected: true))
        }

        return items
    }

    /// Finds leftover Containers / Caches / Saved States belonging to apps not found in /Applications or running processes.
    public func scanOrphanResiduals(installedBundleIds: Set<String>) -> [OrphanResidualGroup] {
        let hasFDA = Self.hasFullDiskAccess()
        var knownIds = Set(installedBundleIds.map { $0.lowercased() })
        // Exclude any currently running application (e.g. launched from ~/Downloads or an external drive)
        for running in NSWorkspace.shared.runningApplications {
            if let bid = running.bundleIdentifier?.lowercased() {
                knownIds.insert(bid)
            }
        }
        let lowerInstalled = knownIds
        let lib = home + "/Library"
        var scanDirs: [(String, String, String)] = [
            ("\(lib)/Saved Application State", "孤儿窗口状态", ".savedState"),
            ("\(lib)/HTTPStorages", "孤儿网络缓存", ""),
            ("\(lib)/Caches", "孤儿缓存目录", "")
        ]
        if hasFDA {
            scanDirs.insert(("\(lib)/Containers", "孤儿沙盒容器", ""), at: 0)
        }

        var grouped: [String: [AppResidualItem]] = [:]

        for (dirPath, label, stripSuffix) in scanDirs {
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: dirPath) else { continue }
            for child in children {
                let rawId = (!stripSuffix.isEmpty && child.hasSuffix(stripSuffix))
                    ? String(child.dropLast(stripSuffix.count))
                    : child
                // Only match valid reverse-DNS bundle identifiers (e.g. com.vendor.app), skipping Apple/system ones
                let parts = rawId.split(separator: ".")
                guard parts.count >= 3,
                      !rawId.lowercased().hasPrefix("com.apple."),
                      !rawId.lowercased().hasPrefix("group."),
                      !rawId.contains(" ") else {
                    continue
                }
                let lowerId = rawId.lowercased()
                if lowerInstalled.contains(lowerId) { continue }
                // Skip if any installed bundleId is a prefix or vice-versa (helper apps!)
                if lowerInstalled.contains(where: { lowerId.hasPrefix($0 + ".") || $0.hasPrefix(lowerId + ".") }) {
                    continue
                }

                let fullPath = dirPath + "/" + child
                let sz = Self.allocatedSize(ofPath: fullPath)
                guard sz >= 1_000_000 else { continue }
                grouped[rawId, default: []].append(
                    AppResidualItem(path: fullPath, kindLabel: label, sizeBytes: sz, isAppBundle: false, isSelected: true)
                )
            }
        }

        var groups: [OrphanResidualGroup] = grouped.compactMap { bundleId, items in
            let total = items.reduce(0) { $0 + $1.sizeBytes }
            guard total >= 5_000_000 else { return nil }
            return OrphanResidualGroup(bundleId: bundleId, items: items, isSelected: false)
        }
        groups.sort { $0.totalSizeBytes > $1.totalSizeBytes }
        return groups
    }

    // MARK: - 3. Large Files Radar (>= threshold)

    public func scanLargeFiles(minSizeBytes: Int64) -> [LargeFileItem] {
        var found: [LargeFileItem] = []
        let cPaths: [UnsafeMutablePointer<CChar>?] = [strdup(home), nil]
        defer { if let p = cPaths[0] { free(p) } }

        guard let fts = fts_open(cPaths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            return []
        }
        defer { fts_close(fts) }

        let skipDirNames: Set<String> = [
            ".Trash", "Library", ".git", "node_modules", ".app", ".photoslibrary", ".musiclibrary"
        ]

        while let ent = fts_read(fts) {
            let info = Int32(ent.pointee.fts_info)
            let path = String(cString: ent.pointee.fts_path)
            let name = (path as NSString).lastPathComponent

            if info == FTS_D {
                if path != home {
                    if skipDirNames.contains(name) || name.hasSuffix(".app") || name.hasSuffix(".photoslibrary") {
                        fts_set(fts, ent, FTS_SKIP)
                        continue
                    }
                }
            } else if info == FTS_F {
                if let statPtr = ent.pointee.fts_statp {
                    let realBytes = Int64(statPtr.pointee.st_blocks) * 512
                    let logicalBytes = Int64(statPtr.pointee.st_size)
                    let effectiveBytes = max(realBytes, min(logicalBytes, realBytes > 0 ? realBytes : logicalBytes))
                    if effectiveBytes >= minSizeBytes {
                        found.append(LargeFileItem(
                            path: path,
                            name: name,
                            parentPath: (path as NSString).deletingLastPathComponent,
                            sizeBytes: effectiveBytes,
                            modifiedAt: TimeInterval(statPtr.pointee.st_mtimespec.tv_sec),
                            category: LargeFileCategory.classify(filename: name),
                            isSelected: false
                        ))
                    }
                }
            }
        }

        found.sort { $0.sizeBytes > $1.sizeBytes }
        if found.count > 500 {
            found = Array(found.prefix(500))
        }
        return found
    }

    // MARK: - Safe Clean Execution

    public struct CleanExecutionSummary: Sendable {
        public let removedPaths: [String]
        public let freedBytes: Int64
        public let errors: [String]
    }

    public func executeClean(
        targets: [(path: String, estimatedBytes: Int64, recreateEmptyDir: Bool)],
        permanent: Bool,
        allowAdminPrivilegeFallback: Bool = false
    ) -> CleanExecutionSummary {
        var removed: [String] = []
        var freed: Int64 = 0
        var errors: [String] = []
        var privilegedCandidates: [(stdPath: String, folder: String?, folderId: String?, appName: String, dev: Int32, ino: UInt64, estimatedBytes: Int64, recreateEmptyDir: Bool, originalError: String)] = []

        for target in targets {
            let std = (target.path as NSString).standardizingPath
            guard isSafeToRemove(std) else {
                errors.append("已拦截高危路径：\(std)")
                continue
            }
            guard FileManager.default.fileExists(atPath: std) || isSymlinkAtPath(std) else { continue }

            // Special handling for ~/.Trash: pin real directory fd with O_NOFOLLOW so a symlink swap can never escape!
            if std == home + "/.Trash" {
                guard permanent else {
                    errors.append("系统废纸篓仅在「直接永久删除」模式下执行清空")
                    continue
                }
                let trashErr = emptyTrashPinnedFD(trashPath: std)
                if let trashErr {
                    errors.append(trashErr)
                } else {
                    removed.append(std)
                    freed += target.estimatedBytes
                }
                continue
            }

            do {
                if permanent {
                    do {
                        try FileManager.default.removeItem(atPath: std)
                    } catch {
                        // Root-owned .app bundles in /Applications (e.g. .pkg / App Store installs) fail with EACCES/permission error.
                        // Do not partially strip an .app bundle without privileges; escalate cleanly if explicitly allowed!
                        if std.hasPrefix("/Applications/") || isPermissionError(error) {
                            throw error
                        }
                        // If a live process recreated a file inside a cache directory during deletion,
                        // remove removable children individually and report any remaining failures accurately.
                        if let children = try? FileManager.default.contentsOfDirectory(atPath: std), !children.isEmpty {
                            var childFailures = 0
                            var childRemoved = 0
                            for child in children {
                                do {
                                    try FileManager.default.removeItem(atPath: std + "/" + child)
                                    childRemoved += 1
                                } catch {
                                    childFailures += 1
                                }
                            }
                            if childRemoved == 0 {
                                throw error
                            }
                            if childFailures > 0 {
                                errors.append("\((std as NSString).lastPathComponent)：部分项被占用跳过（\(childFailures) 项）")
                            }
                        } else {
                            throw error
                        }
                    }
                } else {
                    try FileManager.default.trashItem(at: URL(fileURLWithPath: std), resultingItemURL: nil)
                }

                // Verify removal BEFORE recreating any empty cache directory so failures are never miscounted!
                let actuallyGone = !FileManager.default.fileExists(atPath: std) && !isSymlinkAtPath(std)
                if actuallyGone {
                    removed.append(std)
                    freed += target.estimatedBytes
                    if target.recreateEmptyDir {
                        do {
                            try FileManager.default.createDirectory(atPath: std, withIntermediateDirectories: true)
                        } catch {
                            errors.append("\((std as NSString).lastPathComponent)：已清空但重建空目录失败（\(error.localizedDescription)）")
                        }
                    }
                } else if target.recreateEmptyDir {
                    if errors.isEmpty {
                        removed.append(std)
                        freed += target.estimatedBytes
                    }
                }
            } catch {
                // Escalate explicitly authorized /Applications/*.app or /Applications/<folder>/*.app bundles
                // (matching scanInstalledApps() depth, excluding Utilities and nested .app bundles).
                if allowAdminPrivilegeFallback, isEligibleForPrivilegedAppRemoval(std),
                   let parts = Self.privilegedAppRelativeComponents(std) {
                    var folderId: String?
                    var folderValid = true
                    if let folder = parts.folder {
                        var folderSt = stat()
                        if lstat("/Applications/" + folder, &folderSt) == 0,
                           (folderSt.st_mode & S_IFMT) == S_IFDIR {
                            folderId = "\(folderSt.st_dev):\(folderSt.st_ino)"
                        } else {
                            folderValid = false
                        }
                    }
                    var st = stat()
                    if folderValid && lstat(std, &st) == 0 {
                        privilegedCandidates.append((std, parts.folder, folderId, parts.appName, st.st_dev, st.st_ino, target.estimatedBytes, target.recreateEmptyDir, error.localizedDescription))
                    } else {
                        errors.append("\((std as NSString).lastPathComponent)：\(error.localizedDescription)")
                    }
                } else if isPermissionError(error) && std.hasPrefix("/Applications/") && !isEligibleForPrivilegedAppRemoval(std) {
                    errors.append("\((std as NSString).lastPathComponent)：权限不足且不在自动提权范围内，请在访达中手动移除或使用软件自带卸载器（\(error.localizedDescription)）")
                } else {
                    errors.append("\((std as NSString).lastPathComponent)：\(error.localizedDescription)")
                }
            }
        }

        // Batch-escalate permission-blocked /Applications/*.app bundles via macOS native Touch ID / Administrator dialog,
        // verifying exact (st_dev, st_ino) and non-symlink ancestors AFTER authorization to eliminate TOCTOU.
        if !privilegedCandidates.isEmpty {
            let privError = executePrivilegedAppRemoval(candidates: privilegedCandidates, permanent: permanent)
            for item in privilegedCandidates {
                let stillExists = FileManager.default.fileExists(atPath: item.stdPath) || isSymlinkAtPath(item.stdPath)
                if !stillExists {
                    removed.append(item.stdPath)
                    freed += item.estimatedBytes
                    if item.recreateEmptyDir {
                        do {
                            try FileManager.default.createDirectory(atPath: item.stdPath, withIntermediateDirectories: true)
                        } catch {
                            errors.append("\((item.stdPath as NSString).lastPathComponent)：已删除但重建空目录失败（\(error.localizedDescription)）")
                        }
                    }
                } else {
                    let reason = privError ?? item.originalError
                    errors.append("\((item.stdPath as NSString).lastPathComponent)：\(reason)")
                }
            }
        }

        return CleanExecutionSummary(removedPaths: removed, freedBytes: freed, errors: errors)
    }

    /// Empties `~/.Trash` using an `O_DIRECTORY | O_NOFOLLOW` pinned directory descriptor and `unlinkat`,
    /// eliminating path-based symlink TOCTOU races and accurately reporting enumeration/removal failures.
    private func emptyTrashPinnedFD(trashPath: String) -> String? {
        let fd = open(trashPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else {
            if errno == ELOOP || errno == ENOTDIR {
                return "已拦截异常的废纸篓路径（非真实目录）"
            }
            return "无法打开系统废纸篓（\(String(cString: strerror(errno)))）"
        }
        guard let dir = fdopendir(fd) else {
            let err = errno
            close(fd)
            return "无法读取系统废纸篓内容（\(String(cString: strerror(err)))）"
        }
        defer { closedir(dir) }

        let dirFD = dirfd(dir)
        var failedCount = 0
        var enumError: Int32 = 0
        while true {
            errno = 0
            guard let ent = readdir(dir) else {
                enumError = errno
                break
            }
            let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            if !Self.removeRelativeEntry(parentFD: dirFD, name: name) {
                failedCount += 1
            }
        }
        if enumError != 0 {
            return "读取系统废纸篓失败（\(String(cString: strerror(enumError)))）"
        }
        if failedCount > 0 {
            return "系统废纸篓有 \(failedCount) 项因权限或占用未能清空"
        }
        return nil
    }

    private static func removeRelativeEntry(parentFD: Int32, name: String) -> Bool {
        var st = stat()
        guard fstatat(parentFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
            return errno == ENOENT
        }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            let childFD = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard childFD >= 0 else { return false }
            guard let subDir = fdopendir(childFD) else {
                close(childFD)
                return false
            }
            let subFD = dirfd(subDir)
            var allOk = true
            while true {
                errno = 0
                guard let ent = readdir(subDir) else {
                    if errno != 0 { allOk = false }
                    break
                }
                let childName = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) {
                        String(cString: $0)
                    }
                }
                if childName == "." || childName == ".." { continue }
                if !removeRelativeEntry(parentFD: subFD, name: childName) {
                    allOk = false
                }
            }
            closedir(subDir)
            guard allOk else { return false }
            return unlinkat(parentFD, name, AT_REMOVEDIR) == 0
        } else {
            return unlinkat(parentFD, name, 0) == 0
        }
    }

    /// Runs strictly inside the elevated QuickFind helper invocation (`--qf-privileged-app-remove`).
    /// Performs 100% FD-pinned (`O_DIRECTORY | O_NOFOLLOW`, `fstatat`, `mkdirat`, `renameatx_np(..., RENAME_EXCL)`, `fchown`, `unlinkat`)
    /// operations so path-based TOCTOU is eliminated completely.
    public static func runPrivilegedHelperCLI(arguments: [String]) -> Int32 {
        guard arguments.count >= 8, (arguments.count - 6) % 2 == 0 else { return 2 }
        let mode = arguments[0]
        let expectedAppsId = arguments[1]
        let trashPath = arguments[2]
        let expectedTrashId = arguments[3]
        guard let uidVal = UInt32(arguments[4]), let gidVal = UInt32(arguments[5]) else { return 2 }

        let appsFD = open("/Applications", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard appsFD >= 0 else { return 11 }
        defer { close(appsFD) }
        var appsSt = stat()
        guard fstat(appsFD, &appsSt) == 0, "\(appsSt.st_dev):\(appsSt.st_ino)" == expectedAppsId else { return 11 }

        var trashFD: Int32 = -1
        if mode == "trash" {
            trashFD = open(trashPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard trashFD >= 0 else { return 12 }
            var tSt = stat()
            guard fstat(trashFD, &tSt) == 0,
                  "\(tSt.st_dev):\(tSt.st_ino)" == expectedTrashId,
                  tSt.st_uid == uidVal else {
                close(trashFD)
                return 12
            }
        }
        defer { if trashFD >= 0 { close(trashFD) } }

        var idx = 6
        while idx + 1 < arguments.count {
            let rawRelPath = arguments[idx]
            let expectedIdSpec = arguments[idx + 1]
            idx += 2

            guard let parsed = parsePrivilegedRelativeEntry(relPath: rawRelPath, expectedIdSpec: expectedIdSpec) else {
                return 13
            }

            let parentFD: Int32
            var closeParentFD = false
            if let folderName = parsed.folder, let expectedFolderId = parsed.expectedFolderId {
                let subFD = openat(appsFD, folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard subFD >= 0 else { return 14 }
                var subSt = stat()
                guard fstat(subFD, &subSt) == 0,
                      "\(subSt.st_dev):\(subSt.st_ino)" == expectedFolderId else {
                    close(subFD)
                    return 14
                }
                parentFD = subFD
                closeParentFD = true
            } else {
                parentFD = appsFD
            }
            defer { if closeParentFD { close(parentFD) } }

            let appName = parsed.appName
            let expectedId = parsed.expectedAppId

            var targetSt = stat()
            guard fstatat(parentFD, appName, &targetSt, AT_SYMLINK_NOFOLLOW) == 0,
                  "\(targetSt.st_dev):\(targetSt.st_ino)" == expectedId else {
                return 14
            }

            if mode == "permanent" {
                guard removeVerifiedRelativeEntry(parentFD: parentFD, name: appName, expectedId: expectedId) else { return 15 }
            } else if mode == "trash" {
                let stageName = "QuickFind_Trashed_\(UUID().uuidString)"
                // 1. Create exclusive root-owned staging dir via pinned trashFD (cannot follow symlink or collide)
                guard mkdirat(trashFD, stageName, 0o700) == 0 else { return 16 }
                let stageFD = openat(trashFD, stageName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard stageFD >= 0 else {
                    _ = unlinkat(trashFD, stageName, AT_REMOVEDIR)
                    return 16
                }
                // 2. Atomically move app bundle FD-to-FD exclusively (RENAME_EXCL)
                let moved = renameatx_np(parentFD, appName, stageFD, appName, UInt32(RENAME_EXCL)) == 0
                if !moved {
                    close(stageFD)
                    _ = unlinkat(trashFD, stageName, AT_REMOVEDIR)
                    return 17
                }
                // 3. Verify the moved item's inode matches pre-authorized expectedId; if a swapped entry was moved, restore it immediately!
                var verifySt = stat()
                let idMatches = (fstatat(stageFD, appName, &verifySt, AT_SYMLINK_NOFOLLOW) == 0)
                    && ("\(verifySt.st_dev):\(verifySt.st_ino)" == expectedId)
                if !idMatches {
                    _ = renameatx_np(stageFD, appName, parentFD, appName, UInt32(RENAME_EXCL))
                    close(stageFD)
                    _ = unlinkat(trashFD, stageName, AT_REMOVEDIR)
                    return 14
                }
                // 4. ONLY AFTER move & inode verification succeed, transfer staging directory ownership via pinned FD and check return value!
                guard fchown(stageFD, uidVal, gidVal) == 0 else {
                    close(stageFD)
                    return 19
                }
                close(stageFD)
            } else {
                return 2
            }
        }
        return 0
    }

    private static func removeVerifiedRelativeEntry(parentFD: Int32, name: String, expectedId: String) -> Bool {
        var st = stat()
        guard fstatat(parentFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0,
              "\(st.st_dev):\(st.st_ino)" == expectedId else {
            return false
        }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            let childFD = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard childFD >= 0 else { return false }
            var childSt = stat()
            guard fstat(childFD, &childSt) == 0,
                  "\(childSt.st_dev):\(childSt.st_ino)" == expectedId else {
                close(childFD)
                return false
            }
            guard let subDir = fdopendir(childFD) else {
                close(childFD)
                return false
            }
            let subFD = dirfd(subDir)
            var allOk = true
            while true {
                errno = 0
                guard let ent = readdir(subDir) else {
                    if errno != 0 { allOk = false }
                    break
                }
                let childName = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) {
                        String(cString: $0)
                    }
                }
                if childName == "." || childName == ".." { continue }
                if !removeRelativeEntry(parentFD: subFD, name: childName) {
                    allOk = false
                }
            }
            closedir(subDir)
            guard allOk else { return false }
            var postSt = stat()
            guard fstatat(parentFD, name, &postSt, AT_SYMLINK_NOFOLLOW) == 0,
                  "\(postSt.st_dev):\(postSt.st_ino)" == expectedId else {
                return false
            }
            return unlinkat(parentFD, name, AT_REMOVEDIR) == 0
        } else {
            return unlinkat(parentFD, name, 0) == 0
        }
    }

    private func isSymlinkAtPath(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// Parses an allowlisted `/Applications/*.app` or `/Applications/<folder>/*.app` path
    /// (matching `scanInstalledApps()` depth, excluding `Utilities` and nested `.app` bundles).
    static func privilegedAppRelativeComponents(_ path: String) -> (folder: String?, appName: String)? {
        let prefix = "/Applications/"
        guard path.hasPrefix(prefix), path.hasSuffix(".app") else {
            return nil
        }
        let suffix = String(path.dropFirst(prefix.count))
        let parts = suffix.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        switch parts.count {
        case 1:
            let appName = parts[0]
            guard !appName.isEmpty, appName != ".", appName != "..", appName.hasSuffix(".app") else {
                return nil
            }
            return (nil, appName)
        case 2:
            let folder = parts[0]
            let appName = parts[1]
            guard !folder.isEmpty, folder != ".", folder != "..",
                  folder != "Utilities", !folder.hasSuffix(".app"),
                  !appName.isEmpty, appName != ".", appName != "..", appName.hasSuffix(".app") else {
                return nil
            }
            return (folder, appName)
        default:
            return nil
        }
    }

    static func parsePrivilegedRelativeEntry(
        relPath: String,
        expectedIdSpec: String
    ) -> (folder: String?, expectedFolderId: String?, appName: String, expectedAppId: String)? {
        guard !relPath.isEmpty, !relPath.hasPrefix("/"),
              let parts = privilegedAppRelativeComponents("/Applications/" + relPath) else {
            return nil
        }
        let idParts = expectedIdSpec.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if let folder = parts.folder {
            guard idParts.count == 2,
                  isValidDevInoSpec(idParts[0]),
                  isValidDevInoSpec(idParts[1]) else {
                return nil
            }
            return (folder, idParts[0], parts.appName, idParts[1])
        } else {
            guard idParts.count == 1, isValidDevInoSpec(idParts[0]) else {
                return nil
            }
            return (nil, nil, parts.appName, idParts[0])
        }
    }

    private static func isValidDevInoSpec(_ value: String) -> Bool {
        let pair = value.split(separator: ":", omittingEmptySubsequences: false)
        return pair.count == 2 && Int32(pair[0]) != nil && UInt64(pair[1]) != nil
    }

    /// Strict allowlist for privileged removal: direct `/Applications/*.app` bundles or one-level vendor subfolder
    /// `/Applications/<folder>/*.app` bundles (excluding `Utilities`, nested `.app` bundles, and deeper paths).
    func isEligibleForPrivilegedAppRemoval(_ path: String) -> Bool {
        guard isSafeToRemove(path) else {
            return false
        }
        return Self.privilegedAppRelativeComponents(path) != nil
    }

    private func isPermissionError(_ error: Error) -> Bool {
        let nsErr = error as NSError
        if nsErr.domain == NSCocoaErrorDomain {
            if nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError {
                return true
            }
        }
        if nsErr.domain == NSPOSIXErrorDomain {
            if nsErr.code == Int(EACCES) || nsErr.code == Int(EPERM) {
                return true
            }
        }
        if let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }

    /// Prompts macOS native Touch ID / Administrator dialog to remove validated `/Applications/*.app` or `/Applications/<folder>/*.app` bundles.
    /// Re-verifies non-symlink `/Applications`, optional `<folder>`, and exact `(st_dev, st_ino)` AFTER privilege elevation (TOCTOU-safe).
    private func executePrivilegedAppRemoval(
        candidates: [(stdPath: String, folder: String?, folderId: String?, appName: String, dev: Int32, ino: UInt64, estimatedBytes: Int64, recreateEmptyDir: Bool, originalError: String)],
        permanent: Bool
    ) -> String? {
        let safeCandidates = candidates.filter { isEligibleForPrivilegedAppRemoval($0.stdPath) }
        guard !safeCandidates.isEmpty else { return "路径未通过安全校验" }

        guard let helperExec = Bundle.main.executablePath,
              FileManager.default.isExecutableFile(atPath: helperExec) else {
            return "无法定位 QuickFind 提权辅助程序路径"
        }

        // Capture exact (dev:ino) of /Applications and ~/.Trash BEFORE privilege elevation;
        // the elevated helper re-opens both with O_DIRECTORY | O_NOFOLLOW and executes strictly via directory FDs!
        var appsSt = stat()
        guard lstat("/Applications", &appsSt) == 0, (appsSt.st_mode & S_IFMT) == S_IFDIR else {
            return "无法校验 /Applications 目录身份"
        }
        let expectedAppsId = "\(appsSt.st_dev):\(appsSt.st_ino)"

        let trashPath = home + "/.Trash"
        var expectedTrashId = "0:0"
        if !permanent {
            var trashSt = stat()
            guard lstat(trashPath, &trashSt) == 0, (trashSt.st_mode & S_IFMT) == S_IFDIR else {
                return "无法安全访问用户废纸篓，请切换为「直接永久删除」后重试"
            }
            expectedTrashId = "\(trashSt.st_dev):\(trashSt.st_ino)"
        }

        let uid = getuid()
        let gid = getgid()
        var argv: [String] = [
            helperExec,
            "--qf-privileged-app-remove",
            permanent ? "permanent" : "trash",
            expectedAppsId,
            trashPath,
            expectedTrashId,
            "\(uid)",
            "\(gid)"
        ]
        for item in safeCandidates {
            if let folder = item.folder, let folderId = item.folderId {
                argv.append("\(folder)/\(item.appName)")
                argv.append("\(folderId)/\(item.dev):\(item.ino)")
            } else {
                argv.append(item.appName)
                argv.append("\(item.dev):\(item.ino)")
            }
        }

        let shellCmd = argv.map(Self.shellSingleQuote).joined(separator: " ")

        // Escape for AppleScript string literal
        let escapedForAS = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let scriptSource = "do shell script \"\(escapedForAS)\" with administrator privileges"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", scriptSource]
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = FileHandle.nullDevice

        final class Box: @unchecked Sendable { var data = Data() }
        let errBox = Box()
        let group = DispatchGroup()
        group.enter()
        do {
            try process.run()
        } catch {
            group.leave()
            return "无法拉起管理员授权：\(error.localizedDescription)"
        }
        DispatchQueue.global(qos: .utility).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        process.waitUntilExit()
        group.wait()

        if process.terminationStatus == 0 {
            return nil
        }
        let msg = String(data: errBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if msg.contains("-128") || msg.localizedCaseInsensitiveContains("cancel") {
            return "已取消管理员密码授权（该应用属系统/root 权限安装，需授权后才能卸载）"
        }
        return msg.isEmpty ? "管理员权限删除失败（目标可能已变动或被占用）" : msg
    }

    private static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func isSafeToRemove(_ path: String) -> Bool {
        let forbiddenExact: Set<String> = [
            "/", "/System", "/Users", "/Applications", "/Library", "/bin", "/sbin", "/usr", "/var", "/private",
            home,
            home + "/Desktop",
            home + "/Documents",
            home + "/Downloads",
            home + "/Projects",
            home + "/Pictures",
            home + "/Movies",
            home + "/Music",
            home + "/Library",
            home + "/Library/Application Support",
            home + "/Library/Caches",
            home + "/Library/Containers",
            home + "/Library/Preferences",
            home + "/Library/Keychains",
            home + "/.ssh",
            home + "/.gnupg"
        ]
        if forbiddenExact.contains(path) { return false }
        if path.hasPrefix("/System/") || path.hasPrefix(home + "/Library/Keychains/") || path.hasPrefix(home + "/.ssh/") {
            return false
        }
        guard path.hasPrefix(home + "/") || path.hasPrefix("/Applications/") else {
            return false
        }

        // Walk every ANCESTOR component with lstat() to prevent escaping via parent symlinks
        // (while still allowing unlinking a leaf symlink inside /Applications or ~ safely).
        let components = (path as NSString).pathComponents
        var prefix = ""
        for comp in components.dropLast() {
            if comp == "/" {
                prefix = "/"
                continue
            }
            prefix = prefix == "/" ? "/\(comp)" : "\(prefix)/\(comp)"
            var st = stat()
            if lstat(prefix, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFLNK {
                    return false
                }
            }
        }

        // Also verify resolved parent directory remains strictly inside allowed boundary
        let parentPath = (path as NSString).deletingLastPathComponent
        let resolvedParent = URL(fileURLWithPath: parentPath).resolvingSymlinksInPath().path
        if resolvedParent == "/Applications" || resolvedParent.hasPrefix("/Applications/") {
            return true
        }
        if resolvedParent == home || resolvedParent.hasPrefix(home + "/") {
            let resolvedLeaf = resolvedParent + "/" + (path as NSString).lastPathComponent
            if forbiddenExact.contains(resolvedLeaf) { return false }
            if resolvedLeaf.hasPrefix(home + "/Library/Keychains/") || resolvedLeaf.hasPrefix(home + "/.ssh/") {
                return false
            }
            return true
        }
        return false
    }

    // MARK: - Fast Allocated Size via POSIX fts_open

    public static func allocatedSize(ofPath path: String) -> Int64 {
        var st = stat()
        guard lstat(path, &st) == 0 else { return 0 }
        let mode = st.st_mode & S_IFMT
        if mode == S_IFLNK { return 0 }
        if mode != S_IFDIR {
            let blocks = Int64(st.st_blocks) * 512
            return blocks > 0 ? blocks : Int64(st.st_size)
        }

        let cPaths: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
        defer { if let p = cPaths[0] { free(p) } }

        guard let fts = fts_open(cPaths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            return 0
        }
        defer { fts_close(fts) }

        var total: Int64 = 0
        while let ent = fts_read(fts) {
            let info = Int32(ent.pointee.fts_info)
            if info == FTS_F || info == FTS_SL || info == FTS_DEFAULT {
                if let sp = ent.pointee.fts_statp {
                    total += Int64(sp.pointee.st_blocks) * 512
                }
            }
        }
        return total
    }

    /// Supports single `*` wildcard segments inside relative rule paths (e.g. `Library/Caches/com.bytedance.doubao*`).
    private func expandSimpleGlob(_ pattern: String) -> [String] {
        guard pattern.contains("*") else {
            return [pattern]
        }

        let components = pattern.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var currentPaths: [String] = [""]

        for (idx, comp) in components.enumerated() {
            if idx == 0 && comp.isEmpty {
                currentPaths = ["/"]
                continue
            }
            guard !comp.isEmpty else { continue }

            if comp.contains("*") {
                let regexPattern = "^" + NSRegularExpression.escapedPattern(for: comp)
                    .replacingOccurrences(of: "\\*", with: ".*") + "$"
                guard let regex = try? NSRegularExpression(pattern: regexPattern, options: [.caseInsensitive]) else {
                    return []
                }
                var nextPaths: [String] = []
                for base in currentPaths {
                    guard let children = try? FileManager.default.contentsOfDirectory(atPath: base) else { continue }
                    for child in children {
                        let range = NSRange(child.startIndex..<child.endIndex, in: child)
                        if regex.firstMatch(in: child, options: [], range: range) != nil {
                            nextPaths.append(base == "/" ? "/\(child)" : "\(base)/\(child)")
                        }
                    }
                }
                currentPaths = nextPaths
            } else {
                currentPaths = currentPaths.map { $0 == "/" ? "/\(comp)" : "\($0)/\(comp)" }
            }
        }
        return currentPaths
    }
}
