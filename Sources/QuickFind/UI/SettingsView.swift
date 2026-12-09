import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var viewModel: SearchViewModel

    @State private var newExcludedName: String = ""
    @State private var selectedAIProviderId: String = "groq"
    @State private var launchAtLoginError: String?

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label(L10n.t("常规"), systemImage: "gearshape")
                }

            foldersTab
                .tabItem {
                    Label(L10n.t("索引目录"), systemImage: "folder")
                }

            exclusionsTab
                .tabItem {
                    Label(L10n.t("过滤排除"), systemImage: "line.3.horizontal.decrease.circle")
                }

            translationTab
                .tabItem {
                    Label(L10n.t("翻译"), systemImage: "character.book.closed")
                }

            captureAndRecorderTab
                .tabItem {
                    Label(L10n.t("截图与录屏"), systemImage: "camera.viewfinder")
                }

            aboutTab
                .tabItem {
                    Label(L10n.t("关于 QuickFind"), systemImage: "info.circle")
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(14)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section(L10n.t("界面语言")) {
                Picker(L10n.t("界面语言"), selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .pickerStyle(.menu)
                Text("支持简体中文、English、繁體中文、日本語，切换后立即生效无需重启。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.t("全局快捷键")) {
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
                Picker("程序坞 (Dock) 与 ⌘Tab 显示", selection: $settings.dockVisibilityMode) {
                    ForEach(DockVisibilityMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                Text("推荐「打开窗口时显示」：使用看图预览/截图/录屏/清理等界面时，自动出现在底部程序坞与 ⌘ + Tab 切换器中，切去其他软件随时可点回；关闭窗口后自动收回状态栏不占程序坞。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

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
        let enabledCount = settings.aiProviders.filter(\.enabled).count
        let selectedIdx = settings.aiProviders.firstIndex(where: { $0.id == selectedAIProviderId }) ?? 0

        return Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("已启用 \(enabledCount) 个 AI 翻译厂商（支持多厂商同时并发对照）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }

                    // Multi-vendor preset selector grid (Groq, DeepSeek, SiliconFlow, Qwen, GLM, Kimi, Doubao, OpenRouter, OpenAI, Gemini, Ollama, Custom)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 7)], spacing: 7) {
                        ForEach(settings.aiProviders) { provider in
                            let isSelected = (provider.id == settings.aiProviders[selectedIdx].id)
                            Button {
                                selectedAIProviderId = provider.id
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(provider.enabled ? (provider.isConfigured ? Color.green : Color.orange) : Color.gray.opacity(0.35))
                                        .frame(width: 7, height: 7)
                                    Text(provider.name)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.4 : 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.vertical, 4)

                if settings.aiProviders.indices.contains(selectedIdx) {
                    let preset = AIProviderPreset.preset(for: settings.aiProviders[selectedIdx].id)
                    let binding = $settings.aiProviders[selectedIdx]

                    Toggle("启用 \(preset?.name ?? binding.wrappedValue.name)", isOn: binding.enabled)

                    if binding.wrappedValue.requiresApiKey {
                        SecureField("API Key (sk-... / gsk_...)", text: binding.apiKey)
                    } else {
                        Text("本地离线模型（无需 API Key，确保本机 Ollama 服务运行在 11434 端口即可）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        TextField("Base URL", text: binding.baseURL)
                        if let defaultURL = preset?.defaultBaseURL, binding.wrappedValue.baseURL != defaultURL {
                            Button("恢复默认") {
                                binding.wrappedValue.baseURL = defaultURL
                            }
                            .controlSize(.small)
                        }
                    }

                    TextField("模型名称", text: binding.model)

                    if let models = preset?.recommendedModels, !models.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("推荐常用/低价模型（点击一键填入）：")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(models, id: \.self) { m in
                                    let active = (binding.wrappedValue.model == m)
                                    Button {
                                        binding.wrappedValue.model = m
                                    } label: {
                                        Text(m)
                                            .font(.system(size: 10.5, weight: active ? .semibold : .regular, design: .monospaced))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                                            .foregroundStyle(active ? Color.accentColor : .primary)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if let tagline = preset?.tagline {
                        Text(tagline)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let kcErr = settings.keychainSaveError {
                        Text(kcErr)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            } header: {
                Text("多厂商 AI 翻译（支持国内外开源/低价模型与 OpenAI 兼容接口）")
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
