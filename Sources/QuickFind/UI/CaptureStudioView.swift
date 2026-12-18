import AppKit
import SwiftUI

struct CaptureStudioView: View {
    @ObservedObject var viewModel: CaptureViewModel
    @ObservedObject private var settings = AppSettings.shared

    @State private var confirmClearClipboard = false
    @State private var clipboardVersion = 0
    @State private var confirmClearHistory = false
    @State private var showWatermarkPopover: Bool = false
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
                if !viewModel.history.isEmpty {
                    Divider().opacity(0.5)
                    historyRail
                }
            }

            Divider().opacity(0.6)
            bottomExportBar
        }
        .alert("清空最近截图？", isPresented: $confirmClearHistory) {
            Button("取消", role: .cancel) {}
            Button("清空全部", role: .destructive) { viewModel.clearHistory() }
        } message: {
            Text("将移除全部截图和未保存的标注。已保存的图片文件不受影响。")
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

                Menu {
                    Button("延时 3 秒 · 局部定格截图（可截下拉菜单）") {
                        viewModel.startRegionCapture(delaySeconds: 3)
                    }
                    Button("延时 3 秒 · 全屏截图（可截下拉菜单）") {
                        viewModel.startFullscreenCapture(delaySeconds: 3)
                    }
                } label: {
                    Label("延时3秒", systemImage: "timer")
                        .font(.system(size: 12))
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
                .help("3 秒倒计时后定格屏幕，适合截取展开的下拉菜单或悬停气泡")

                Toggle("截图隐藏自身", isOn: $settings.captureHideMainWindow)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .help("关闭时（默认）可直接对 QuickFind 自身窗口截图；开启时截图前自动退到后台")

                Button {
                    viewModel.pasteFromClipboard()
                } label: {
                    Label("粘贴", systemImage: "doc.on.clipboard")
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
                    .accessibilityLabel("清空全部标注")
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

                    // Color swatches (with clean spacing so ColorPicker never overlaps the last dot)
                    HStack(spacing: 6) {
                        ForEach(RGBA.palette, id: \.self) { swatch in
                            Button {
                                viewModel.selectedColor = swatch
                                customColor = swatch.swiftUIColor
                            } label: {
                                Circle()
                                    .fill(swatch.swiftUIColor)
                                    .frame(width: 15, height: 15)
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                viewModel.selectedColor == swatch
                                                    ? Color.accentColor
                                                    : Color.primary.opacity(0.28),
                                                lineWidth: viewModel.selectedColor == swatch ? 2.2 : 0.8
                                            )
                                            .padding(viewModel.selectedColor == swatch ? -2 : 0)
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        ColorPicker("", selection: $customColor, supportsOpacity: false)
                            .labelsHidden()
                            .frame(width: 30, height: 22)
                            .padding(.leading, 4)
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

                    AnnotationCanvasView(
                        baseImage: cgImage,
                        annotations: viewModel.annotations,
                        watermark: viewModel.watermark,
                        selectedTool: viewModel.selectedTool,
                        selectedColor: viewModel.selectedColor,
                        lineWidth: viewModel.lineWidth,
                        onCommitAnnotation: { item in
                            viewModel.addAnnotation(item)
                        },
                        onPlaceText: { pt in
                            viewModel.placeTextAnnotation(at: pt)
                        }
                    )
                    .frame(width: displaySize.width, height: displaySize.height)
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
                    .overlay(alignment: .topTrailing) {
                        Button {
                            viewModel.removeHistoryItem(id: item.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.65))
                                .font(.system(size: 15))
                                .padding(7)
                        }
                        .buttonStyle(.plain)
                        .help("从最近截图移除")
                        .accessibilityLabel("移除此截图")
                    }
                }
            }
            .padding(8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                Divider()
                Button("清空最近截图") { confirmClearHistory = true }
                    .controlSize(.small)
                    .padding(.bottom, 8)
            }
            .background(.regularMaterial)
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
                    clipboardVersion = NSPasteboard.general.changeCount
                    confirmClearClipboard = true
                } label: {
                    exportActionLabel("清空剪贴板", icon: "clipboard")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("清空系统剪贴板，不影响最近截图")
                .alert("清空系统剪贴板？", isPresented: $confirmClearClipboard) {
                    Button("取消", role: .cancel) {}
                    Button("清空剪贴板", role: .destructive) {
                        viewModel.clearClipboard(ifUnchanged: clipboardVersion)
                    }
                } message: {
                    Text("将清除当前复制的内容，包括其他应用复制的文字或图片。最近截图和已保存的文件不受影响。")
                }

                Button {
                    viewModel.copyRenderedToClipboard()
                } label: {
                    exportActionLabel("复制到剪贴板", icon: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.currentImage == nil)
                .keyboardShortcut("c", modifiers: .command)

                Button {
                    viewModel.saveAs()
                } label: {
                    exportActionLabel("另存为…", icon: "square.and.arrow.down.on.square")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.currentImage == nil)
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Button {
                    viewModel.saveToDefaultFolder()
                } label: {
                    exportActionLabel("保存 (\(viewModel.exportFormat.displayName))", icon: "square.and.arrow.down")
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

    private func exportActionLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .frame(width: 14, height: 16)
            Text(title).lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium))
        .frame(width: 98, height: 18)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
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

    private func abbreviateHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
