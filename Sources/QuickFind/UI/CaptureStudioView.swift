import AppKit
import SwiftUI

struct CaptureStudioView: View {
    @ObservedObject var viewModel: CaptureViewModel

    @State private var showWatermarkPopover: Bool = false
    @State private var activeDragStart: CGPoint?
    @State private var activeDragCurrent: CGPoint?
    @State private var activeBrushPoints: [CGPoint] = []
    @State private var customColor: Color = .red

    private let strokeWidths: [(String, CGFloat)] = [
        ("细", 2.5),
        ("中", 4.5),
        ("粗", 8.0),
        ("特粗", 12.0)
    ]

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider().opacity(0.6)

            if viewModel.selectedTool == .title && viewModel.currentImage != nil {
                titleComposerBar
                Divider().opacity(0.5)
            }

            if let err = viewModel.errorMessage {
                errorBanner(err)
            }

            HStack(spacing: 0) {
                canvasWorkspace
                if viewModel.history.count > 1 {
                    Divider().opacity(0.5)
                    historyRail
                }
            }

            Divider().opacity(0.6)
            bottomExportBar
        }
    }

    // MARK: - Top Action & Annotation Toolbar

    private var topToolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    viewModel.startRegionCapture()
                } label: {
                    Label("局部截图", systemImage: "crop")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("框选屏幕局部区域截图（\(viewModel.settings.currentRegionCaptureHotkey.label)）")

                Button {
                    viewModel.startFullscreenCapture()
                } label: {
                    Label("全屏截图", systemImage: "macwindow")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("截取当前屏幕全屏（\(viewModel.settings.currentFullCaptureHotkey.label)）")

                Button {
                    viewModel.pasteFromClipboard()
                } label: {
                    Label("粘贴图片", systemImage: "doc.on.clipboard")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("v", modifiers: .command)
                .help("导入剪贴板中的图片进行标注、加水印或压缩转换 (⌘V)")

                Button {
                    viewModel.openImageFromDisk()
                } label: {
                    Label("打开", systemImage: "folder")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                if let status = viewModel.statusMessage {
                    Text(status)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                        .transition(.opacity)
                }

                // Undo / Redo / Clear
                HStack(spacing: 4) {
                    Button {
                        viewModel.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!viewModel.canUndo)
                    .keyboardShortcut("z", modifiers: .command)
                    .help("撤销标注 (⌘Z)")

                    Button {
                        viewModel.redo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!viewModel.canRedo)
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .help("重做标注 (⇧⌘Z)")

                    Button {
                        viewModel.clearAnnotations()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.annotations.isEmpty)
                    .help("清空全部标注")
                }
            }

            // Second row: Drawing tools + colors + stroke width + watermark
            if viewModel.currentImage != nil {
                HStack(spacing: 8) {
                    // Tool buttons
                    HStack(spacing: 3) {
                        ForEach(AnnotationTool.allCases) { tool in
                            Button {
                                viewModel.selectedTool = tool
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: tool.symbolName)
                                        .font(.system(size: 11.5))
                                    Text(tool.label)
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    viewModel.selectedTool == tool
                                        ? Color.accentColor.opacity(0.22)
                                        : Color.primary.opacity(0.05)
                                )
                                .foregroundStyle(viewModel.selectedTool == tool ? Color.accentColor : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().frame(height: 18)

                    // Color swatches
                    HStack(spacing: 5) {
                        ForEach(RGBA.palette, id: \.self) { swatch in
                            Button {
                                viewModel.selectedColor = swatch
                                customColor = swatch.swiftUIColor
                            } label: {
                                Circle()
                                    .fill(swatch.swiftUIColor)
                                    .frame(width: 16, height: 16)
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                viewModel.selectedColor == swatch
                                                    ? Color.accentColor
                                                    : Color.primary.opacity(0.25),
                                                lineWidth: viewModel.selectedColor == swatch ? 2.2 : 0.8
                                            )
                                            .padding(viewModel.selectedColor == swatch ? -2 : 0)
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        ColorPicker("", selection: $customColor, supportsOpacity: false)
                            .labelsHidden()
                            .frame(width: 22, height: 22)
                            .onChange(of: customColor) { _, newColor in
                                viewModel.selectedColor = RGBA.from(nsColor: NSColor(newColor))
                            }
                            .help("自定义画笔颜色")
                    }

                    Divider().frame(height: 18)

                    // Stroke width
                    Menu {
                        ForEach(strokeWidths, id: \.1) { item in
                            Button {
                                viewModel.lineWidth = item.1
                            } label: {
                                HStack {
                                    Text("\(item.0) (\(Int(item.1))px)")
                                    if abs(viewModel.lineWidth - item.1) < 0.2 {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(viewModel.selectedColor.swiftUIColor)
                                .frame(width: min(12, max(5, viewModel.lineWidth)), height: min(12, max(5, viewModel.lineWidth)))
                            Text("线宽")
                                .font(.system(size: 11.5))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Spacer()

                    // Watermark toggle & popover
                    Button {
                        showWatermarkPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "drop.halffull")
                                .font(.system(size: 11.5))
                            Text(viewModel.watermark.enabled ? "水印: 开" : "水印")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            viewModel.watermark.enabled
                                ? Color.accentColor.opacity(0.22)
                                : Color.primary.opacity(0.06)
                        )
                        .foregroundStyle(viewModel.watermark.enabled ? Color.accentColor : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showWatermarkPopover, arrowEdge: .bottom) {
                        watermarkPopoverView
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Title / Text Composer Bar

    private var titleComposerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "textformat")
                .foregroundStyle(Color.accentColor)

            TextField("输入标题或标注文字（输入后可点击下方按钮置顶，或直接点击截图任意位置放置）", text: $viewModel.pendingText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .onSubmit {
                    viewModel.addQuickBannerTitle(atTop: true)
                }

            Toggle("横幅标题", isOn: $viewModel.textIsBannerTitle)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Toggle("底衬", isOn: $viewModel.textHasBackground)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Stepper("字号 \(Int(viewModel.textFontSize))", value: $viewModel.textFontSize, in: 14...64, step: 4)
                .font(.system(size: 11.5))
                .fixedSize()

            Button("顶部加标题") {
                viewModel.addQuickBannerTitle(atTop: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(viewModel.pendingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button("底部加标题") {
                viewModel.addQuickBannerTitle(atTop: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.pendingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.06))
    }

    // MARK: - Watermark Popover

    private var watermarkPopoverView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("启用图片水印", isOn: $viewModel.watermark.enabled)
                .font(.system(size: 13, weight: .semibold))

            TextField("水印文字（如品牌名 / 日期 / 内部资料）", text: $viewModel.watermark.text)
                .textFieldStyle(.roundedBorder)

            Picker("水印排布", selection: $viewModel.watermark.layout) {
                ForEach(WatermarkLayout.allCases) { layout in
                    Text(layout.displayName).tag(layout)
                }
            }
            .pickerStyle(.segmented)

            HStack {
                Text("透明度 \(Int(viewModel.watermark.opacity * 100))%")
                    .font(.system(size: 12))
                    .frame(width: 82, alignment: .leading)
                Slider(value: $viewModel.watermark.opacity, in: 0.1...0.95)
            }

            HStack {
                Text("字号 \(Int(viewModel.watermark.fontSize))")
                    .font(.system(size: 12))
                    .frame(width: 82, alignment: .leading)
                Slider(value: $viewModel.watermark.fontSize, in: 14...54, step: 2)
            }

            HStack(spacing: 8) {
                Text("颜色")
                    .font(.system(size: 12))
                ForEach([RGBA.white, RGBA.black, RGBA.red, RGBA.blue, RGBA.yellow], id: \.self) { c in
                    Button {
                        viewModel.watermark.color = c
                    } label: {
                        Circle()
                            .fill(c.swiftUIColor)
                            .frame(width: 18, height: 18)
                            .overlay(
                                Circle()
                                    .stroke(viewModel.watermark.color == c ? Color.accentColor : Color.gray.opacity(0.4), lineWidth: viewModel.watermark.color == c ? 2.2 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .lineLimit(2)
            Spacer()
            if message.contains("屏幕录制") {
                Button("打开屏幕录制设置") {
                    ScreenCaptureService.openScreenRecordingSettings()
                }
                .controlSize(.small)
            }
            Button {
                viewModel.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.12))
    }

    // MARK: - Main Interactive Annotation Canvas

    private var canvasWorkspace: some View {
        GeometryReader { geo in
            ZStack {
                Color.primary.opacity(0.03)

                if let cgImage = viewModel.currentImage {
                    let displaySize = fitSize(
                        imageWidth: CGFloat(cgImage.width),
                        imageHeight: CGFloat(cgImage.height),
                        in: CGSize(width: max(80, geo.size.width - 28), height: max(80, geo.size.height - 24))
                    )

                    ZStack {
                        Image(decorative: cgImage, scale: 1.0)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: displaySize.width, height: displaySize.height)

                        // Vector annotations + live drag preview + watermark preview
                        Canvas { ctx, size in
                            let strokeScale = max(0.65, min(size.width, size.height) / 650.0)

                            for item in viewModel.annotations {
                                drawCanvasAnnotation(item, in: &ctx, size: size, strokeScale: strokeScale)
                            }

                            if let draft = currentDraftAnnotation() {
                                drawCanvasAnnotation(draft, in: &ctx, size: size, strokeScale: strokeScale)
                            }

                            if viewModel.watermark.enabled {
                                drawCanvasWatermark(viewModel.watermark, in: &ctx, size: size, strokeScale: strokeScale)
                            }
                        }
                        .frame(width: displaySize.width, height: displaySize.height)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let p = clampNormalized(point: value.location, in: displaySize)
                                    if viewModel.selectedTool == .title {
                                        return
                                    }
                                    if activeDragStart == nil {
                                        activeDragStart = p
                                        if viewModel.selectedTool == .brush {
                                            activeBrushPoints = [p]
                                        }
                                    }
                                    activeDragCurrent = p
                                    if viewModel.selectedTool == .brush {
                                        if let last = activeBrushPoints.last {
                                            let dist = hypot(p.x - last.x, p.y - last.y)
                                            if dist > 0.0025 {
                                                activeBrushPoints.append(p)
                                            }
                                        } else {
                                            activeBrushPoints.append(p)
                                        }
                                    }
                                }
                                .onEnded { value in
                                    let p = clampNormalized(point: value.location, in: displaySize)
                                    if viewModel.selectedTool == .title {
                                        viewModel.placeTextAnnotation(at: p)
                                    } else if let draft = currentDraftAnnotation() {
                                        viewModel.addAnnotation(draft)
                                    }
                                    activeDragStart = nil
                                    activeDragCurrent = nil
                                    activeBrushPoints = []
                                }
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.primary.opacity(0.16), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                } else {
                    emptyCaptureState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyCaptureState: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Color.accentColor)
                Text("截图与图像标注工作室")
                    .font(.system(size: 17, weight: .semibold))
                Text("截完默认自动复制到剪贴板，支持画笔、画圈、打标题、水印与 WebP / JPG / PNG 压缩导出")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                quickActionCard(
                    title: "局部区域截图",
                    subtitle: viewModel.settings.currentRegionCaptureHotkey.label,
                    icon: "crop",
                    accent: .blue
                ) {
                    viewModel.startRegionCapture()
                }

                quickActionCard(
                    title: "全屏截图",
                    subtitle: viewModel.settings.currentFullCaptureHotkey.label,
                    icon: "macwindow",
                    accent: .purple
                ) {
                    viewModel.startFullscreenCapture()
                }

                quickActionCard(
                    title: "粘贴剪贴板图片",
                    subtitle: "⌘ + V 导入编辑",
                    icon: "doc.on.clipboard",
                    accent: .green
                ) {
                    viewModel.pasteFromClipboard()
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("默认保存目录：\(viewModel.settings.captureSaveDirectory)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Button("更改…") {
                    viewModel.chooseDefaultSaveDirectory()
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
            }
        }
        .padding(24)
    }

    private func quickActionCard(
        title: String,
        subtitle: String,
        icon: String,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .background(accent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 175, height: 126)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - History Rail

    private var historyRail: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                Text("最近截图")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 2)

                ForEach(viewModel.history) { item in
                    Button {
                        viewModel.selectHistoryItem(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(decorative: item.baseImage, scale: 1.0)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 110, height: 68)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                            Text("\(item.pixelWidth)×\(item.pixelHeight)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(5)
                        .background(
                            viewModel.selectedHistoryID == item.id
                                ? Color.accentColor.opacity(0.16)
                                : Color.primary.opacity(0.03)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(
                                    viewModel.selectedHistoryID == item.id ? Color.accentColor : Color.clear,
                                    lineWidth: 1.5
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .frame(width: 134)
    }

    // MARK: - Bottom Export, Format & Compression Dock

    private var bottomExportBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                // Format Picker (PNG / JPG / WebP / HEIC)
                HStack(spacing: 5) {
                    Text("格式")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $viewModel.exportFormat) {
                        ForEach(ImageExportFormat.allCases) { fmt in
                            Text(fmt.displayName).tag(fmt)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 204)
                }

                // Original vs Compressed
                Picker("", selection: $viewModel.compressionMode) {
                    ForEach(ImageCompressionMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 108)

                if viewModel.compressionMode == .compressed {
                    if viewModel.exportFormat.supportsLossyQuality {
                        HStack(spacing: 4) {
                            Text("画质 \(Int(viewModel.compressionQuality * 100))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 60, alignment: .leading)
                            Slider(value: $viewModel.compressionQuality, in: 0.25...0.95, step: 0.05)
                                .frame(width: 78)
                        }
                    }

                    Menu {
                        Button("100% 尺寸") { viewModel.compressionScale = 1.0 }
                        Button("75% 尺寸") { viewModel.compressionScale = 0.75 }
                        Button("50% 尺寸") { viewModel.compressionScale = 0.50 }
                    } label: {
                        Text("\(Int(viewModel.compressionScale * 100))%")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Spacer()

                // Live Size Comparison
                if let img = viewModel.currentImage {
                    sizeComparisonBadge(img: img)
                }
            }

            HStack(spacing: 8) {
                Button {
                    viewModel.chooseDefaultSaveDirectory()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                        Text("保存位置：\(abbreviateHome(viewModel.settings.captureSaveDirectory))")
                            .font(.system(size: 11))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("点击更改默认截图保存目录")

                if viewModel.lastSavedURL != nil {
                    Button("Finder 中查看") {
                        viewModel.revealLastSavedInFinder()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }

                Spacer()

                Button {
                    viewModel.copyRenderedToClipboard()
                } label: {
                    Label("复制到剪贴板", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.currentImage == nil)
                .keyboardShortcut("c", modifiers: .command)

                Button {
                    viewModel.saveAs()
                } label: {
                    Label("另存为…", systemImage: "square.and.arrow.down.on.square")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.currentImage == nil)
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Button {
                    viewModel.saveToDefaultFolder()
                } label: {
                    Label("保存 (\(viewModel.exportFormat.displayName))", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(viewModel.currentImage == nil)
                .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private func sizeComparisonBadge(img: CGImage) -> some View {
        HStack(spacing: 6) {
            let outW = Int(round(CGFloat(img.width) * viewModel.currentExportOptions.effectiveScale))
            let outH = Int(round(CGFloat(img.height) * viewModel.currentExportOptions.effectiveScale))
            Text("\(outW)×\(outH)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            if viewModel.isEstimatingSize {
                ProgressView()
                    .controlSize(.mini)
            } else if let outBytes = viewModel.outputByteEstimate {
                if let origBytes = viewModel.originalByteEstimate, origBytes > 0, outBytes < origBytes {
                    let savedPct = Int(round((1.0 - Double(outBytes) / Double(origBytes)) * 100))
                    Text("\(ImageExportService.formatByteCount(outBytes)) (-\(savedPct)%)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.green)
                } else {
                    Text(ImageExportService.formatByteCount(outBytes))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Canvas Geometry & Drawing Helpers

    private func fitSize(imageWidth: CGFloat, imageHeight: CGFloat, in container: CGSize) -> CGSize {
        guard imageWidth > 0, imageHeight > 0 else { return .zero }
        let scale = min(container.width / imageWidth, container.height / imageHeight, 1.0)
        return CGSize(width: max(1, imageWidth * scale), height: max(1, imageHeight * scale))
    }

    private func clampNormalized(point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: max(0, min(1, point.x / max(1, size.width))),
            y: max(0, min(1, point.y / max(1, size.height)))
        )
    }

    private func currentDraftAnnotation() -> AnnotationItem? {
        guard let start = activeDragStart, let current = activeDragCurrent else { return nil }
        switch viewModel.selectedTool {
        case .brush:
            guard activeBrushPoints.count >= 2 else { return nil }
            return .brush(id: UUID(), points: activeBrushPoints, color: viewModel.selectedColor, lineWidth: viewModel.lineWidth)
        case .circle:
            return .circle(id: UUID(), start: start, end: current, color: viewModel.selectedColor, lineWidth: viewModel.lineWidth)
        case .rectangle:
            return .rectangle(id: UUID(), start: start, end: current, color: viewModel.selectedColor, lineWidth: viewModel.lineWidth)
        case .arrow:
            return .arrow(id: UUID(), start: start, end: current, color: viewModel.selectedColor, lineWidth: viewModel.lineWidth)
        case .mosaic:
            return .mosaic(id: UUID(), start: start, end: current, blockSize: 14)
        case .title:
            return nil
        }
    }

    private func drawCanvasAnnotation(
        _ item: AnnotationItem,
        in ctx: inout GraphicsContext,
        size: CGSize,
        strokeScale: CGFloat
    ) {
        func pt(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * size.width, y: p.y * size.height)
        }
        func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
            let p1 = pt(a), p2 = pt(b)
            return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
        }

        switch item {
        case .mosaic(_, let start, let end, _):
            let r = rect(start, end)
            guard r.width >= 2, r.height >= 2 else { return }
            // Checkerboard preview for mosaic block (exact CoreImage pixelation runs on export)
            let cell = max(6, 10 * strokeScale)
            ctx.drawLayer { layer in
                layer.clip(to: Path(r))
                var y = r.minY
                var row = 0
                while y < r.maxY {
                    var x = r.minX
                    var col = 0
                    while x < r.maxX {
                        let tone = ((row + col) % 2 == 0) ? 0.35 : 0.65
                        layer.fill(
                            Path(CGRect(x: x, y: y, width: cell, height: cell)),
                            with: .color(Color(white: tone, opacity: 0.78))
                        )
                        x += cell
                        col += 1
                    }
                    y += cell
                    row += 1
                }
            }

        case .brush(_, let points, let color, let lineWidth):
            guard points.count >= 2 else { return }
            var path = Path()
            path.move(to: pt(points[0]))
            for i in 1..<points.count {
                let prev = pt(points[i - 1])
                let curr = pt(points[i])
                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                path.addQuadCurve(to: mid, control: prev)
            }
            if let last = points.last {
                path.addLine(to: pt(last))
            }
            ctx.stroke(
                path,
                with: .color(color.swiftUIColor),
                style: StrokeStyle(lineWidth: max(1.5, lineWidth * strokeScale), lineCap: .round, lineJoin: .round)
            )

        case .circle(_, let start, let end, let color, let lineWidth):
            let r = rect(start, end)
            guard r.width >= 2, r.height >= 2 else { return }
            ctx.stroke(
                Path(ellipseIn: r),
                with: .color(color.swiftUIColor),
                lineWidth: max(1.5, lineWidth * strokeScale)
            )

        case .rectangle(_, let start, let end, let color, let lineWidth):
            let r = rect(start, end)
            guard r.width >= 2, r.height >= 2 else { return }
            ctx.stroke(
                Path(roundedRect: r, cornerRadius: min(5, min(r.width, r.height) * 0.12)),
                with: .color(color.swiftUIColor),
                lineWidth: max(1.5, lineWidth * strokeScale)
            )

        case .arrow(_, let start, let end, let color, let lineWidth):
            let p1 = pt(start)
            let p2 = pt(end)
            let dx = p2.x - p1.x
            let dy = p2.y - p1.y
            let length = hypot(dx, dy)
            guard length >= 4 else { return }

            let lw = max(1.8, lineWidth * strokeScale)
            let headLen = min(length * 0.45, max(14 * strokeScale, lw * 4.0))
            let headHalfW = headLen * 0.52
            let angle = atan2(dy, dx)
            let shaftEnd = CGPoint(
                x: p2.x - cos(angle) * (headLen * 0.72),
                y: p2.y - sin(angle) * (headLen * 0.72)
            )

            var shaft = Path()
            shaft.move(to: p1)
            shaft.addLine(to: shaftEnd)
            ctx.stroke(shaft, with: .color(color.swiftUIColor), style: StrokeStyle(lineWidth: lw, lineCap: .round))

            var head = Path()
            head.move(to: p2)
            head.addLine(to: CGPoint(
                x: p2.x - headLen * cos(angle) + headHalfW * sin(angle),
                y: p2.y - headLen * sin(angle) - headHalfW * cos(angle)
            ))
            head.addLine(to: CGPoint(
                x: p2.x - headLen * cos(angle) - headHalfW * sin(angle),
                y: p2.y - headLen * sin(angle) + headHalfW * cos(angle)
            ))
            head.closeSubpath()
            ctx.fill(head, with: .color(color.swiftUIColor))

        case .text(_, let origin, let text, let color, let fontSize, let isBannerTitle, let hasBackground):
            let scaledFont = max(11, fontSize * strokeScale)
            let resolved = ctx.resolve(
                Text(text)
                    .font(.system(size: scaledFont, weight: isBannerTitle ? .bold : .semibold))
                    .foregroundColor(color.swiftUIColor)
            )
            let textSize = resolved.measure(in: CGSize(width: size.width * 0.85, height: size.height * 0.4))
            let padX = isBannerTitle ? scaledFont * 0.75 : scaledFont * 0.4
            let padY = isBannerTitle ? scaledFont * 0.35 : scaledFont * 0.22
            let boxW = isBannerTitle ? max(textSize.width + padX * 2, size.width * 0.42) : (textSize.width + padX * 2)
            let boxH = textSize.height + padY * 2

            let center = pt(origin)
            let boxX = isBannerTitle
                ? (size.width - boxW) * 0.5
                : max(6, min(size.width - boxW - 6, center.x))
            let boxY = max(6, min(size.height - boxH - 6, center.y - boxH * 0.5))
            let boxRect = CGRect(x: boxX, y: boxY, width: boxW, height: boxH)

            if hasBackground {
                let isDarkText = (color.r * 0.299 + color.g * 0.587 + color.b * 0.114) < 0.45
                let bg = isDarkText ? Color.white.opacity(0.88) : Color.black.opacity(0.76)
                ctx.fill(Path(roundedRect: boxRect, cornerRadius: 8), with: .color(bg))
            }
            ctx.draw(resolved, at: CGPoint(x: boxRect.midX, y: boxRect.midY), anchor: .center)
        }
    }

    private func drawCanvasWatermark(
        _ wm: WatermarkConfig,
        in ctx: inout GraphicsContext,
        size: CGSize,
        strokeScale: CGFloat
    ) {
        let trimmed = wm.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let scaledFont = max(11, wm.fontSize * strokeScale)
        let resolved = ctx.resolve(
            Text(trimmed)
                .font(.system(size: scaledFont, weight: .semibold))
                .foregroundColor(wm.color.swiftUIColor.opacity(wm.opacity))
        )
        let sz = resolved.measure(in: size)
        let margin = max(12, scaledFont * 0.8)

        switch wm.layout {
        case .bottomRight:
            ctx.draw(resolved, at: CGPoint(x: size.width - margin, y: size.height - margin), anchor: .bottomTrailing)
        case .bottomLeft:
            ctx.draw(resolved, at: CGPoint(x: margin, y: size.height - margin), anchor: .bottomLeading)
        case .topRight:
            ctx.draw(resolved, at: CGPoint(x: size.width - margin, y: margin), anchor: .topTrailing)
        case .center:
            ctx.draw(resolved, at: CGPoint(x: size.width * 0.5, y: size.height * 0.5), anchor: .center)
        case .tiled:
            ctx.drawLayer { layer in
                layer.translateBy(x: size.width * 0.5, y: size.height * 0.5)
                layer.rotate(by: .degrees(-24))
                let stepX = max(sz.width + scaledFont * 3.0, 140 * strokeScale)
                let stepY = max(sz.height + scaledFont * 2.8, 100 * strokeScale)
                let diag = hypot(size.width, size.height)
                var y = -diag * 0.6
                while y < diag * 0.6 {
                    var x = -diag * 0.6
                    while x < diag * 0.6 {
                        layer.draw(resolved, at: CGPoint(x: x, y: y), anchor: .center)
                        x += stepX
                    }
                    y += stepY
                }
            }
        }
    }

    private func abbreviateHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
