import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var statusCountMenuItem: NSMenuItem?
    private var hotkeyManager: GlobalHotkeyManager?
    private var searchPanel: FloatingSearchPanel?
    private var settingsWindow: NSWindow?
    private var cleanerWindow: NSWindow?
    private var cleanerViewModel: CleanerViewModel?

    private var fileIndex: FileIndex!
    private var viewModel: SearchViewModel!
    private let focusState = FocusTrigger()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()

        let settings = AppSettings.shared
        fileIndex = FileIndex(config: settings.snapshotConfig())
        viewModel = SearchViewModel(fileIndex: fileIndex, settings: settings)

        viewModel.onRequestDismiss = { [weak self] in
            self?.searchPanel?.dismissPanel(restorePreviousApp: true)
        }
        viewModel.onRequestOpenSettings = { [weak self] in
            self?.searchPanel?.dismissPanel(restorePreviousApp: false)
            self?.openSettingsWindow()
        }
        viewModel.onRequestOpenCleaner = { [weak self] in
            self?.searchPanel?.dismissPanel(restorePreviousApp: false)
            self?.openCleanerWindow()
        }
        viewModel.onRequestQuickLook = { [weak self] url in
            self?.searchPanel?.toggleQuickLook(for: url)
        }

        setupSearchPanel()
        setupStatusBar()
        setupGlobalHotkey()

        fileIndex.start(autoReindexMinutes: settings.autoReindexMinutes)

        // Periodically refresh menu bar count subtitle when menu opens
        settings.onHotkeyChanged = { [weak self] preset in
            let ok = self?.hotkeyManager?.register(preset: preset, promptAccessibilityIfNeeded: true) ?? false
            AppSettings.shared.hotkeyRegistrationOK = ok
            self?.rebuildStatusMenu()
        }
        settings.onTranslateHotkeyChanged = { [weak self] preset in
            _ = self?.hotkeyManager?.registerTranslate(preset: preset, promptAccessibilityIfNeeded: true)
            self?.rebuildStatusMenu()
        }
        settings.onAutoReindexIntervalChanged = { [weak self] minutes in
            self?.fileIndex.configureAutoReindex(minutes: minutes)
        }

        // Show search panel right away on first launch so user gets immediate feedback
        showSearchPanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSearchPanel()
        return true
    }

    // MARK: - Panel & Windows

    private func setupSearchPanel() {
        let rootView = SearchPanelHostView(viewModel: viewModel, focusTrigger: focusState)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(x: 0, y: 0, width: 760, height: 540)
        let panel = FloatingSearchPanel(contentView: hostingView)
        panel.onDidBecomeKey = { [weak self] in
            self?.focusState.bump()
            self?.viewModel.verifyVisibleMatchesOnShow()
        }
        searchPanel = panel
    }

    private func toggleSearchPanel() {
        guard let panel = searchPanel else { return }
        if panel.isVisible && panel.isKeyWindow && !viewModel.isTranslationMode {
            panel.dismissPanel(restorePreviousApp: true)
        } else {
            viewModel.isTranslationMode = false
            showSearchPanel()
        }
    }

    private func toggleTranslationPanel() {
        guard let panel = searchPanel else { return }
        if panel.isVisible && panel.isKeyWindow && viewModel.isTranslationMode {
            panel.dismissPanel(restorePreviousApp: true)
        } else {
            viewModel.isTranslationMode = true
            showSearchPanel()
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

    private func showSearchPanel() {
        guard let panel = searchPanel else { return }
        panel.presentOnActiveScreen()
        focusState.bump()
    }

    private func openSettingsWindow() {
        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let settingsView = SettingsView(settings: AppSettings.shared, viewModel: viewModel)
        let hosting = NSHostingController(rootView: settingsView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "QuickFind 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.center()
        window.isReleasedWhenClosed = false
        settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func openCleanerWindow() {
        if let existing = cleanerWindow {
            cleanerViewModel?.refreshDiskSpace()
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let vm = CleanerViewModel(fileIndex: fileIndex)
        cleanerViewModel = vm
        let cleanerView = CleanerWindowView(viewModel: vm)
        let hosting = NSHostingController(rootView: cleanerView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "QuickFind — 磁盘扫描与软件连根清理中心"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 920, height: 640))
        window.center()
        window.isReleasedWhenClosed = false
        cleanerWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Menu Bar

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "QuickFind")
            button.toolTip = "QuickFind — 极速本地文件搜索"
        }
        statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let hotkeyLabel = AppSettings.shared.currentHotkey.label
        let openItem = NSMenuItem(title: "打开文件搜索 (\(hotkeyLabel))", action: #selector(menuOpenSearch), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let trPreset = AppSettings.shared.currentTranslateHotkey
        let trTitle = trPreset.isDisabled ? "打开即时翻译" : "打开即时翻译 (\(trPreset.label))"
        let openTrItem = NSMenuItem(title: trTitle, action: #selector(menuOpenTranslate), keyEquivalent: "")
        openTrItem.target = self
        menu.addItem(openTrItem)

        if AppSettings.shared.currentHotkey.isDoubleLeftCommand && !AppSettings.shared.hotkeyRegistrationOK {
            let permItem = NSMenuItem(title: "⚠️ 点击开启「输入监控」以全局生效双击左 ⌘", action: #selector(menuOpenInputMonitoring), keyEquivalent: "")
            permItem.target = self
            menu.addItem(permItem)
        }

        let countItem = NSMenuItem(title: "已索引 \(viewModel.indexedCount.formatted()) 项", action: nil, keyEquivalent: "")
        countItem.isEnabled = false
        statusCountMenuItem = countItem
        menu.addItem(countItem)

        menu.addItem(.separator())

        let cleanerItem = NSMenuItem(title: "磁盘扫描与软件清理…", action: #selector(menuOpenCleaner), keyEquivalent: "d")
        cleanerItem.target = self
        menu.addItem(cleanerItem)

        let rebuildItem = NSMenuItem(title: "立即重建索引", action: #selector(menuRebuildIndex), keyEquivalent: "r")
        rebuildItem.target = self
        menu.addItem(rebuildItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 QuickFind", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    // MARK: - Global Hotkey

    private func setupGlobalHotkey() {
        let manager = GlobalHotkeyManager { [weak self] in
            Task { @MainActor in
                self?.toggleSearchPanel()
            }
        }
        manager.onTranslateTrigger = { [weak self] in
            Task { @MainActor in
                self?.toggleTranslationPanel()
            }
        }
        manager.onAccessibilityStatusChanged = { [weak self] trusted in
            Task { @MainActor in
                AppSettings.shared.hotkeyRegistrationOK = trusted
                self?.rebuildStatusMenu()
            }
        }
        let ok = manager.register(preset: AppSettings.shared.currentHotkey, promptAccessibilityIfNeeded: true)
        _ = manager.registerTranslate(preset: AppSettings.shared.currentTranslateHotkey, promptAccessibilityIfNeeded: false)
        AppSettings.shared.hotkeyRegistrationOK = ok
        hotkeyManager = manager
    }

    // MARK: - Menu Actions

    @objc private func menuOpenSearch() {
        viewModel.isTranslationMode = false
        showSearchPanel()
    }

    @objc private func menuOpenTranslate() {
        viewModel.isTranslationMode = true
        showSearchPanel()
    }

    @objc private func menuOpenInputMonitoring() {
        GlobalHotkeyManager.openInputMonitoringSettings()
    }

    @objc private func menuOpenCleaner() {
        openCleanerWindow()
    }

    @objc private func menuRebuildIndex() {
        viewModel.rebuildIndex()
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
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

@MainActor
private final class FocusTrigger: ObservableObject {
    @Published var token: Int = 0
    func bump() { token &+= 1 }
}

private struct SearchPanelHostView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject var focusTrigger: FocusTrigger

    var body: some View {
        SearchView(viewModel: viewModel, focusToken: $focusTrigger.token)
    }
}
