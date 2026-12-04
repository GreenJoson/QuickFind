import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var viewModel: SearchViewModel

    @State private var newExcludedName: String = ""
    @State private var launchAtLoginError: String?

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("常规", systemImage: "gearshape")
                }

            foldersTab
                .tabItem {
                    Label("索引目录", systemImage: "folder")
                }

            exclusionsTab
                .tabItem {
                    Label("过滤排除", systemImage: "line.3.horizontal.decrease.circle")
                }

            translationTab
                .tabItem {
                    Label("翻译", systemImage: "character.book.closed")
                }

            captureAndRecorderTab
                .tabItem {
                    Label("截图与录屏", systemImage: "camera.viewfinder")
                }

            aboutTab
                .tabItem {
                    Label("关于 QuickFind", systemImage: "info.circle")
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(14)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("呼出快捷键") {
                Picker("文件搜索快捷键", selection: $settings.hotkeyPresetId) {
                    ForEach(HotkeyPreset.allPresets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                }
                .pickerStyle(.menu)

                Picker("直接翻译快捷键", selection: $settings.translateHotkeyPresetId) {
                    ForEach(HotkeyPreset.allTranslatePresets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                }
                .pickerStyle(.menu)

                Picker("局部截图快捷键", selection: $settings.regionCaptureHotkeyPresetId) {
                    ForEach(HotkeyPreset.allRegionCapturePresets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                }
                .pickerStyle(.menu)

                Picker("全屏截图快捷键", selection: $settings.fullCaptureHotkeyPresetId) {
                    ForEach(HotkeyPreset.allFullCapturePresets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                }
                .pickerStyle(.menu)

                Picker("桌面录屏快捷键", selection: $settings.screenRecordHotkeyPresetId) {
                    ForEach(HotkeyPreset.allScreenRecordPresets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                }
                .pickerStyle(.menu)

                if settings.hotkeyRegistrationOK {
                    Text(settings.currentHotkey.leftCommandMode == .doubleTap
                        ? "已全局生效：连按两次左 ⌘ 即可呼出（同时保留免权限备用快捷键 ⌘ + ⇧ + 空格）。"
                        : settings.currentHotkey.leftCommandMode == .longPress
                        ? "已全局生效：按住左 ⌘ 0.55 秒即可呼出（同时保留免权限备用快捷键 ⌘ + ⇧ + 空格）。"
                        : "已生效：系统级快捷键，无需任何权限即可在任意软件下唤起。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if settings.currentHotkey.isDoubleLeftCommand {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("提示：备用快捷键「⌘ + ⇧ + 空格」目前已直接生效！若「左 ⌘ × 2」尚未响应，请在系统设置 → 输入监控里把 QuickFind 的开关关掉再重新打开一次即可。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        HStack(spacing: 8) {
                            Button("打开输入监控设置") {
                                GlobalHotkeyManager.openInputMonitoringSettings()
                            }
                            .controlSize(.small)

                            Button("打开辅助功能设置") {
                                GlobalHotkeyManager.openAccessibilitySettings()
                            }
                            .controlSize(.small)
                        }
                    }
                } else {
                    Text("当前快捷键可能已被其他应用占用，请切换其他组合。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("系统与性能") {
                Toggle("开机自动启动", isOn: Binding(
                    get: { settings.launchAtLoginEnabled },
                    set: { newValue in
                        do {
                            try settings.setLaunchAtLogin(newValue)
                            launchAtLoginError = nil
                        } catch {
                            launchAtLoginError = "设置失败（请从 /Applications/QuickFind.app 启动）：\(error.localizedDescription)"
                        }
                    }
                ))

                if let err = launchAtLoginError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Toggle("索引隐藏文件（以 . 开头的文件/目录）", isOn: $settings.includeHiddenFiles)
                    .onChange(of: settings.includeHiddenFiles) { _, _ in
                        viewModel.rebuildIndex()
                    }

                Toggle("截图时自动隐藏 QuickFind 窗口", isOn: $settings.captureHideMainWindow)
                Text("关闭后（默认）按 ⌥A / ⌥⇧A 截图不会退到后台，可直接截取 QuickFind 自身界面及任意其他软件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("定时全量校验索引", selection: $settings.autoReindexMinutes) {
                    Text("每 15 分钟").tag(15)
                    Text("每 30 分钟（推荐）").tag(30)
                    Text("每 1 小时").tag(60)
                    Text("每 6 小时").tag(360)
                    Text("关闭（仅实时监听）").tag(0)
                }
                .pickerStyle(.menu)

                Stepper("最多显示结果数：\(settings.maxResults)", value: $settings.maxResults, in: 50...1000, step: 50)
            }

            Section("当前索引状态") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已索引 \(viewModel.indexedCount.formatted()) 个文件/文件夹")
                            .font(.body)
                        if viewModel.lastIndexDuration > 0 {
                            Text("上次全量扫描耗时 \(String(format: "%.2f", viewModel.lastIndexDuration)) 秒 · FSEvents 实时监听中")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(viewModel.isIndexing ? "扫描中…" : "立即重建索引") {
                        viewModel.rebuildIndex()
                    }
                    .disabled(viewModel.isIndexing)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Folders Tab

    private var foldersTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("QuickFind 会扫描并实时监听以下目录（支持添加外接硬盘或整个磁盘 /）：")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                ForEach(settings.indexedPaths, id: \.self) { path in
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(role: .destructive) {
                            settings.indexedPaths.removeAll { $0 == path }
                            viewModel.rebuildIndex()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .disabled(settings.indexedPaths.count <= 1)
                    }
                }
            }
            .listStyle(.bordered)

            HStack {
                Button("添加目录 / 磁盘…") {
                    pickFolder()
                }

                Button("添加根目录 /") {
                    if !settings.indexedPaths.contains("/") {
                        settings.indexedPaths.append("/")
                        viewModel.rebuildIndex()
                    }
                }
                .disabled(settings.indexedPaths.contains("/"))

                Spacer()

                Button("恢复默认 (~)") {
                    let home = FileManager.default.homeDirectoryForCurrentUser.path
                    settings.indexedPaths = [home]
                    viewModel.rebuildIndex()
                }
            }
        }
        .padding(.top, 6)
    }

    // MARK: - Exclusions Tab

    private var exclusionsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("排除以下名称的目录或文件，可大幅提升索引速度并减少结果噪音：")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField("输入要排除的目录/文件名，如 dist、target、.cache", text: $newExcludedName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addExclusion() }

                Button("添加") { addExclusion() }
                    .disabled(newExcludedName.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            List {
                ForEach(settings.excludedNames, id: \.self) { name in
                    HStack {
                        Text(name)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            settings.excludedNames.removeAll { $0 == name }
                            viewModel.rebuildIndex()
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .listStyle(.bordered)

            HStack {
                Text("同时默认跳过系统缓存目录（Library/Caches 等）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认排除项") {
                    settings.excludedNames = AppSettings.defaultExcludedNames
                    settings.excludedSubpaths = AppSettings.defaultExcludedSubpaths
                    viewModel.rebuildIndex()
                }
            }
        }
        .padding(.top, 6)
    }

    // MARK: - Translation Tab

    private var translationTab: some View {
        Form {
            Section("DeepSeek AI 翻译（兼容 OpenAI 接口）") {
                Toggle("启用 DeepSeek AI 翻译", isOn: $settings.enableDeepSeek)
                SecureField("API Key (sk-...)", text: $settings.deepseekApiKey)
                TextField("Base URL", text: $settings.deepseekBaseURL)
                TextField("模型名称", text: $settings.deepseekModel)
                Text("默认官方地址 https://api.deepseek.com，模型 deepseek-chat；也支持任何 OpenAI 兼容中转站。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("免费免 Key 翻译引擎（并发对照）") {
                Toggle("Google 翻译（整句高质量，免费）", isOn: $settings.enableGoogle)
                Toggle("有道词典（单词/短语精准中文释义，免费）", isOn: $settings.enableYoudao)
                Toggle("MyMemory（多语言免费对照）", isOn: $settings.enableMyMemory)
                Toggle("macOS 系统离线词典（完全离线零延迟）", isOn: $settings.enableSystemDict)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Capture & Recorder Tab

    private var captureAndRecorderTab: some View {
        Form {
            Section("截图与录屏默认存放位置") {
                HStack {
                    Text(settings.captureSaveDirectory)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("选择目录…") {
                        pickCaptureDirectory()
                    }
                    Button("打开目录") {
                        let url = settings.ensureCaptureSaveDirectoryExists()
                        NSWorkspace.shared.open(url)
                    }
                }
            }

            Section("截图默认行为") {
                Toggle("截图时自动隐藏 QuickFind 主窗口（关闭可截自身）", isOn: $settings.captureHideMainWindow)
                Toggle("截图后自动复制到剪贴板（推荐）", isOn: $settings.captureAutoCopyToClipboard)
                Toggle("截图后同时自动保存到默认目录", isOn: $settings.captureAutoSaveToFolder)

                Picker("默认保存图片格式", selection: $settings.captureDefaultFormat) {
                    ForEach(ImageExportFormat.allCases) { fmt in
                        Text(fmt.displayName).tag(fmt.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("默认启用图片压缩", isOn: $settings.captureCompressionEnabled)

                if settings.captureCompressionEnabled {
                    HStack {
                        Text("默认画质：\(Int(settings.captureCompressionQuality * 100))%")
                        Slider(value: $settings.captureCompressionQuality, in: 0.25...0.95, step: 0.05)
                    }
                }

                TextField("默认水印文字", text: $settings.captureWatermarkText)
            }

            Section("桌面录屏默认配置") {
                Picker("录制帧率", selection: $settings.recordingFPS) {
                    Text("24 FPS（省体积）").tag(24)
                    Text("30 FPS（推荐）").tag(30)
                    Text("60 FPS（高流畅）").tag(60)
                }
                .pickerStyle(.segmented)

                Toggle("录制系统音频", isOn: $settings.recordingCaptureSystemAudio)
                if #available(macOS 15.0, *) {
                    Toggle("同时录制麦克风人声", isOn: $settings.recordingCaptureMicrophone)
                }

                Picker("默认 MP4 导出画质", selection: $settings.recordingExportPreset) {
                    ForEach(VideoExportPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset.rawValue)
                    }
                }
                .pickerStyle(.menu)

                HStack {
                    Text("屏幕录制权限")
                    Spacer()
                    Button("打开系统屏幕录制设置") {
                        ScreenCaptureService.openScreenRecordingSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var aboutTab: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 10)

            QuickFindBrandEmblem(size: 72)
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)

            VStack(spacing: 6) {
                Text(AppBrandInfo.name)
                    .font(.system(size: 24, weight: .bold))
                Text("版本 \(AppBrandInfo.version) (Build \(AppBrandInfo.build))")
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
            }

            Text("Everything for macOS · 100% 原生 Swift 一体化效率工作台")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Label("毫秒级本地文件搜索 · 实时 FSEvents · 任意路径直达", systemImage: "magnifyingglass")
                Label("5 引擎并发长文翻译 · 离线词典 · 语音朗读", systemImage: "character.book.closed")
                Label("全能看图器 · PSD/WebP/HEIC/RAW · 滚轮轮播 · 调色与格式关联", systemImage: "photo.on.rectangle.angled")
                Label("定格截图与标注 · 画笔/画圈/标题/马赛克/水印 · WebP 压缩", systemImage: "camera.viewfinder")
                Label("硬件加速桌面录屏 · MP4 时间轴裁剪与多档压缩", systemImage: "record.circle")
                Label("深度磁盘缓存清理 · 软件连根卸载 · 大文件雷达", systemImage: "sparkles")
            }
            .font(.system(size: 12.5))
            .padding(14)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 14) {
                if let repoURL = URL(string: "https://github.com/GreenJoson/QuickFind") {
                    Link("GitHub 开源主页", destination: repoURL)
                        .font(.system(size: 12.5, weight: .medium))
                }
                Text("·").foregroundStyle(.tertiary)
                Text("MIT License · Bundle ID: \(Bundle.main.bundleIdentifier ?? "app.quickfind.macos")")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pickCaptureDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.ensureCaptureSaveDirectoryExists()
        panel.prompt = "设为默认保存目录"
        if panel.runModal() == .OK, let url = panel.url {
            settings.captureSaveDirectory = url.path
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.prompt = "添加到索引"

        if panel.runModal() == .OK {
            var changed = false
            for url in panel.urls {
                let p = url.path
                if !settings.indexedPaths.contains(p) {
                    settings.indexedPaths.append(p)
                    changed = true
                }
            }
            if changed {
                viewModel.rebuildIndex()
            }
        }
    }

    private func addExclusion() {
        let cleaned = newExcludedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if !settings.excludedNames.contains(cleaned) {
            settings.excludedNames.append(cleaned)
            viewModel.rebuildIndex()
        }
        newExcludedName = ""
    }
}
