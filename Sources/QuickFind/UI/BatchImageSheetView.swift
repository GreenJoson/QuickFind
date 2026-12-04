import AppKit
import SwiftUI
import UniformTypeIdentifiers

public enum BatchToolboxTab: String, CaseIterable, Identifiable {
    case rename = "批量重命名"
    case resizeCompress = "批量改尺寸 / 智能压缩"

    public var id: String { rawValue }
}

struct BatchImageSheetView: View {
    @State var selectedTab: BatchToolboxTab
    @State private var targetURLs: [URL]

    // Tab 1: Batch Rename state
    @State private var renameConfig = BatchRenameConfig()
    @State private var renameStatus: String?
    @State private var renameErrors: [String] = []

    // Tab 2: Batch Resize & Compress state
    @State private var compressConfig = BatchCompressConfig()
    @State private var customPercentText: String = "50"
    @State private var customWidthText: String = ""
    @State private var customHeightText: String = ""
    @State private var sampleOriginalSize: (width: Int, height: Int) = (500, 500)
    @State private var isUpdatingDimensionField: Bool = false

    @State private var isRunningBatch: Bool = false
    @State private var isCancellingBatch: Bool = false
    @State private var activeBatchID: UUID?
    @State private var processedCount: Int = 0
    @State private var totalCount: Int = 0
    @State private var batchSummary: BatchProcessSummary?
    @State private var liveReports: [BatchItemProcessReport] = []
    @State private var batchTask: Task<Void, Never>?

    private let engines = BatchImageEngine.detectAvailableEngines()
    private let onRenameCompleted: ([(oldURL: URL, newURL: URL)]) -> Void
    private let onBatchOverwriteCompleted: () -> Void
    private let onDismiss: () -> Void

    private let variableChips: [(label: String, token: String)] = [
        ("原名", "{name}"),
        ("序号001", "{n:03}"),
        ("序号01", "{n:02}"),
        ("序号1", "{n}"),
        ("日期", "{date}"),
        ("时间", "{time}"),
        ("宽", "{w}"),
        ("高", "{h}"),
        ("目录名", "{parent}")
    ]

