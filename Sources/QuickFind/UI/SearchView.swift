import AppKit
import SwiftUI

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct SearchView: View {
    @ObservedObject var viewModel: SearchViewModel
    @Binding var focusToken: Int
    @State private var measuredInputHeight: CGFloat = 36
    @State private var isSelectingByMouse = false

    private var effectiveInputHeight: CGFloat {
        if viewModel.isEffectivelyTranslating {
            return min(max(measuredInputHeight, 78), 152)
        } else {
            return min(max(measuredInputHeight, 36), 116)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider().opacity(0.6)
            contentArea
            Divider().opacity(0.6)
            statusBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Multi-Line Scrollable TextBox Header

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top compact toolbar row
            HStack(spacing: 8) {
                Image(systemName: viewModel.isEffectivelyTranslating ? "character.book.closed.fill" : "magnifyingglass")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(viewModel.isEffectivelyTranslating ? Color.accentColor : Color.secondary)

                Text(viewModel.isEffectivelyTranslating ? "多引擎文本翻译" : "本地极速搜索")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(viewModel.isEffectivelyTranslating ? Color.accentColor : Color.secondary)

                if viewModel.query.count > 20 {
                    Text("\(viewModel.query.count) 字符")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                if !viewModel.query.isEmpty {
                    Button {
                        viewModel.query = ""
                    } label: {
                        Label("清空", systemImage: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("清空输入 (Esc)")
                }

                HStack(spacing: 4) {
                    OptionChip(
                        label: "清",
                        isActive: false,
                        tooltip: "打开磁盘扫描与软件连根卸载中心 (⌘D)"
                    ) {
                        viewModel.onRequestOpenCleaner?()
                    }

                    OptionChip(
                        label: "译",
                        isActive: viewModel.isEffectivelyTranslating,
                        tooltip: "切换翻译模式 (⌘T) — 也可直接输入 fy 词语"
                    ) {
                        viewModel.toggleTranslationMode()
                    }

                    if viewModel.isEffectivelyTranslating {
                        Menu {
                            ForEach(TranslationTargetLanguage.allCases) { lang in
                                Button {
                                    viewModel.translationTarget = lang
                                } label: {
                                    HStack {
                                        Text(lang.displayName)
                                        if viewModel.translationTarget == lang {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Text(viewModel.translationTarget.displayName)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.18))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("选择目标语言")
                    } else {
                        OptionChip(
                            label: ".*",
                            isActive: viewModel.options.regexMode,
                            tooltip: "纯正则模式 (⌘R) — 默认已自动识别 ^ $ | [] 等正则"
                        ) {
                            viewModel.toggleRegexMode()
                        }

                        OptionChip(
                            label: "Aa",
                            isActive: viewModel.options.caseSensitive,
                            tooltip: "区分大小写 (⌘I)"
                        ) {
                            viewModel.toggleCaseSensitive()
                        }

                        OptionChip(
                            label: "/",
                            isActive: viewModel.options.matchFullPath,
                            tooltip: "匹配完整路径 (⌘P)"
                        ) {
                            viewModel.toggleMatchFullPath()
                        }

                        Menu {
                            ForEach(FileTypeFilter.allCases) { filter in
                                Button {
                                    viewModel.options.typeFilter = filter
                                } label: {
                                    HStack {
                                        Text(filter.rawValue)
                                        if viewModel.options.typeFilter == filter {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Text(viewModel.options.typeFilter.rawValue)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    viewModel.options.typeFilter == .all
                                        ? Color.primary.opacity(0.06)
                                        : Color.accentColor.opacity(0.22)
                                )
                                .foregroundStyle(viewModel.options.typeFilter == .all ? .secondary : Color.accentColor)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("按文件/文件夹筛选")
                    }
                }
            }

            // Full-width auto-expanding & scrollable Text Box
            SearchTextField(
                text: $viewModel.query,
                measuredHeight: $measuredInputHeight,
                placeholder: viewModel.isEffectivelyTranslating
                    ? "输入或粘贴单词、长句、整篇多段文章（自动换行、超出可上下滚动，⇧+↵ 换行）…"
                    : "搜文件名（*.txt / ^前缀）、粘贴任意路径（/private/tmp/… 直达），或输入 fy 翻译…",
                isMultilineMode: viewModel.isEffectivelyTranslating,
                focusToken: focusToken,
                onMoveUp: { viewModel.moveSelection(delta: -1) },
                onMoveDown: { viewModel.moveSelection(delta: 1) },
                onTabComplete: { viewModel.autocompleteSelectedPath() },
                onSubmit: { cmdPressed in
                    if viewModel.isEffectivelyTranslating {
                        viewModel.copyPrimaryTranslation()
                    } else if cmdPressed {
                        viewModel.revealSelectedInFinder()
                    } else {
                        viewModel.openSelected()
                    }
                },
                onEscape: {
                    if !viewModel.query.isEmpty {
                        viewModel.query = ""
                    } else if viewModel.isTranslationMode {
                        viewModel.isTranslationMode = false
                    } else {
                        viewModel.onRequestDismiss?()
                    }
                },
                onCopyPath: { viewModel.copySelectedPath() },
                onQuickLook: { viewModel.quickLookSelected() },
                onMoveToTrash: { viewModel.moveSelectedToTrash() },
                onToggleRegex: { viewModel.toggleRegexMode() },
                onToggleCase: { viewModel.toggleCaseSensitive() },
                onTogglePath: { viewModel.toggleMatchFullPath() },
                onToggleTranslate: { viewModel.toggleTranslationMode() },
                onOpenCleaner: { viewModel.onRequestOpenCleaner?() },
                onCopyTranslationIndex: { idx in
                    if viewModel.isEffectivelyTranslating {
                        viewModel.copyTranslationAt(index: idx)
                    }
                },
                onOpenSettings: { viewModel.onRequestOpenSettings?() }
            )
            .frame(height: effectiveInputHeight)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(
                        viewModel.isEffectivelyTranslating
                            ? Color.accentColor.opacity(0.38)
                            : Color.primary.opacity(0.12),
                        lineWidth: 1
                    )
            )
            .animation(.easeOut(duration: 0.12), value: effectiveInputHeight)
        }
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 10)
    }

    // MARK: - Content Area

    @ViewBuilder
    private var contentArea: some View {
        if viewModel.isEffectivelyTranslating {
            translationContentArea
        } else {
            fileSearchContentArea
        }
    }

    @ViewBuilder
    private var translationContentArea: some View {
        let input = viewModel.translationInputText

        if input.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "character.bubble")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.accentColor.opacity(0.75))
                Text("多引擎即时翻译（DeepSeek + Google + 有道 + MyMemory + 离线词典）")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary)
                Text("直接输入单词或整段句子，自动中英互译；按 ↵ 复制第一条译文，按 ⌘1~⌘5 复制指定引擎结果")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.translationResults.isEmpty && viewModel.isTranslating {
            VStack(spacing: 10) {
                ProgressView()
                Text("正在请求翻译引擎…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    let validList = viewModel.translationResults.filter { !$0.text.isEmpty }
                    ForEach(viewModel.translationResults) { result in
                        let copyShortcutIdx = validList.firstIndex(where: { $0.id == result.id })
                        TranslationResultCard(
                            result: result,
                            shortcutNumber: copyShortcutIdx.map { $0 + 1 },
                            onCopy: { viewModel.copyTranslation(result) },
                            onSpeak: { viewModel.speakTranslation(result) },
                            onOpenSettings: { viewModel.onRequestOpenSettings?() }
                        )
                    }
                }
                .padding(12)
            }
        }
    }

    @ViewBuilder
    private var fileSearchContentArea: some View {
        let trimmed = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)

        if let errorMessage = viewModel.errorMessage {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 26))
                    .foregroundStyle(.orange)
                Text(errorMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if trimmed.isEmpty {
            emptyHomeView
        } else if viewModel.matches.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text("未找到匹配 “\(trimmed)” 的文件")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Text("试试 *.后缀、^开头，或")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                    Button("直接翻译 “\(trimmed)” (⌘T)") {
                        viewModel.isTranslationMode = true
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                if let notice = viewModel.noticeMessage, !notice.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: notice.contains("不存在") ? "folder.badge.questionmark" : "arrow.turn.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(notice.contains("不存在") ? Color.orange : Color.accentColor)
                        Text(notice)
                            .font(.system(size: 11.5))
                            .foregroundStyle(notice.contains("不存在") ? Color.orange : Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.03))
                    Divider().opacity(0.45)
                }
                resultsList(viewModel.matches)
            }
        }
    }

    private var emptyHomeView: some View {
        let recents = viewModel.recentEntries()
        return VStack(alignment: .leading, spacing: 0) {
            if !recents.isEmpty {
                Text("最近打开")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 4)

                resultsList(recents)
            } else {
                Spacer()
                syntaxCheatSheet
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var syntaxCheatSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("快速语法提示")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                SyntaxTipRow(example: "xx.txt", desc: "包含该名称的文件（精确匹配优先）")
                SyntaxTipRow(example: "*.png", desc: "通配符匹配所有 .png 文件")
                SyntaxTipRow(example: "^README", desc: "正则匹配以 README 开头")
                SyntaxTipRow(example: "\\.json$", desc: "正则匹配以 .json 结尾")
                SyntaxTipRow(example: "foo bar !old", desc: "多关键词 AND，! 排除词")
                SyntaxTipRow(example: "/private/tmp/…", desc: "输入任意路径或 ~/… 直接打开（未索引目录也可直达）")
                SyntaxTipRow(example: "fy 你好世界", desc: "前缀 fy / t / 翻译 即时多引擎翻译")
                SyntaxTipRow(example: "⌘D / 点右上「清」", desc: "磁盘缓存清理 & 软件连根卸载 & 大文件雷达")
            }
        }
        .padding(.horizontal, 28)
    }

    /// 鼠标点选的行本来就可见；若仍滚动居中，行会从指针下移走，导致双击和拖拽落到别的文件上。
    private func selectByMouse(_ index: Int) {
        guard index != viewModel.selectedIndex else { return }
        isSelectingByMouse = true
        viewModel.selectedIndex = index
    }

    private func resultsList(_ list: [SearchMatch]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, item in
                        ResultRowView(
                            match: item,
                            homePath: viewModel.homePath,
                            isSelected: idx == viewModel.selectedIndex
                        )
                        .id(item.id)
                        .overlay(
                            FileRowMouseLayer(
                                icon: FileIconCache.shared.icon(for: item.entry),
                                onSelect: { selectByMouse(idx) },
                                onOpen: { viewModel.open(item.entry) },
                                fileURL: { viewModel.draggableURL(for: item.entry) }
                            )
                        )
                        .contextMenu {
                            Button("打开") { viewModel.open(item.entry) }
                            if ImageViewerService.isSupportedImageURL(URL(fileURLWithPath: item.entry.path)) {
                                Button("在 QuickFind 看图器中打开") {
                                    viewModel.openInImageViewer(item.entry)
                                }
                            }
                            Button("在 Finder 中显示") { viewModel.revealInFinder(item.entry) }
                            Button("快速预览 (Quick Look)") {
                                viewModel.selectedIndex = idx
                                viewModel.quickLookSelected()
                            }
                            Divider()
                            Button("复制完整路径") { viewModel.copyPath(item.entry) }
                            Button("复制文件名") { viewModel.copyName(item.entry) }
                            Button("在终端中打开所在目录") { viewModel.openInTerminal(item.entry) }
                            Divider()
                            Button("移到废纸篓", role: .destructive) { viewModel.moveToTrash(item.entry) }
                        }
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
            }
            .onChange(of: viewModel.selectedIndex) { _, newIdx in
                if isSelectingByMouse {
                    isSelectingByMouse = false
                    return
                }
                guard newIdx >= 0, newIdx < list.count else { return }
                withAnimation(.easeOut(duration: 0.08)) {
                    proxy.scrollTo(list[newIdx].id, anchor: .center)
                }
            }
        }
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack(spacing: 10) {
            if let toast = viewModel.toastMessage {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            } else if viewModel.isEffectivelyTranslating {
                if viewModel.isTranslating {
                    ProgressView().controlSize(.mini)
                    Text("正在翻译…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Text("已返回 \(viewModel.translationResults.filter { !$0.text.isEmpty }.count) 个引擎结果")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else if viewModel.isIndexing {
                ProgressView()
                    .controlSize(.mini)
                Text("正在索引…（当前 \(viewModel.indexedCount.formatted()) 项）")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if !viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("匹配 \(viewModel.totalMatches.formatted()) 项 · \(String(format: "%.1f", viewModel.elapsedMs)) ms")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("已索引 \(viewModel.indexedCount.formatted()) 项")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 10) {
                if viewModel.isEffectivelyTranslating {
                    ShortcutHint(key: "↵", label: "复制首条")
                    ShortcutHint(key: "⌘1-5", label: "复制指定")
                    ShortcutHint(key: "⌘T", label: "返回搜文件")
                } else {
                    ShortcutHint(key: "↵", label: "打开")
                    ShortcutHint(key: "⌘↵", label: "Finder")
                    ShortcutHint(key: "⌘⌫", label: "删除")
                    ShortcutHint(key: "⌘T", label: "翻译")
                    ShortcutHint(key: "⌘D", label: "清理")
                }
                Button {
                    viewModel.onRequestOpenSettings?()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("设置 (⌘,)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }
}

// MARK: - Translation Card

private struct TranslationResultCard: View {
    let result: TranslationResult
    let shortcutNumber: Int?
    let onCopy: () -> Void
    let onSpeak: () -> Void
    let onOpenSettings: () -> Void

    private var badgeColor: Color {
        switch result.engine {
        case .deepseek: return .indigo
        case .google: return .blue
        case .youdao: return .red
        case .myMemory: return .teal
        case .systemDict: return .orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(result.displayTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(badgeColor.opacity(0.16))
                    .foregroundStyle(badgeColor)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                if let src = result.detectedSourceLang, !src.isEmpty {
                    Text("\(src) → \(result.targetLang)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                if result.elapsedMs > 0 {
                    Text("\(Int(result.elapsedMs)) ms")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                if result.needsApiKey {
                    Button("去填 API Key") {
                        onOpenSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                } else if !result.text.isEmpty {
                    if let num = shortcutNumber, num <= 5 {
                        Text("⌘\(num)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    Button(action: onSpeak) {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("朗读译文")

                    Button(action: onCopy) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("复制译文")
                }
            }

            if let error = result.error, result.text.isEmpty {
                Text(error)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            } else {
                Text(result.text)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = result.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(11)
        .background(Color.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - File Result Subviews

private struct ResultRowView: View {
    let match: SearchMatch
    let homePath: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: FileIconCache.shared.icon(for: match.entry))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    highlightedName
                        .font(.system(size: 13.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if match.entry.isApplication {
                        Text("应用")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(isSelected ? Color.white.opacity(0.24) : Color.indigo.opacity(0.16))
                            .foregroundStyle(isSelected ? Color.white : Color.indigo)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }

                Text(match.entry.displayParent(homePath: homePath))
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.82) : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 1) {
                Text(match.entry.formattedSize)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)

                Text(match.entry.formattedDate)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.70) : Color.secondary.opacity(0.75))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color.clear)
        )
    }

    private var highlightedName: Text {
        let name = match.entry.name
        guard !match.highlightRanges.isEmpty else {
            return Text(name).foregroundColor(isSelected ? .white : .primary)
        }

        var attributed = AttributedString(name)
        attributed.foregroundColor = isSelected ? .white : .primary

        for range in match.highlightRanges {
            if let attrRange = Range(range, in: attributed) {
                attributed[attrRange].foregroundColor = isSelected ? .yellow : .accentColor
                attributed[attrRange].font = .system(size: 13.5, weight: .bold)
            }
        }
        return Text(attributed)
    }
}

private struct OptionChip: View {
    let label: String
    let isActive: Bool
    let tooltip: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(isActive ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }
}

private struct SyntaxTipRow: View {
    let example: String
    let desc: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(example)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.14))
                .foregroundStyle(Color.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            Text(desc)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct ShortcutHint: View {
    let key: String
    let label: String

    var body: some View {
        HStack(spacing: 3) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            Text(label)
                .font(.system(size: 10.5))
        }
        .foregroundStyle(.secondary)
    }
}
