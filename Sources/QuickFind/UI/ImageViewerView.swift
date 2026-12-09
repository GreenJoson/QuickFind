import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ImageViewerView: View {
    @ObservedObject var viewModel: ImageViewerViewModel

    @State private var showColorPanel: Bool = false
    @State private var showExportPanel: Bool = false
    @State private var showBackgroundPopover: Bool = false
    @State private var showAssociationSheet: Bool = false
    @State private var showRenameSheet: Bool = false
    @State private var renameDraftText: String = ""
    @State private var showBatchSheet: Bool = false
    @State private var batchInitialTab: BatchToolboxTab = .rename
    @State private var singleCustomPercentText: String = "50"
    @State private var singleCustomWidthText: String = ""
    @State private var singleCustomHeightText: String = ""
    @State private var isSyncingSingleDims: Bool = false
    @State private var showFilmstrip: Bool = true
    @State private var customBgColor: Color = .black
    @State private var isDropTargeted: Bool = false

    private let bgPresets: [(String, String)] = [
        ("纯黑", "#000000"),
        ("深灰", "#1C1C1E"),
        ("中灰", "#3A3A3C"),
        ("浅灰", "#D1D1D6"),
        ("纯白", "#FFFFFF")
    ]

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider().opacity(0.6)

            if viewModel.isCropMode {
                cropActionBar
                Divider().opacity(0.5)
            }

            if let err = viewModel.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.system(size: 12))
                        .lineLimit(2)
                    Spacer()
                    Button { viewModel.errorMessage = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.14))
            }

            HStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        viewerCanvasArea
                        if showFilmstrip && viewModel.imageURLs.count > 1 {
                            Divider().opacity(0.5)
                            thumbnailFilmstrip
                        }
                    }

                    if viewModel.isThumbnailGalleryExpanded && viewModel.imageURLs.count > 1 {
                        ImageThumbnailGalleryView(
                            viewModel: viewModel,
                            onSelectAndCollapse: { idx in
                                viewModel.selectIndex(idx)
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    viewModel.isThumbnailGalleryExpanded = false
                                }
                            },
                            onCollapse: {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    viewModel.isThumbnailGalleryExpanded = false
                                }
                            }
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .zIndex(20)
                    }
                }
                .clipped()

                if showColorPanel && viewModel.rawImage != nil {
                    Divider().opacity(0.6)
                    colorGradingDrawer
                } else if showExportPanel && viewModel.rawImage != nil {
                    Divider().opacity(0.6)
                    resizeCompressDrawer
                }
            }

            Divider().opacity(0.6)
            bottomStatusBar
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let first = providers.first else { return false }
            _ = first.loadObject(ofClass: URL.self) { url, _ in
                guard let url = url else { return }
                Task { @MainActor in
                    viewModel.openURL(url)
                }
            }
            return true
        }
        .sheet(isPresented: $showAssociationSheet) {
            formatAssociationSheet
        }
        .sheet(isPresented: $showRenameSheet) {
            renameImageSheet
        }
        .sheet(isPresented: $showBatchSheet) {
            BatchImageSheetView(
                initialURLs: viewModel.imageURLs,
                initialTab: batchInitialTab,
                onRenameCompleted: { pairs in
                    viewModel.applyBatchRenameResults(pairs)
                },
                onBatchOverwriteCompleted: {
                    viewModel.reloadCurrentFolderAfterBatchOverwrite()
                },
                onDismiss: {
                    showBatchSheet = false
                }
            )
        }
        .onAppear {
            customBgColor = Color(nsColor: viewModel.backgroundNSColor)
            viewModel.isExportPanelOpen = showExportPanel
        }
        .onChange(of: showExportPanel) { _, isOpen in
            viewModel.isExportPanelOpen = isOpen
        }
    }

    // MARK: - Top Toolbar

    private var topToolbar: some View {
        HStack(spacing: 7) {
            Button {
                viewModel.openFilePanel()
            } label: {
                Label("打开图片", systemImage: "folder.badge.plus")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            // Prev / Counter / Next / Slideshow
            HStack(spacing: 3) {
                Button {
                    viewModel.showPrevious()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.imageURLs.count <= 1)
                .help("上一张（← 或鼠标上滚）")

                Text(viewModel.counterText)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 50)

                Button {
                    viewModel.showNext()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.imageURLs.count <= 1)
                .help("下一张（→ 或鼠标下滚）")

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        viewModel.toggleThumbnailGalleryExpanded()
                    }
                } label: {
                    Image(systemName: viewModel.isThumbnailGalleryExpanded ? "rectangle.compress.vertical" : "square.grid.2x2")
                }
                .buttonStyle(.bordered)
                .tint(viewModel.isThumbnailGalleryExpanded ? .accentColor : nil)
                .controlSize(.small)
                .disabled(viewModel.imageURLs.count <= 1)
                .help(viewModel.isThumbnailGalleryExpanded ? "收起缩略图区" : "展开全部缩略图（小/中/大网格与详细列表）")

                Menu {
                    Button(viewModel.isSlideshowPlaying ? "暂停轮播" : "开始自动轮播") {
                        viewModel.toggleSlideshow()
                    }
                    Divider()
                    Button("每 2 秒切图") { viewModel.slideshowIntervalSeconds = 2 }
                    Button("每 3 秒切图（推荐）") { viewModel.slideshowIntervalSeconds = 3 }
                    Button("每 5 秒切图") { viewModel.slideshowIntervalSeconds = 5 }
                    Button("每 10 秒切图") { viewModel.slideshowIntervalSeconds = 10 }
                } label: {
                    Label(viewModel.isSlideshowPlaying ? "轮播中" : "轮播", systemImage: viewModel.isSlideshowPlaying ? "pause.circle.fill" : "play.circle")
                        .font(.system(size: 11.5, weight: .medium))
                } primaryAction: {
                    viewModel.toggleSlideshow()
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .tint(viewModel.isSlideshowPlaying ? .orange : nil)
                .fixedSize()
                .disabled(viewModel.imageURLs.count <= 1)
                .help("点击开关轮播下一张，点右侧箭头调节速度")
            }

            Divider().frame(height: 18)

            // Rotate & Zoom controls
            HStack(spacing: 3) {
                Button { viewModel.rotateLeft() } label: { Image(systemName: "rotate.left") }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(viewModel.rawImage == nil).help("逆时针旋转 90°")

                Button { viewModel.rotateRight() } label: { Image(systemName: "rotate.right") }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(viewModel.rawImage == nil).help("顺时针旋转 90°")

                Button {
                    let base = viewModel.zoomScale <= 0.001 ? 1.0 : viewModel.zoomScale
                    viewModel.zoomScale = max(0.10, base / 1.25)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.rawImage == nil)
                .help("缩小图片 (⌘ -)")

                Button {
                    viewModel.zoomScale = (viewModel.zoomScale <= 0.001) ? 1.0 : 0
                } label: {
                    Text(viewModel.zoomScale <= 0.001 ? "适应" : "\(Int(round(viewModel.zoomScale * 100)))%")
                        .font(.system(size: 11, design: .monospaced))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.rawImage == nil)
                .help("切换 适应窗口 / 100% 原始尺寸 (⌘ 0)")

                Button {
                    let base = viewModel.zoomScale <= 0.001 ? 1.0 : viewModel.zoomScale
                    viewModel.zoomScale = min(8.0, base * 1.25)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.rawImage == nil)
                .help("放大图片 (⌘ + 或 ⌘ + 滚轮)")
            }

            Divider().frame(height: 18)

            // Creative & Export tools: Color Grading / Annotate / Capture / Compress & Convert
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showColorPanel.toggle()
                    if showColorPanel { showExportPanel = false }
                }
            } label: {
                Label("调色", systemImage: "slider.horizontal.3")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .tint(showColorPanel || !viewModel.adjustment.isIdentity ? .accentColor : nil)
            .controlSize(.small)
            .disabled(viewModel.rawImage == nil)

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showExportPanel.toggle()
                    if showExportPanel { showColorPanel = false }
                }
            } label: {
                Label("缩放/压缩/转格式", systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .tint(showExportPanel ? .accentColor : nil)
            .controlSize(.small)
            .disabled(viewModel.rawImage == nil)

            Button {
                viewModel.toggleCropMode()
            } label: {
                Label("裁剪", systemImage: "crop.rotate")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .tint(viewModel.isCropMode ? .yellow : nil)
            .controlSize(.small)
            .disabled(viewModel.rawImage == nil)
            .help("在当前图片上直接框选裁剪")

            Button {
                viewModel.sendCurrentToAnnotationStudio()
            } label: {
                Label("标注", systemImage: "pencil.tip.crop.circle")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.rawImage == nil)
            .help("带当前调色送入标注工作室进行画笔、画圈、打标题、马赛克与水印")

            Button {
                viewModel.deleteCurrentImageToTrash()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.rawImage == nil || viewModel.isCropMode || viewModel.isLoading)
            .help("将当前图片移到废纸篓 (Delete)")

            Menu {
                Button("批量重命名（变量模板）…") {
                    batchInitialTab = .rename
                    showBatchSheet = true
                }
                Button("批量改尺寸 / 智能最优算法压缩…") {
                    batchInitialTab = .resizeCompress
                    showBatchSheet = true
                }
            } label: {
                Label("批量处理", systemImage: "square.stack.3d.up")
                    .font(.system(size: 11.5, weight: .medium))
            } primaryAction: {
                batchInitialTab = .resizeCompress
                showBatchSheet = true
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize()
            .help("批量重命名、批量百分比/等比改尺寸、开源多算法智能压缩")

            Spacer(minLength: 4)

            // Custom Background Picker (default black)
            Button {
                showBackgroundPopover.toggle()
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(viewModel.useCheckerboard ? Color.gray : Color(nsColor: viewModel.backgroundNSColor))
                        .frame(width: 12, height: 12)
                        .overlay(Circle().stroke(Color.primary.opacity(0.35), lineWidth: 0.8))
                    Text("背景")
                        .font(.system(size: 11.5))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .popover(isPresented: $showBackgroundPopover, arrowEdge: .bottom) {
                backgroundPickerPopover
            }

            // Windows-style File Format Association button
            Button {
                viewModel.refreshAssociations()
                showAssociationSheet = true
            } label: {
                Label("关联格式", systemImage: "link.badge.plus")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("关联 PNG/JPG/WebP/PSD 等图片后缀，双击默认用 QuickFind 看图")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Crop Action Bar & Rename Sheet

    private var cropActionBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "crop.rotate")
                .foregroundStyle(.yellow)
            Text("裁剪模式：在图片上拖拽框选要保留的区域，按 ↵ 确认裁剪或 Esc 取消")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Button("取消 (Esc)") {
                viewModel.cancelCrop()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("确认裁剪 (↵)") {
                viewModel.commitCrop()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(viewModel.cropSelectionNormalized == nil || (viewModel.cropSelectionNormalized?.width ?? 0) < 0.01)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.yellow.opacity(0.14))
    }

    private var renameImageSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("重命名图片")
                .font(.system(size: 15, weight: .semibold))
            TextField("输入新文件名", text: $renameDraftText)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    viewModel.renameCurrentImage(to: renameDraftText)
                    showRenameSheet = false
                }
            Text("留空后缀将自动保留原文件扩展名。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { showRenameSheet = false }
                Button("确认重命名") {
                    viewModel.renameCurrentImage(to: renameDraftText)
                    showRenameSheet = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(renameDraftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 380)
    }

    private func openRenameDialog() {
        guard let url = viewModel.currentURL else {
            viewModel.showStatus("剪贴板图片请使用「另存为」保存并命名")
            return
        }
        renameDraftText = url.lastPathComponent
        showRenameSheet = true
    }

    // MARK: - Main Black/Custom Canvas Area

    private var viewerCanvasArea: some View {
        ZStack {
            if let img = viewModel.displayedImage {
                ImageViewerCanvasView(
                    image: img,
                    backgroundColor: viewModel.backgroundNSColor,
                    useCheckerboard: viewModel.useCheckerboard,
                    isCropMode: viewModel.isCropMode,
                    zoomScale: $viewModel.zoomScale,
                    cropSelectionNormalized: $viewModel.cropSelectionNormalized,
                    actions: ImageViewerContextActions(
                        hasFileOnDisk: viewModel.currentURL != nil,
                        isSlideshowPlaying: viewModel.isSlideshowPlaying,
                        canNavigate: viewModel.imageURLs.count > 1,
                        isZoomed: viewModel.zoomScale > 0.001,
                        onCopyImage: { viewModel.copyCurrentToClipboard() },
                        onPasteImage: { viewModel.pasteFromClipboard() },
                        onCopyPath: { viewModel.copyCurrentFilePath() },
                        onRename: { openRenameDialog() },
                        onToggleCrop: { viewModel.toggleCropMode() },
                        onOpenResizeCompress: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showExportPanel = true
                                showColorPanel = false
                            }
                        },
                        onQuickConvert: { fmt in viewModel.quickConvertAndExport(to: fmt) },
                        onOpenColorGrading: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showColorPanel = true
                                showExportPanel = false
                            }
                        },
                        onSendToAnnotation: { viewModel.sendCurrentToAnnotationStudio() },
                        onStartRegionCapture: { viewModel.onStartRegionCapture?() },
                        onPrevious: { viewModel.showPrevious() },
                        onNext: { viewModel.showNext() },
                        onToggleSlideshow: { viewModel.toggleSlideshow() },
                        onRotateLeft: { viewModel.rotateLeft() },
                        onRotateRight: { viewModel.rotateRight() },
                        onFlipHorizontal: { viewModel.toggleFlipHorizontal() },
                        onToggleZoomFit: {
                            viewModel.zoomScale = (viewModel.zoomScale <= 0.001) ? 1.0 : 0
                        },
                        onSaveAs: { viewModel.exportSaveAs() },
                        onRevealInFinder: { viewModel.revealCurrentInFinder() },
                        onDeleteToTrash: { viewModel.deleteCurrentImageToTrash() },
                        onOpenBatchRename: {
                            batchInitialTab = .rename
                            showBatchSheet = true
                        },
                        onOpenBatchResizeCompress: {
                            batchInitialTab = .resizeCompress
                            showBatchSheet = true
                        }
                    ),
                    onCommitCrop: { viewModel.commitCrop() },
                    onCancelCrop: { viewModel.cancelCrop() }
                )

                // Subtle floating left/right arrows for effortless mouse navigation
                if viewModel.imageURLs.count > 1 && !viewModel.isCropMode {
                    HStack {
                        Button {
                            viewModel.showPrevious()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(width: 36, height: 54)
                                .background(Color.black.opacity(0.45))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, 12)

                        Spacer()

                        Button {
                            viewModel.showNext()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(width: 36, height: 54)
                                .background(Color.black.opacity(0.45))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 12)
                    }
                }
            } else {
                emptyViewerState
            }

            if viewModel.isLoading {
                ProgressView("正在解码图片…")
                    .padding(14)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                    .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyViewerState: some View {
        ZStack {
            Color(nsColor: viewModel.backgroundNSColor)

            VStack(spacing: 18) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(.white.opacity(0.85))

                VStack(spacing: 6) {
                    Text("QuickFind 极速看图器")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("支持 PNG · JPG · WebP · PSD · HEIC · GIF · SVG · AVIF · RAW · TIFF · BMP")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                    Text("拖入任意图片或点击打开：自动索引同目录全部图片，滚轮切下一张、支持轮播/调色/标注/压缩转格式")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                }

                HStack(spacing: 12) {
                    Button {
                        viewModel.openFilePanel()
                    } label: {
                        Label("打开图片或文件夹…", systemImage: "folder.badge.plus")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        viewModel.pasteFromClipboard()
                    } label: {
                        Label("粘贴剪贴板图片 (⌘V)", systemImage: "doc.on.clipboard")
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .keyboardShortcut("v", modifiers: .command)

                    Button {
                        batchInitialTab = .resizeCompress
                        showBatchSheet = true
                    } label: {
                        Label("批量处理工具箱", systemImage: "square.stack.3d.up")
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)

                    Button {
                        viewModel.refreshAssociations()
                        showAssociationSheet = true
                    } label: {
                        Label("关联系统图片格式", systemImage: "link.badge.plus")
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
            }
            .padding(24)
        }
    }

    // MARK: - Bottom Thumbnail Filmstrip (With Pull-Up Expand Bar)

    private var thumbnailFilmstrip: some View {
        VStack(spacing: 0) {
            // Pull-up bar: click or drag upward to expand the full adaptive thumbnail grid / detailed list!
            HStack(spacing: 8) {
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        viewModel.isThumbnailGalleryExpanded = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                        Text("展开全部缩略图")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                        Text("(\(viewModel.imageURLs.count) 张 · 网格/瀑布流/列表)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("点击或向上拖动，展开整片区域浏览全部缩略图（支持小/中/大网格与详细列表）")
                Spacer()
            }
            .padding(.top, 4)
            .padding(.bottom, 2)
            .background(Color.black.opacity(0.88))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 10)
                    .onEnded { value in
                        if value.translation.height < -24 {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                viewModel.isThumbnailGalleryExpanded = true
                            }
                        }
                    }
            )

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(Array(viewModel.imageURLs.enumerated()), id: \.element) { idx, url in
                            let isSelected = (idx == viewModel.currentIndex)
                            Button {
                                viewModel.selectIndex(idx)
                            } label: {
                                Color.white.opacity(0.08)
                                    .frame(width: 62, height: 46)
                                    .overlay {
                                        AsyncThumbnailImageView(
                                            url: url,
                                            targetPixelSize: 160,
                                            pipeline: viewModel.thumbnailPipeline,
                                            contentMode: .fill,
                                            placeholderIconSize: 12,
                                            showFormatLabel: true
                                        )
                                        .frame(width: 62, height: 46)
                                    }
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.15), lineWidth: isSelected ? 2.2 : 0.8)
                                    )
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                            .help(url.lastPathComponent)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }
                .frame(height: 58)
                .background(Color.black.opacity(0.82))
                .onChange(of: viewModel.currentIndex) { _, newIdx in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - Right Inspector: Color Grading

    private var colorGradingDrawer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("简易调色与变换", systemImage: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("还原") { viewModel.resetAdjustments() }
                        .buttonStyle(.link)
                        .font(.system(size: 11.5))
                        .disabled(viewModel.adjustment.isIdentity)
                }

                adjustSlider(title: "亮度", value: $viewModel.adjustment.brightness, range: -0.45...0.45, display: String(format: "%+.0f%%", viewModel.adjustment.brightness * 100))
                adjustSlider(title: "对比度", value: $viewModel.adjustment.contrast, range: 0.5...1.8, display: String(format: "%.0f%%", viewModel.adjustment.contrast * 100))
                adjustSlider(title: "饱和度", value: $viewModel.adjustment.saturation, range: 0.0...2.0, display: String(format: "%.0f%%", viewModel.adjustment.saturation * 100))
                adjustSlider(title: "曝光", value: $viewModel.adjustment.exposure, range: -1.8...1.8, display: String(format: "%+.2f EV", viewModel.adjustment.exposure))
                adjustSlider(title: "色温", value: $viewModel.adjustment.warmth, range: -1.0...1.0, display: String(format: "%+.0f", viewModel.adjustment.warmth * 100))

                Divider()

                Text("旋转与翻转")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Button { viewModel.rotateLeft() } label: { Label("左转", systemImage: "rotate.left").font(.system(size: 11)) }
                        .buttonStyle(.bordered).controlSize(.small)
                    Button { viewModel.rotateRight() } label: { Label("右转", systemImage: "rotate.right").font(.system(size: 11)) }
                        .buttonStyle(.bordered).controlSize(.small)
                }

                HStack(spacing: 6) {
                    Button { viewModel.toggleFlipHorizontal() } label: { Label("水平翻转", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right").font(.system(size: 11)) }
                        .buttonStyle(.bordered).controlSize(.small)
                    Button { viewModel.toggleFlipVertical() } label: { Label("垂直翻转", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down").font(.system(size: 11)) }
                        .buttonStyle(.bordered).controlSize(.small)
                }

                Divider()

                VStack(spacing: 8) {
                    Button {
                        viewModel.copyCurrentToClipboard()
                    } label: {
                        Label("复制调色后图片", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        viewModel.exportSaveAs()
                    } label: {
                        Label("另存为图片…", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(14)
        }
        .frame(width: 248)
        .background(Color.primary.opacity(0.03))
    }

    private func adjustSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>, display: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12))
                Spacer()
                Text(display).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    // MARK: - Right Inspector: Resize, Compress & Format Convert

    private var resizeCompressDrawer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("缩小尺寸 · 压缩 · 转格式", systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 13, weight: .semibold))

                VStack(alignment: .leading, spacing: 6) {
                    Text("目标格式").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                    Picker("", selection: $viewModel.exportFormat) {
                        ForEach(ImageExportFormat.allCases) { fmt in
                            Text(fmt.displayName).tag(fmt)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("压缩模式").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                    Picker("", selection: $viewModel.exportCompressionMode) {
                        ForEach(ImageCompressionMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)

                    if viewModel.exportCompressionMode == .compressed && viewModel.exportFormat.supportsLossyQuality {
                        HStack {
                            Text("画质 \(Int(viewModel.exportQuality * 100))%").font(.system(size: 11.5))
                            Spacer()
                        }
                        Slider(value: $viewModel.exportQuality, in: 0.25...0.95, step: 0.05)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("改变尺寸").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                        Spacer()
                        if let dims = viewModel.effectiveExportTargetSize {
                            Text("\(dims.width)×\(dims.height)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    Picker("", selection: $viewModel.exportResizeConfig.mode) {
                        Text("原尺寸").tag(BatchResizeModeKind.keepOriginal)
                        Text("百分比").tag(BatchResizeModeKind.percentage)
                        Text("自定义").tag(BatchResizeModeKind.customPixels)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .onChange(of: viewModel.exportResizeConfig.mode) { _, newMode in
                        if newMode == .customPixels, let img = viewModel.displayedImage ?? viewModel.rawImage {
                            isSyncingSingleDims = true
                            singleCustomWidthText = "\(img.width)"
                            singleCustomHeightText = "\(img.height)"
                            viewModel.exportResizeConfig.customWidth = img.width
                            viewModel.exportResizeConfig.customHeight = img.height
                            isSyncingSingleDims = false
                        }
                    }

                    if viewModel.exportResizeConfig.mode == .percentage {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                            ForEach(BatchResizeConfig.percentagePresets, id: \.self) { pct in
                                let isSel = abs(viewModel.exportResizeConfig.percentage - pct) < 0.01
                                Button {
                                    viewModel.exportResizeConfig.percentage = pct
                                    singleCustomPercentText = "\(Int(pct))"
                                } label: {
                                    Text("\(Int(pct))%")
                                        .font(.system(size: 11, weight: isSel ? .bold : .medium, design: .monospaced))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4)
                                        .background(isSel ? Color.accentColor : Color.primary.opacity(0.07))
                                        .foregroundStyle(isSel ? .white : .primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack(spacing: 6) {
                            Text("自定义比例").font(.system(size: 11)).foregroundStyle(.secondary)
                            TextField("50", text: $singleCustomPercentText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(width: 56)
                                .onChange(of: singleCustomPercentText) { _, val in
                                    if let p = Double(val.trimmingCharacters(in: .whitespaces)), p >= 1, p <= 200 {
                                        viewModel.exportResizeConfig.percentage = p
                                    }
                                }
                            Text("%").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    } else if viewModel.exportResizeConfig.mode == .customPixels {
                        HStack(spacing: 6) {
                            Text("宽").font(.system(size: 11)).foregroundStyle(.secondary)
                            TextField("宽", text: $singleCustomWidthText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .onChange(of: singleCustomWidthText) { _, val in
                                    guard !isSyncingSingleDims else { return }
                                    viewModel.exportResizeConfig.anchorAxis = .width
                                    guard let rawW = Int(val.trimmingCharacters(in: .whitespaces)), rawW >= 1 else {
                                        viewModel.exportResizeConfig.customWidth = nil
                                        return
                                    }
                                    let clampedW = min(rawW, BatchImageEngine.maxAllowedDimensionPx)
                                    viewModel.exportResizeConfig.customWidth = clampedW
                                    if viewModel.exportResizeConfig.lockAspectRatio, let img = viewModel.displayedImage ?? viewModel.rawImage, img.width > 0 {
                                        let synced = BatchImageEngine.computeTargetSize(
                                            originalWidth: img.width,
                                            originalHeight: img.height,
                                            config: viewModel.exportResizeConfig
                                        )
                                        isSyncingSingleDims = true
                                        if clampedW != rawW { singleCustomWidthText = "\(synced.width)" }
                                        singleCustomHeightText = "\(synced.height)"
                                        viewModel.exportResizeConfig.customWidth = synced.width
                                        viewModel.exportResizeConfig.customHeight = synced.height
                                        isSyncingSingleDims = false
                                    }
                                }

                            Text("高").font(.system(size: 11)).foregroundStyle(.secondary)
                            TextField("高", text: $singleCustomHeightText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .onChange(of: singleCustomHeightText) { _, val in
                                    guard !isSyncingSingleDims else { return }
                                    viewModel.exportResizeConfig.anchorAxis = .height
                                    guard let rawH = Int(val.trimmingCharacters(in: .whitespaces)), rawH >= 1 else {
                                        viewModel.exportResizeConfig.customHeight = nil
                                        return
                                    }
                                    let clampedH = min(rawH, BatchImageEngine.maxAllowedDimensionPx)
                                    viewModel.exportResizeConfig.customHeight = clampedH
                                    if viewModel.exportResizeConfig.lockAspectRatio, let img = viewModel.displayedImage ?? viewModel.rawImage, img.height > 0 {
                                        let synced = BatchImageEngine.computeTargetSize(
                                            originalWidth: img.width,
                                            originalHeight: img.height,
                                            config: viewModel.exportResizeConfig
                                        )
                                        isSyncingSingleDims = true
                                        singleCustomWidthText = "\(synced.width)"
                                        if clampedH != rawH { singleCustomHeightText = "\(synced.height)" }
                                        viewModel.exportResizeConfig.customWidth = synced.width
                                        viewModel.exportResizeConfig.customHeight = synced.height
                                        isSyncingSingleDims = false
                                    }
                                }
                        }

                        Toggle("锁定等宽高比", isOn: $viewModel.exportResizeConfig.lockAspectRatio)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11.5))
                            .onChange(of: viewModel.exportResizeConfig.lockAspectRatio) { _, locked in
                                guard locked, let img = viewModel.displayedImage ?? viewModel.rawImage, img.width > 0, img.height > 0 else { return }
                                let synced = BatchImageEngine.computeTargetSize(
                                    originalWidth: img.width,
                                    originalHeight: img.height,
                                    config: viewModel.exportResizeConfig
                                )
                                isSyncingSingleDims = true
                                singleCustomWidthText = "\(synced.width)"
                                singleCustomHeightText = "\(synced.height)"
                                viewModel.exportResizeConfig.customWidth = synced.width
                                viewModel.exportResizeConfig.customHeight = synced.height
                                isSyncingSingleDims = false
                            }
                    }
                }

                // Live Size Comparison Card
                if let meta = viewModel.metadata {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("预计导出体积")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        if viewModel.isEstimatingExport {
                            ProgressView().controlSize(.small)
                        } else if let est = viewModel.estimatedExportBytes {
                            HStack {
                                Text("原图 \(meta.formattedSize)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10))
                                Text(ImageExportService.formatByteCount(est))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Int64(est) < meta.fileSizeBytes ? .green : .primary)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                VStack(spacing: 8) {
                    Button {
                        viewModel.exportToSameDirectory()
                    } label: {
                        Label("导出到当前目录 (\(viewModel.exportFormat.displayName))", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        viewModel.exportSaveAs()
                    } label: {
                        Label("另存为…", systemImage: "square.and.arrow.down.on.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        viewModel.copyCurrentToClipboard()
                    } label: {
                        Label("复制到剪贴板", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(14)
        }
        .frame(width: 256)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: - Background Color Popover

    private var backgroundPickerPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自定义看图背景颜色（默认纯黑）")
                .font(.system(size: 12.5, weight: .semibold))

            HStack(spacing: 8) {
                ForEach(bgPresets, id: \.1) { name, hex in
                    Button {
                        viewModel.useCheckerboard = false
                        viewModel.backgroundHex = hex
                        customBgColor = Color(nsColor: ImageViewerService.nsColor(fromHex: hex))
                    } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(nsColor: ImageViewerService.nsColor(fromHex: hex)))
                                .frame(width: 34, height: 26)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(
                                            (!viewModel.useCheckerboard && viewModel.backgroundHex.uppercased() == hex)
                                                ? Color.accentColor
                                                : Color.gray.opacity(0.45),
                                            lineWidth: (!viewModel.useCheckerboard && viewModel.backgroundHex.uppercased() == hex) ? 2.2 : 1
                                        )
                                )
                            Text(name).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Toggle("透明棋盘格背景（查看 PNG / PSD 透明通道）", isOn: $viewModel.useCheckerboard)
                .font(.system(size: 12))

            HStack {
                Text("自定义颜色")
                    .font(.system(size: 12))
                Spacer()
                ColorPicker("", selection: $customBgColor, supportsOpacity: false)
                    .labelsHidden()
                    .onChange(of: customBgColor) { _, newColor in
                        viewModel.useCheckerboard = false
                        viewModel.backgroundHex = ImageViewerService.hexString(from: NSColor(newColor))
                    }
            }
        }
        .padding(14)
        .frame(width: 290)
    }

    // MARK: - Windows-Style File Format Association Sheet

    private var formatAssociationSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("关联系统图片格式（设为默认看图软件）")
                        .font(.system(size: 16, weight: .semibold))
                    Text("勾选需要关联的图片后缀后点击应用，以后在访达中双击对应图片或 PSD 文件将默认使用 QuickFind 看图器打开。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { showAssociationSheet = false }
            }

            HStack(spacing: 8) {
                Button("全选常用图片") {
                    viewModel.selectCommonAssociationFormats(includePSD: false)
                }
                .controlSize(.small)

                Button("全选（含 PSD）") {
                    viewModel.selectedAssociationFormats = Set(AssociableImageFormat.allCases)
                }
                .controlSize(.small)

                Button("清空勾选") {
                    viewModel.selectedAssociationFormats.removeAll()
                }
                .controlSize(.small)

                Spacer()

                Button("恢复 macOS 预览默认") {
                    viewModel.restoreSystemPreviewAssociations()
                }
                .controlSize(.small)
                .disabled(viewModel.isUpdatingAssociations)
            }

            List {
                ForEach(viewModel.associationStatuses) { item in
                    HStack {
                        Toggle(isOn: Binding(
                            get: { viewModel.selectedAssociationFormats.contains(item.format) },
                            set: { checked in
                                if checked {
                                    viewModel.selectedAssociationFormats.insert(item.format)
                                } else {
                                    viewModel.selectedAssociationFormats.remove(item.format)
                                }
                            }
                        )) {
                            Text(item.format.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .toggleStyle(.checkbox)

                        Spacer()

                        Text(item.isQuickFindDefault ? "当前默认：QuickFind ✓" : "当前默认：\(item.currentAppName)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(item.isQuickFindDefault ? .green : .secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.bordered)
            .frame(height: 290)

            HStack {
                if let msg = viewModel.statusMessage {
                    Text(msg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text("提示：需从 /Applications/QuickFind.app 运行以写入系统默认关联。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    viewModel.applySelectedAssociations()
                } label: {
                    Text(viewModel.isUpdatingAssociations ? "正在关联…" : "应用勾选的格式关联")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isUpdatingAssociations || viewModel.selectedAssociationFormats.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 560, height: 470)
    }

    // MARK: - Bottom Status Bar

    private var bottomStatusBar: some View {
        HStack(spacing: 10) {
            if let meta = viewModel.metadata {
                Text(meta.formatLabel)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.18))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(meta.url.lastPathComponent)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text("\(meta.width) × \(meta.height)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)

                Text(meta.formattedSize)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)

                Button("Finder") {
                    viewModel.revealCurrentInFinder()
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            } else {
                Text("滚轮切图 · ⌘C 复制 · ⌘V 粘贴 · Delete 删除 · 右键更多功能")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let status = viewModel.statusMessage {
                Text(status)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }

            if viewModel.imageURLs.count > 1 {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        showFilmstrip.toggle()
                    }
                } label: {
                    Image(systemName: showFilmstrip ? "rectangle.bottomthird.inset.filled" : "rectangle")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(showFilmstrip ? "隐藏底部缩略图条" : "显示底部缩略图条")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
