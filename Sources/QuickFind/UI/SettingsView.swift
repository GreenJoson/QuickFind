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
        }
        .frame(width: 540, height: 420)
        .padding(12)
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