    init(
        initialURLs: [URL],
        initialTab: BatchToolboxTab = .rename,
        onRenameCompleted: @escaping ([(oldURL: URL, newURL: URL)]) -> Void,
        onBatchOverwriteCompleted: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self._selectedTab = State(initialValue: initialTab)
        self._targetURLs = State(initialValue: initialURLs)
        self.onRenameCompleted = onRenameCompleted
        self.onBatchOverwriteCompleted = onBatchOverwriteCompleted
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            fileStripBar
            Divider()

            Group {
                switch selectedTab {
                case .rename:
                    batchRenamePane
                case .resizeCompress:
                    batchResizeCompressPane
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 780, height: 610)
        .onAppear {
            refreshSampleImageDimensions()
        }
        .onChange(of: targetURLs) { _, _ in
            refreshSampleImageDimensions()
        }
        .onDisappear {
            activeBatchID = nil
            batchTask?.cancel()
        }
    }

    // MARK: - Header & Source File Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("图片批量工具箱")
                    .font(.system(size: 15, weight: .bold))
                Text("变量重命名 · 等比/自定义批量改尺寸 · 开源多算法智能压缩")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("", selection: $selectedTab) {
                ForEach(BatchToolboxTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 310)
            .disabled(isRunningBatch)

            Button {
                batchTask?.cancel()
                onDismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("关闭")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var fileStripBar: some View {
        HStack(spacing: 10) {
            Label("待处理图片：\(targetURLs.count) 张", systemImage: "photo.stack")
                .font(.system(size: 12, weight: .semibold))

            if let first = targetURLs.first {
                Text("参考尺寸：\(sampleOriginalSize.width)×\(sampleOriginalSize.height) px · \(first.deletingLastPathComponent().lastPathComponent)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Button("添加图片…") { pickMoreImages() }
                .controlSize(.small)
                .disabled(isRunningBatch)

            Button("选文件夹…") { pickFolder() }
                .controlSize(.small)
                .disabled(isRunningBatch)

            if !targetURLs.isEmpty {
                Button("清空") {
                    targetURLs.removeAll()
                    batchSummary = nil
                    liveReports.removeAll()
                }
                .controlSize(.small)
                .disabled(isRunningBatch)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: - Tab 1: Batch Rename

    private var renamePreviewRows: [BatchRenamePreviewRow] {
        BatchImageEngine.previewRename(urls: targetURLs, config: renameConfig)
    }

    private var batchRenamePane: some View {
        let rows = renamePreviewRows
        let conflictCount = rows.filter(\.hasConflict).count
        let changedCount = rows.filter { !$0.isUnchanged && !$0.hasConflict }.count

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                // Built-in Templates
                HStack(spacing: 6) {
                    Text("常用模板")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(BatchRenameTemplate.presets) { tpl in
                                Button {
                                    renameConfig.pattern = tpl.pattern
                                    renameStatus = nil
                                } label: {
                                    Text(tpl.title)
                                        .font(.system(size: 11, weight: renameConfig.pattern == tpl.pattern ? .semibold : .regular))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(renameConfig.pattern == tpl.pattern ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                                        .foregroundStyle(renameConfig.pattern == tpl.pattern ? Color.accentColor : .primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .help("\(tpl.pattern)（\(tpl.description)）")
                            }
                        }
                    }
                }

                // Pattern input + Start index + Case mode
                HStack(spacing: 10) {
                    Text("命名规则")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 56, alignment: .leading)

                    TextField("例如 {name}_{n:03} 或 IMG_{date}_{n:03}", text: $renameConfig.pattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))

                    Stepper("起始 \(renameConfig.startNumber)", value: $renameConfig.startNumber, in: 0...9999)
                        .font(.system(size: 11.5))
                        .fixedSize()

                    Picker("", selection: $renameConfig.caseMode) {
                        ForEach(BatchRenameCaseMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 96)
                }

                // Variable quick-insert chips
                HStack(spacing: 6) {
                    Text("插入变量")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(variableChips, id: \.token) { chip in
                                Button {
                                    renameConfig.pattern += chip.token
                                } label: {
                                    HStack(spacing: 3) {
                                        Text(chip.label)
                                            .font(.system(size: 10.5))
                                        Text(chip.token)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.06))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Optional Find & Replace on original stem
                HStack(spacing: 10) {
                    Text("查找替换")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 56, alignment: .leading)
                    TextField("原名中要查找的字符（可选）", text: $renameConfig.findText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("替换为（留空即删除）", text: $renameConfig.replaceText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                }
            }
            .padding(14)

            Divider()

            // Live Preview Table
            if targetURLs.isEmpty {
                emptyFilesPlaceholder
            } else {
                List {
                    ForEach(rows) { row in
                        HStack(spacing: 10) {
                            Text(row.oldName)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Image(systemName: "arrow.right")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)

                            Text(row.newName)
                                .font(.system(size: 12, weight: row.isUnchanged ? .regular : .semibold, design: .monospaced))
                                .foregroundStyle(row.hasConflict ? .red : (row.isUnchanged ? .secondary : Color.accentColor))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if let err = row.conflictReason {
                                Text(err)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.red)
                                    .fixedSize()
                            } else if row.isUnchanged {
                                Text("无变化")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .font(.system(size: 12))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            Divider()

            // Bottom Action Bar
            HStack(spacing: 10) {
                if let status = renameStatus {
                    Text(status)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(renameErrors.isEmpty ? .green : .orange)
                } else if conflictCount > 0 {
                    Label("有 \(conflictCount) 项存在冲突，请调整规则或加入序号 {n:03}", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                } else {
                    Text("将重命名 \(changedCount) / \(rows.count) 张图片（自动保留原扩展名，安全防碰撞）")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    executeBatchRename(rows: rows)
                } label: {
                    Label("一键批量重命名 (\(changedCount))", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(changedCount == 0 || conflictCount > 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func executeBatchRename(rows: [BatchRenamePreviewRow]) {
        let result = BatchImageEngine.executeBatchRename(rows: rows)
        renameErrors = result.errors
        if !result.renamedPairs.isEmpty {
            let map = Dictionary(uniqueKeysWithValues: result.renamedPairs.map { ($0.oldURL.standardizedFileURL, $0.newURL) })
            targetURLs = targetURLs.map { map[$0.standardizedFileURL] ?? $0 }
            onRenameCompleted(result.renamedPairs)
        }
        if result.errors.isEmpty {
            renameStatus = "已完成！成功重命名 \(result.renamedPairs.count) 张图片"
        } else {
            renameStatus = "已重命名 \(result.renamedPairs.count) 张，\(result.errors.count) 张失败：\(result.errors.first ?? "")"
        }
    }

    // MARK: - Tab 2: Batch Resize & Smart Compression

    private var batchResizeCompressPane: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    resizeSectionCard
                    compressionSectionCard

                    if isRunningBatch || !liveReports.isEmpty {
                        resultsSectionCard
                    }
                }
                .padding(14)
            }

            Divider()

            HStack(spacing: 12) {
                if isRunningBatch {
                    ProgressView(value: Double(processedCount), total: Double(max(1, totalCount)))
                        .frame(width: 180)
                    Text("正在智能压缩处理 \(processedCount) / \(totalCount)…")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else if let summary = batchSummary {
                    let origStr = ImageExportService.formatByteCount(Int(summary.totalOriginalBytes))
                    let outStr = ImageExportService.formatByteCount(Int(summary.totalOutputBytes))
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("完成 \(summary.successCount) 张：\(origStr) → \(outStr)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        if summary.totalSavedBytes > 0 {
                            Text(String(format: "节省 %.1f%%", summary.totalSavedPercent))
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }
                } else {
                    Text("就绪：将对 \(targetURLs.count) 张图片执行尺寸调整与最优算法压缩")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let outDir = batchSummary?.outputDirectory, !isRunningBatch {
                    Button {
                        NSWorkspace.shared.open(outDir)
                    } label: {
                        Label("打开输出目录", systemImage: "folder")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                }

                if isRunningBatch {
                    Button(isCancellingBatch ? "正在停止…" : "停止") {
                        isCancellingBatch = true
                        batchTask?.cancel()
                    }
                    .buttonStyle(.bordered)
                    .disabled(isCancellingBatch)
                } else {
                    Button {
                        startBatchProcess()
                    } label: {
                        Label("开始批量处理 (\(targetURLs.count))", systemImage: "bolt.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(targetURLs.isEmpty)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private var resizeSectionCard: some View {
        let previewDims = BatchImageEngine.computeTargetSize(
            originalWidth: sampleOriginalSize.width,
            originalHeight: sampleOriginalSize.height,
            config: compressConfig.resize
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("1. 批量改变尺寸大小", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("示例：\(sampleOriginalSize.width)×\(sampleOriginalSize.height) → \(previewDims.width)×\(previewDims.height) px")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.10))
                    .clipShape(Capsule())
            }

            Picker("尺寸模式", selection: $compressConfig.resize.mode) {
                ForEach(BatchResizeModeKind.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            if compressConfig.resize.mode == .percentage {
                HStack(spacing: 6) {
                    Text("快捷比例")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    ForEach(BatchResizeConfig.percentagePresets, id: \.self) { pct in
                        let selected = abs(compressConfig.resize.percentage - pct) < 0.01
                        Button {
                            compressConfig.resize.percentage = pct
                            customPercentText = "\(Int(pct))"
                        } label: {
                            Text("\(Int(pct))%")
                                .font(.system(size: 11.5, weight: selected ? .bold : .medium, design: .monospaced))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(selected ? Color.accentColor : Color.primary.opacity(0.08))
                                .foregroundStyle(selected ? .white : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Text("自定义")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField("50", text: $customPercentText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 58)
                        .onChange(of: customPercentText) { _, newVal in
                            if let v = Double(newVal.trimmingCharacters(in: .whitespaces)), v >= 1, v <= 200 {
                                compressConfig.resize.percentage = v
                            }
                        }
                    Text("%")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            } else if compressConfig.resize.mode == .customPixels {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        HStack(spacing: 5) {
                            Text("宽 (W)")
                                .font(.system(size: 12, weight: .medium))
                            TextField("\(sampleOriginalSize.width)", text: $customWidthText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5, design: .monospaced))
                                .frame(width: 92)
                                .onChange(of: customWidthText) { _, newVal in
                                    handleWidthEdited(newVal)
                                }
                            Text("px").font(.system(size: 11)).foregroundStyle(.secondary)
                        }

                        Image(systemName: compressConfig.resize.lockAspectRatio ? "link" : "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(compressConfig.resize.lockAspectRatio ? Color.accentColor : .secondary)

                        HStack(spacing: 5) {
                            Text("高 (H)")
                                .font(.system(size: 12, weight: .medium))
                            TextField("\(sampleOriginalSize.height)", text: $customHeightText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5, design: .monospaced))
                                .frame(width: 92)
                                .onChange(of: customHeightText) { _, newVal in
                                    handleHeightEdited(newVal)
                                }
                            Text("px").font(.system(size: 11)).foregroundStyle(.secondary)
                        }

                        Toggle("锁定等宽高比", isOn: $compressConfig.resize.lockAspectRatio)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12, weight: .semibold))
                            .onChange(of: compressConfig.resize.lockAspectRatio) { _, locked in
                                if locked {
                                    recomputeLockedCompanionDimension()
                                }
                            }

                        Spacer()
                    }

                    Text(compressConfig.resize.lockAspectRatio
                         ? "已开启等宽比：修改宽或高时自动按原图比例同步另一边（如 500×500 宽改 250 → 自动 250×250；批量不同比例图片均按各自原比例缩放）。"
                         : "已关闭等宽比：宽高相互独立，按输入的精确宽 × 高强制输出。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var compressionSectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("2. 智能压缩算法与输出格式", systemImage: "cpu")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("自动竞速取最小体积")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Text("输出格式 / 算法")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 96, alignment: .leading)
                Picker("", selection: $compressConfig.outputFormat) {
                    ForEach(BatchOutputFormat.allCases) { fmt in
                        Text(fmt.rawValue).tag(fmt)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 270)

                Toggle("无损模式", isOn: $compressConfig.lossless)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                Spacer()
            }

            if !compressConfig.lossless {
                HStack(spacing: 12) {
                    Text("压缩画质 \(Int(round(compressConfig.quality * 100)))%")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .frame(width: 96, alignment: .leading)
                    Slider(value: $compressConfig.quality, in: 0.25...0.95, step: 0.05)
                    Text(compressConfig.quality >= 0.80 ? "肉眼无损推荐" : (compressConfig.quality >= 0.65 ? "高压缩均衡" : "极限最小体积"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 82, alignment: .trailing)
                }
            }

            HStack(spacing: 12) {
                Text("保存位置")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 96, alignment: .leading)
                Picker("", selection: $compressConfig.destination) {
                    ForEach(BatchOutputDestination.allCases) { dest in
                        Text(dest.rawValue).tag(dest)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 270)

                Toggle("绝不增大已压缩原图（未改尺寸时生效）", isOn: $compressConfig.preventBloat)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .disabled(compressConfig.outputFormat != .keepOriginal && compressConfig.outputFormat != .autoSmallest)

                Spacer()
            }

            // Detected GitHub Open-Source Engines Banner
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("本机已启用开源压缩引擎：")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(engines.activeSummaryBadges, id: \.self) { badge in
                        Text(badge)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.14))
                            .foregroundStyle(.green)
                            .clipShape(Capsule())
                    }
                }
                if let hint = engines.optionalInstallHint {
                    Text(hint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)
        }
        .padding(12)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var resultsSectionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("处理明细（自动展示每张图的最佳胜出算法与压缩率）")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 4) {
                ForEach(liveReports) { item in
                    HStack(spacing: 8) {
                        Text(item.sourceURL.lastPathComponent)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 175, alignment: .leading)

                        if let err = item.errorMessage {
                            Text("失败：\(err)")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                            Spacer()
                        } else {
                            Text("\(Int(item.outputSize.width))×\(Int(item.outputSize.height))")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 82, alignment: .leading)

                            Text("\(ImageExportService.formatByteCount(Int(item.originalBytes))) → \(ImageExportService.formatByteCount(Int(item.outputBytes)))")
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 148, alignment: .leading)

                            let pct = item.savedPercent
                            Text(pct >= 0.1 ? String(format: "-%.1f%%", pct) : "0%")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(pct >= 1.0 ? .green : .secondary)
                                .frame(width: 56, alignment: .trailing)

                            Spacer()

                            Text(item.winningAlgorithm)
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 8)
                    .background(Color.primary.opacity(0.025))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var emptyFilesPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("当前暂无待处理图片，请点击上方「添加图片…」或「选文件夹…」")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Dimension Linking Logic (Aspect-Locked vs Independent)

    private func refreshSampleImageDimensions() {
        guard let first = targetURLs.first,
              let dims = ImageViewerService.fastReadImageDimensions(url: first) else {
            return
        }
        sampleOriginalSize = dims
        if customWidthText.isEmpty && customHeightText.isEmpty {
            isUpdatingDimensionField = true
            customWidthText = "\(dims.width)"
            customHeightText = "\(dims.height)"
            compressConfig.resize.customWidth = dims.width
            compressConfig.resize.customHeight = dims.height
            isUpdatingDimensionField = false
        }
    }

    private func handleWidthEdited(_ newVal: String) {
        guard !isUpdatingDimensionField else { return }
        let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
        compressConfig.resize.anchorAxis = .width
        guard let rawW = Int(trimmed), rawW >= 1 else {
            compressConfig.resize.customWidth = nil
            return
        }
        let clampedW = min(rawW, BatchImageEngine.maxAllowedDimensionPx)
        compressConfig.resize.customWidth = clampedW
        if compressConfig.resize.lockAspectRatio && sampleOriginalSize.width > 0 {
            let synced = BatchImageEngine.computeTargetSize(
                originalWidth: sampleOriginalSize.width,
                originalHeight: sampleOriginalSize.height,
                config: compressConfig.resize
            )
            isUpdatingDimensionField = true
            if clampedW != rawW { customWidthText = "\(synced.width)" }
            customHeightText = "\(synced.height)"
            compressConfig.resize.customWidth = synced.width
            compressConfig.resize.customHeight = synced.height
            isUpdatingDimensionField = false
        }
    }

    private func handleHeightEdited(_ newVal: String) {
        guard !isUpdatingDimensionField else { return }
        let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
        compressConfig.resize.anchorAxis = .height
        guard let rawH = Int(trimmed), rawH >= 1 else {
            compressConfig.resize.customHeight = nil
            return
        }
        let clampedH = min(rawH, BatchImageEngine.maxAllowedDimensionPx)
        compressConfig.resize.customHeight = clampedH
        if compressConfig.resize.lockAspectRatio && sampleOriginalSize.height > 0 {
            let synced = BatchImageEngine.computeTargetSize(
                originalWidth: sampleOriginalSize.width,
                originalHeight: sampleOriginalSize.height,
                config: compressConfig.resize
            )
            isUpdatingDimensionField = true
            customWidthText = "\(synced.width)"
            if clampedH != rawH { customHeightText = "\(synced.height)" }
            compressConfig.resize.customWidth = synced.width
            compressConfig.resize.customHeight = synced.height
            isUpdatingDimensionField = false
        }
    }

    private func recomputeLockedCompanionDimension() {
        let synced = BatchImageEngine.computeTargetSize(
            originalWidth: sampleOriginalSize.width,
            originalHeight: sampleOriginalSize.height,
            config: compressConfig.resize
        )
        isUpdatingDimensionField = true
        customWidthText = "\(synced.width)"
        customHeightText = "\(synced.height)"
        compressConfig.resize.customWidth = synced.width
        compressConfig.resize.customHeight = synced.height
        isUpdatingDimensionField = false
    }

    // MARK: - Batch Runner & File Pickers

    private func startBatchProcess() {
        guard !targetURLs.isEmpty, !isRunningBatch else { return }
        let urls = targetURLs
        let cfg = compressConfig
        let runID = UUID()
        activeBatchID = runID
        isRunningBatch = true
        isCancellingBatch = false
        processedCount = 0
        totalCount = urls.count
        liveReports = []
        batchSummary = nil

        batchTask = Task {
            let summary = await BatchImageEngine.runBatchProcess(urls: urls, config: cfg) { done, total, report in
                Task { @MainActor in
                    guard self.activeBatchID == runID else { return }
                    self.processedCount = done
                    self.totalCount = total
                    self.liveReports.append(report)
                }
            }
            await MainActor.run {
                guard self.activeBatchID == runID else { return }
                self.batchSummary = summary
                self.isRunningBatch = false
                self.isCancellingBatch = false
                if cfg.destination == .overwriteOriginal {
                    self.onBatchOverwriteCompleted()
                }
            }
        }
    }

    private func pickMoreImages() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "加入批处理"
        if panel.runModal() == .OK {
            let existing = Set(targetURLs.map { $0.standardizedFileURL })
            let added = panel.urls
                .map { $0.standardizedFileURL }
                .filter { ImageViewerService.isSupportedImageURL($0) && !existing.contains($0) }
            targetURLs.append(contentsOf: added)
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "载入目录图片"
        if panel.runModal() == .OK, let dir = panel.url {
            let list = ImageViewerService.indexImagesInDirectory(dir)
            if !list.isEmpty {
                targetURLs = list
                batchSummary = nil
                liveReports.removeAll()
                renameStatus = nil
            }
        }
    }
}
