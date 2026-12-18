import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var statusCountMenuItem: NSMenuItem?
    private let quickTranslation = QuickTranslationController()
    private var hotkeyManager: GlobalHotkeyManager?
    private var mainPanel: FloatingSearchPanel?

    private var fileIndex: FileIndex!
    private var workspaceState: WorkspaceState!
    private var searchViewModel: SearchViewModel!
    private var imageViewerViewModel: ImageViewerViewModel!
    private var captureViewModel: CaptureViewModel!
    private var recorderViewModel: RecorderViewModel!
    private var cleanerViewModel: CleanerViewModel!
    private var pendingExternalOpenURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = AppSettings.shared
        _ = syncActivationPolicy(windowVisible: false)
        setupMainMenu()

        fileIndex = FileIndex(config: settings.snapshotConfig())
        workspaceState = WorkspaceState()
        searchViewModel = SearchViewModel(fileIndex: fileIndex, settings: settings)
        imageViewerViewModel = ImageViewerViewModel(settings: settings)
        captureViewModel = CaptureViewModel(settings: settings)
        recorderViewModel = RecorderViewModel(settings: settings)
        cleanerViewModel = CleanerViewModel(fileIndex: fileIndex)

        wireCallbacks(settings: settings)
        setupMainPanel(settings: settings)
        setupStatusBar()
        setupGlobalHotkeys()
        quickTranslation.configureWebSelection(settings.webSelection)
        quickTranslation.configureRepeatedSpace(settings.repeatedSpaceTranslation)

        fileIndex.start(autoReindexMinutes: settings.autoReindexMinutes)

        if !pendingExternalOpenURLs.isEmpty {
            let urls = pendingExternalOpenURLs
            pendingExternalOpenURLs.removeAll()
            handleExternalOpenURLs(urls)
        } else {
            presentTab(.search)
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        if imageViewerViewModel == nil {
            pendingExternalOpenURLs.append(contentsOf: urls)
            return
        }
        handleExternalOpenURLs(urls)
    }

    private func handleExternalOpenURLs(_ urls: [URL]) {
        if let firstImage = urls.first(where: { ImageViewerService.isSupportedImageURL($0) }) ?? urls.first {
            imageViewerViewModel.openURL(firstImage)
            presentTab(.viewer)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        fileIndex?.flushCacheSynchronously()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let panel = mainPanel, panel.isVisible {
            panel.bringToFrontPreservingFrame()
        } else {
            presentTab(workspaceState.activeTab)
        }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if let panel = mainPanel, panel.isVisible {
            panel.orderFront(nil)
            if !panel.isKeyWindow {
                panel.makeKey()
            }
        }
    }

    /// Dynamically updates macOS Dock & ⌘+Tab App Switcher visibility according to `AppSettings.shared.dockVisibilityMode`.
    /// Returns `true` when transitioning from `.accessory` into `.regular`.
    @discardableResult
    private func syncActivationPolicy(windowVisible: Bool) -> Bool {
        let shouldShow = AppSettings.shared.dockVisibilityMode.shouldShowInDockAndSwitcher(windowVisible: windowVisible)
        let target: NSApplication.ActivationPolicy = shouldShow ? .regular : .accessory
        let current = NSApp.activationPolicy()
        guard current != target else { return false }
        NSApp.setActivationPolicy(target)
        return target == .regular
    }

    // MARK: - Wiring

    private func wireCallbacks(settings: AppSettings) {
        searchViewModel.isSearchVisible = { [weak self] in
            guard let self, let panel = self.mainPanel else { return false }
            return self.workspaceState.activeTab == .search && panel.isVisible && !panel.isMiniaturized && !NSApp.isHidden
        }
        workspaceState.onTabChanged = { [weak self] tab in
            guard let self = self else { return }
            switch tab {
            case .search:
                self.searchViewModel.refreshIfNeeded()
                if self.searchViewModel.isTranslationMode {
                    self.searchViewModel.isTranslationMode = false
                }
                self.workspaceState.bumpFocus()
            case .translate:
                if !self.searchViewModel.isTranslationMode {
                    self.searchViewModel.isTranslationMode = true
                }
                self.workspaceState.bumpFocus()
            case .cleaner:
                self.cleanerViewModel.refreshDiskSpace()
            default:
                break
            }
            self.mainPanel?.applyWindowStyle(for: tab, animateResize: true)
        }

        workspaceState.onRequestHideWindow = { [weak self] in
            self?.mainPanel?.dismissPanel(restorePreviousApp: true)
        }
        workspaceState.onRequestMinimizeWindow = { [weak self] in
            self?.mainPanel?.minimizeOrShrink()
        }
        workspaceState.onRequestZoomWindow = { [weak self] in
            self?.mainPanel?.toggleZoomWorkspace()
        }

        searchViewModel.onRequestDismiss = { [weak self] in
            self?.mainPanel?.dismissPanel(restorePreviousApp: true)
        }
        searchViewModel.onRequestOpenSettings = { [weak self] in
            self?.presentTab(.settings)
        }
        searchViewModel.onRequestOpenCleaner = { [weak self] in
            self?.presentTab(.cleaner)
        }
        searchViewModel.onRequestQuickLook = { [weak self] url in
            self?.mainPanel?.toggleQuickLook(for: url)
        }
        searchViewModel.onRequestOpenInImageViewer = { [weak self] url in
            self?.imageViewerViewModel.openURL(url)
            self?.presentTab(.viewer)
        }
        searchViewModel.onTranslationModeChanged = { [weak self] isTranslating in
            guard let self = self else { return }
            let target: WorkspaceTab = isTranslating ? .translate : .search
            if self.workspaceState.activeTab != target {
                self.workspaceState.activeTab = target
            }
        }

        imageViewerViewModel.onSendToAnnotationStudio = { [weak self] cgImage, title in
            self?.captureViewModel.loadImageForAnnotation(cgImage, title: title)
            self?.presentTab(.capture)
        }
        imageViewerViewModel.onStartRegionCapture = { [weak self] in
            self?.captureViewModel.startRegionCapture()
        }
        imageViewerViewModel.onDeletedFilePath = { [weak self] deletedPath in
            self?.fileIndex.removePathsImmediately([deletedPath])
        }

        captureViewModel.onHideMainWindowForCapture = { [weak self] in
            self?.mainPanel?.orderOut(nil)
        }
        captureViewModel.onShowCaptureTab = { [weak self] in
            self?.presentTab(.capture)
        }
        captureViewModel.excludedWindowNumbersProvider = { [weak self] in
            guard let num = self?.mainPanel?.windowNumber else { return [] }
            return [num]
        }

        recorderViewModel.onHideMainWindowForRecording = { [weak self] in
            self?.mainPanel?.orderOut(nil)
        }
        recorderViewModel.onShowRecorderTab = { [weak self] in
            self?.presentTab(.recorder)
        }
        recorderViewModel.onRecordingStateChanged = { [weak self] isRecording in
            self?.updateStatusBarIcon(isRecording: isRecording)
            self?.rebuildStatusMenu()
        }
        recorderViewModel.excludedWindowNumbersProvider = { [weak self] in
            guard let num = self?.mainPanel?.windowNumber else { return [] }
            return [num]
        }

        settings.onRepeatedSpaceChanged = { [weak self] enabled in
            self?.quickTranslation.configureRepeatedSpace(enabled)
        }
        settings.onWebSelectionChanged = { [weak self] enabled in
            self?.quickTranslation.configureWebSelection(enabled)
        }
        settings.registerHotkey = { [weak self] action, preset in
            self?.hotkeyManager?.register(action, preset: preset, prompt: true) ?? false
        }
        settings.onHotkeyChanged = { [weak self] in self?.rebuildStatusMenu() }
        settings.onShortcutRecordingChanged = { [weak self] handler in
            self?.hotkeyManager?.onShortcutDuringRecording = handler
        }
        settings.onAutoReindexIntervalChanged = { [weak self] minutes in
            self?.fileIndex.configureAutoReindex(minutes: minutes)
        }
        settings.onDockVisibilityModeChanged = { [weak self] _ in
            guard let self = self else { return }
            let isVisible = self.mainPanel?.isVisible ?? false
            let becameRegular = self.syncActivationPolicy(windowVisible: isVisible)
            if becameRegular && isVisible {
                DispatchQueue.main.async { [weak self] in
                    NSApp.activate(ignoringOtherApps: true)
                    self?.mainPanel?.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    // MARK: - Panel & Window Management

    private func setupMainPanel(settings: AppSettings) {
        let rootView = MainWorkspaceView(
            workspace: workspaceState,
            searchViewModel: searchViewModel,
            imageViewerViewModel: imageViewerViewModel,
            captureViewModel: captureViewModel,
            recorderViewModel: recorderViewModel,
            cleanerViewModel: cleanerViewModel,
            settings: settings
        )
        let hostingView = NSHostingView(rootView: rootView)
        // Prevent macOS 14+ NSHostingView from clamping NSWindow maxSize or pushing content down below the transparent toolbar
        hostingView.sizingOptions = []
        hostingView.safeAreaRegions = []
        let initialSize = WorkspaceTab.search.preferredWindowSize
        hostingView.frame = NSRect(origin: .zero, size: initialSize)

        let panel = FloatingSearchPanel(contentView: hostingView)
        panel.onMaximizedStateChanged = { [weak self] maximized in
            self?.workspaceState.isWindowMaximized = maximized
        }
        panel.onFullScreenStateChanged = { [weak self] inFS in
            self?.workspaceState.isWindowFullScreen = inFS
        }
        panel.onDidBecomeKey = { [weak self] in
            guard let self = self else { return }
            if self.workspaceState.activeTab == .search || self.workspaceState.activeTab == .translate {
                self.workspaceState.bumpFocus()
                self.searchViewModel.verifyVisibleMatchesOnShow()
                self.searchViewModel.refreshIfNeeded()
            }
        }
        panel.onSelectTab = { [weak self] tab in
            self?.presentTab(tab)
        }
        panel.onToggleSidebar = { [weak self] in
            self?.workspaceState.toggleSidebar()
        }
        panel.onDismissed = { [weak self] in
            self?.syncActivationPolicy(windowVisible: false)
        }
        mainPanel = panel
    }

    private func presentTab(_ tab: WorkspaceTab) {
        let wasVisible = mainPanel?.isVisible ?? false
        let wasSameTab = (workspaceState.activeTab == tab)
        if !wasSameTab {
            workspaceState.activeTab = tab
        } else {
            if tab == .search { searchViewModel.isTranslationMode = false }
            if tab == .translate { searchViewModel.isTranslationMode = true }
        }

        // Register in Dock & ⌘+Tab BEFORE activating the window so WindowServer adds QuickFind to the switcher immediately!
        let becameRegular = syncActivationPolicy(windowVisible: true)

        if wasVisible && wasSameTab && !tab.autoDismissesOnResignKey {
            mainPanel?.bringToFrontPreservingFrame()
        } else {
            mainPanel?.presentOnActiveScreen(for: tab)
        }

        if becameRegular {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, let panel = self.mainPanel, panel.isVisible else { return }
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
                panel.makeMain()
            }
        }

        if tab == .search || tab == .translate {
            workspaceState.bumpFocus()
        }
    }

    private func toggleSearchPanel() {
        guard let panel = mainPanel else { return }
        if panel.isVisible && panel.isKeyWindow && workspaceState.activeTab == .search {
            panel.dismissPanel(restorePreviousApp: true)
        } else {
            presentTab(.search)
        }
    }

    private func toggleTranslationPanel() {
        guard let panel = mainPanel else { return }
        if panel.isVisible && panel.isKeyWindow && workspaceState.activeTab == .translate {
            panel.dismissPanel(restorePreviousApp: true)
        } else {
            presentTab(.translate)
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 QuickFind", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menu Bar

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        updateStatusBarIcon(isRecording: false)
        rebuildStatusMenu()
    }

    private func updateStatusBarIcon(isRecording: Bool) {
        guard let button = statusItem?.button else { return }
        if isRecording {
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "QuickFind 正在录屏")
            button.contentTintColor = .systemRed
            button.toolTip = "QuickFind — 正在录屏（点击可停止）"
        } else {
            button.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "QuickFind")
            button.contentTintColor = nil
            button.toolTip = "QuickFind — 文件搜索 · 翻译 · 截图 · 录屏 · 清理"
        }
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let settings = AppSettings.shared

        if recorderViewModel.isRecording {
            let stopRecItem = NSMenuItem(title: "⏹ 停止当前桌面录屏 (\(recorderViewModel.formattedElapsed))", action: #selector(menuToggleScreenRecord), keyEquivalent: "")
            stopRecItem.target = self
            menu.addItem(stopRecItem)
            menu.addItem(.separator())
        }

        let showMainItem = NSMenuItem(title: "显示主界面 (QuickFind \(AppBrandInfo.versionDisplay))", action: #selector(menuShowMainWorkspace), keyEquivalent: "")
        showMainItem.target = self
        menu.addItem(showMainItem)
        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "文件搜索 (\(settings.currentHotkey.label))", action: #selector(menuOpenSearch), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let trPreset = settings.currentTranslateHotkey
        let trTitle = trPreset.isDisabled ? "即时翻译" : "即时翻译 (\(trPreset.label))"
        let openTrItem = NSMenuItem(title: trTitle, action: #selector(menuOpenTranslate), keyEquivalent: "")
        openTrItem.target = self
        menu.addItem(openTrItem)

        let viewerItem = NSMenuItem(title: "看图预览 (支持 PSD / WebP / 滚轮切图)", action: #selector(menuOpenImageViewer), keyEquivalent: "")
        viewerItem.target = self
        menu.addItem(viewerItem)

        menu.addItem(.separator())

        let regionPreset = settings.currentRegionCaptureHotkey
        let regionTitle = regionPreset.isDisabled ? "局部区域截图" : "局部区域截图 (\(regionPreset.label))"
        let regionItem = NSMenuItem(title: regionTitle, action: #selector(menuRegionCapture), keyEquivalent: "")
        regionItem.target = self
        menu.addItem(regionItem)

        let fullPreset = settings.currentFullCaptureHotkey
        let fullTitle = fullPreset.isDisabled ? "全屏截图" : "全屏截图 (\(fullPreset.label))"
        let fullItem = NSMenuItem(title: fullTitle, action: #selector(menuFullCapture), keyEquivalent: "")
        fullItem.target = self
        menu.addItem(fullItem)

        let delayRegionItem = NSMenuItem(title: "延时 3 秒局部截图（可截下拉菜单）", action: #selector(menuDelayedRegionCapture), keyEquivalent: "")
        delayRegionItem.target = self
        menu.addItem(delayRegionItem)

        let captureStudioItem = NSMenuItem(title: "打开截图与标注工作室", action: #selector(menuOpenCaptureStudio), keyEquivalent: "")
        captureStudioItem.target = self
        menu.addItem(captureStudioItem)

        let recPreset = settings.currentScreenRecordHotkey
        let recLabel = recorderViewModel.isRecording ? "停止桌面录屏" : "开始全屏录屏"
        let recTitle = recPreset.isDisabled ? recLabel : "\(recLabel) (\(recPreset.label))"
        let recItem = NSMenuItem(title: recTitle, action: #selector(menuToggleScreenRecord), keyEquivalent: "")
        recItem.target = self
        menu.addItem(recItem)

        let regionRecItem = NSMenuItem(title: "自定义区域录屏…", action: #selector(menuRegionRecord), keyEquivalent: "")
        regionRecItem.target = self
        menu.addItem(regionRecItem)

        menu.addItem(.separator())

        if settings.currentHotkey.isDoubleLeftCommand && !settings.hotkeyRegistrationOK {
            let permItem = NSMenuItem(title: "⚠️ 点击开启「输入监控」以全局生效双击左 ⌘", action: #selector(menuOpenInputMonitoring), keyEquivalent: "")
            permItem.target = self
            menu.addItem(permItem)
        }

        let countItem = NSMenuItem(title: "已索引 \(searchViewModel.indexedCount.formatted()) 项", action: nil, keyEquivalent: "")
        countItem.isEnabled = false
        statusCountMenuItem = countItem
        menu.addItem(countItem)

        let cleanerItem = NSMenuItem(title: "磁盘扫描与软件清理…", action: #selector(menuOpenCleaner), keyEquivalent: "d")
        cleanerItem.target = self
        menu.addItem(cleanerItem)

        let rebuildItem = NSMenuItem(title: "立即重建索引", action: #selector(menuRebuildIndex), keyEquivalent: "r")
        rebuildItem.target = self
        menu.addItem(rebuildItem)

        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 QuickFind", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    // MARK: - Global Hotkeys

    private func setupGlobalHotkeys() {
        let settings = AppSettings.shared
        let manager = GlobalHotkeyManager { [weak self] in
            Task { @MainActor in
                self?.toggleSearchPanel()
            }
        }
        manager.onTranslateTrigger = { [weak self] in
            Task { @MainActor in
                self?.quickTranslation.translateSelection { [weak self] in
                    self?.toggleTranslationPanel()
                }
            }
        }
        manager.onInputTranslation = { [weak self] in
            Task { @MainActor in self?.quickTranslation.translateInput() }
        }
        manager.onRegionCaptureTrigger = { [weak self] in
            Task { @MainActor in
                self?.captureViewModel.startRegionCapture()
            }
        }
        manager.onFullCaptureTrigger = { [weak self] in
            Task { @MainActor in
                self?.captureViewModel.startFullscreenCapture()
            }
        }
        manager.onScreenRecordTrigger = { [weak self] in
            Task { @MainActor in
                self?.recorderViewModel.toggleRecording()
            }
        }
        manager.onAccessibilityStatusChanged = { [weak self] trusted in
            Task { @MainActor in
                AppSettings.shared.hotkeyRegistrationOK = trusted
                self?.rebuildStatusMenu()
            }
        }

        for action in HotkeyAction.allCases {
            if !manager.register(action, preset: action.current(in: settings), prompt: action == .search) {
                settings.unavailableHotkeys.insert(action)
            }
        }
        hotkeyManager = manager
    }

    // MARK: - Menu Actions

    @objc private func menuShowMainWorkspace() { presentTab(workspaceState.activeTab) }
    @objc private func menuOpenSearch() { presentTab(.search) }
    @objc private func menuOpenTranslate() { presentTab(.translate) }
    @objc private func menuOpenImageViewer() { presentTab(.viewer) }
    @objc private func menuRegionCapture() { captureViewModel.startRegionCapture() }
    @objc private func menuFullCapture() { captureViewModel.startFullscreenCapture() }
    @objc private func menuDelayedRegionCapture() { captureViewModel.startRegionCapture(delaySeconds: 3) }
    @objc private func menuOpenCaptureStudio() { presentTab(.capture) }
    @objc private func menuToggleScreenRecord() { recorderViewModel.toggleRecording() }
    @objc private func menuRegionRecord() { recorderViewModel.startRegionRecording() }
    @objc private func menuOpenInputMonitoring() { GlobalHotkeyManager.openInputMonitoringSettings() }
    @objc private func menuOpenCleaner() { presentTab(.cleaner) }
    @objc private func menuRebuildIndex() { searchViewModel.rebuildIndex() }
    @objc private func menuOpenSettings() { presentTab(.settings) }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        let stats = fileIndex.currentStats()
        if stats.isIndexing {
            statusCountMenuItem?.title = "正在索引…（当前 \(stats.count.formatted()) 项）"
        } else {
            statusCountMenuItem?.title = "已索引 \(stats.count.formatted()) 项"
        }
    }
}
