import AppKit
import SwiftUI

/// Zero-churn per-cell asynchronous thumbnail view backed by `ImageThumbnailPipeline` (used by bottom filmstrip).
struct AsyncThumbnailImageView: View {
    let url: URL
    let targetPixelSize: Int
    let pipeline: ImageThumbnailPipeline
    let contentMode: ContentMode
    let placeholderIconSize: CGFloat
    let showFormatLabel: Bool

    @State private var image: CGImage?

    init(
        url: URL,
        targetPixelSize: Int,
        pipeline: ImageThumbnailPipeline = .shared,
        contentMode: ContentMode = .fill,
        placeholderIconSize: CGFloat = 18,
        showFormatLabel: Bool = true
    ) {
        self.url = url
        self.targetPixelSize = targetPixelSize
        self.pipeline = pipeline
        self.contentMode = contentMode
        self.placeholderIconSize = placeholderIconSize
        self.showFormatLabel = showFormatLabel
        _image = State(initialValue: pipeline.cachedThumbnail(forPath: url.path))
    }

    var body: some View {
        let currentImage = image ?? pipeline.cachedThumbnail(forPath: url.path)

        Group {
            if let cg = currentImage {
                Image(decorative: cg, scale: 1.0)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                VStack(spacing: 3) {
                    Image(systemName: "photo")
                        .font(.system(size: placeholderIconSize))
                        .foregroundStyle(.white.opacity(0.32))
                    if showFormatLabel {
                        let ext = url.pathExtension.uppercased()
                        Text(ext.isEmpty ? "IMG" : ext)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url.path) {
            if let cached = pipeline.cachedThumbnail(forPath: url.path) {
                image = cached
                return
            }
            let decoded = await pipeline.loadThumbnail(for: url, maxPixelSize: ImageThumbnailPipeline.unifiedGalleryMaxPx)
            if !Task.isCancelled, let decoded {
                image = decoded
            }
        }
    }
}

/// Expandable full-area thumbnail gallery & detailed list drawer for ImageViewerView.
/// - Powered by native AppKit `NSCollectionView` GPU cell recycling (`NativeThumbnailCollectionView`)
/// - Instant (< 5ms) switching between Small / Medium / Large / Square / Waterfall / List with ZERO UI freeze
/// - Mobile-style smooth elastic vertical scrolling & drag-down handle to collapse
struct ImageThumbnailGalleryView: View {
    @ObservedObject var viewModel: ImageViewerViewModel
    let onSelectAndCollapse: (Int) -> Void
    let onCollapse: () -> Void

    @State private var scrollToCurrentToken: Int = 0
    @State private var dragCollapseOffset: CGFloat = 0

    private let gridHorizontalPadding: CGFloat = 14

    var body: some View {
        let entries = viewModel.filteredAndSortedGalleryEntries()
        let mode = viewModel.thumbnailDisplayMode
        let spacing = mode.preferredGridSpacing

        GeometryReader { geo in
            let colCount = ImageViewerService.adaptiveGridColumnCount(
                availableWidth: geo.size.width,
                mode: mode,
                spacing: spacing,
                horizontalPadding: gridHorizontalPadding
            )

            VStack(spacing: 0) {
                pullDownHandleBar(totalVisible: entries.count)
                Divider().opacity(0.35)
                controlToolbar(totalVisible: entries.count, columnCount: colCount)
                Divider().opacity(0.35)

                if entries.isEmpty {
                    emptyFilteredState
                } else {
                    if mode == .list {
                        detailedListHeaderBar
                        Divider().opacity(0.3)
                    }

                    NativeThumbnailCollectionView(
                        entries: entries,
                        currentIndex: viewModel.currentIndex,
                        displayMode: mode,
                        layoutStyle: viewModel.galleryLayoutStyle,
                        metadataByURL: viewModel.galleryMetadataByURL,
                        metadataVersion: viewModel.galleryMetadataRevision,
                        entriesVersion: "\(viewModel.galleryEntriesRevision)#\(entries.count)",
                        scrollToCurrentToken: scrollToCurrentToken,
                        pipeline: viewModel.thumbnailPipeline,
                        aspectRatioForURL: { viewModel.cachedAspectRatio(for: $0) },
                        onRequestMetadata: { viewModel.requestGalleryMetadataIfNeeded(for: $0) },
                        onSelectAndCollapse: onSelectAndCollapse,
                        onCopyPath: { viewModel.copyFilePath(url: $0) },
                        onRevealInFinder: { viewModel.revealInFinder(url: $0) },
                        onDeleteToTrash: { viewModel.deleteImageToTrash(at: $0) }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: NSColor(calibratedWhite: 0.08, alpha: 0.96)))
            .offset(y: max(0, dragCollapseOffset))
            .onExitCommand {
                onCollapse()
            }
        }
    }

    // MARK: - Top Pull-Down Grab Handle (Click or Swipe Down to Collapse)

    private func pullDownHandleBar(totalVisible: Int) -> some View {
        HStack(spacing: 8) {
            Spacer()
            Button {
                onCollapse()
            } label: {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.white.opacity(0.35))
                        .frame(width: 28, height: 3.5)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("收起全部缩略图")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("(\(totalVisible) / \(viewModel.imageURLs.count))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("点击或向下滑动收起缩略图区，返回大图预览 (Esc)")
            Spacer()
        }
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.55))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    if value.translation.height > 0 {
                        dragCollapseOffset = min(140, value.translation.height * 0.65)
                    }
                }
                .onEnded { value in
                    if value.translation.height > 56 {
                        dragCollapseOffset = 0
                        onCollapse()
                    } else {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                            dragCollapseOffset = 0
                        }
                    }
                }
        )
    }

    // MARK: - Controls Header (Size / List Switcher, Square/Waterfall Switcher, Filter, Sort, Locate)

    private func controlToolbar(totalVisible: Int, columnCount: Int) -> some View {
        HStack(spacing: 8) {
            // Live layout summary pill
            HStack(spacing: 5) {
                Image(systemName: viewModel.thumbnailDisplayMode.isGrid
                    ? viewModel.galleryLayoutStyle.symbolName
                    : viewModel.thumbnailDisplayMode.symbolName)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                if viewModel.thumbnailDisplayMode.isGrid {
                    Text("\(totalVisible) 张 · \(viewModel.galleryLayoutStyle.title) \(columnCount) 列")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                } else {
                    Text("\(totalVisible) 张 · 详细列表")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .fixedSize()

            // Quick filter box
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                TextField("筛选文件名或格式…", text: $viewModel.galleryFilterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                if !viewModel.galleryFilterText.isEmpty {
                    Button {
                        viewModel.galleryFilterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minWidth: 110, maxWidth: 190)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            Spacer(minLength: 4)

            // Sort picker
            Menu {
                ForEach(ImageGallerySortField.allCases) { field in
                    Button {
                        viewModel.toggleGallerySort(by: field)
                    } label: {
                        HStack {
                            Text(field.rawValue)
                            if viewModel.gallerySortField == field {
                                Image(systemName: viewModel.gallerySortAscending ? "arrow.up" : "arrow.down")
                            }
                        }
                    }
                }
                Divider()
                Button {
                    viewModel.gallerySortAscending.toggle()
                } label: {
                    Label(viewModel.gallerySortAscending ? "当前：升序（切换降序）" : "当前：降序（切换升序）", systemImage: "arrow.up.arrow.down")
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.gallerySortAscending ? "arrow.up" : "arrow.down")
                        .font(.system(size: 10, weight: .semibold))
                    Text("排序：\(viewModel.gallerySortField.rawValue)")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Locate currently viewed image
            Button {
                scrollToCurrentToken &+= 1
            } label: {
                Label("定位", systemImage: "scope")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("滚动定位到当前正在预览的图片")

            // Grid Shape Switcher: Square vs Waterfall (Masonry) — instant, zero animation lag!
            if viewModel.thumbnailDisplayMode.isGrid {
                HStack(spacing: 2) {
                    ForEach(ImageGalleryLayoutStyle.allCases) { style in
                        let isSelected = (viewModel.galleryLayoutStyle == style)
                        Button {
                            if viewModel.galleryLayoutStyle != style {
                                viewModel.galleryLayoutStyle = style
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: style.symbolName)
                                    .font(.system(size: 10))
                                Text(style.title)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(isSelected ? Color.white.opacity(0.20) : Color.clear)
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.68))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .fixedSize()
                .help("在正方形网格与原比例瀑布流之间切换")
            }

            // Size & List Display Mode Switcher (小 / 中 / 大 / 列表) — instant, zero animation lag!
            HStack(spacing: 2) {
                ForEach(ImageThumbnailDisplayMode.allCases) { mode in
                    let isSelected = (viewModel.thumbnailDisplayMode == mode)
                    Button {
                        if viewModel.thumbnailDisplayMode != mode {
                            viewModel.thumbnailDisplayMode = mode
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: mode.symbolName)
                                .font(.system(size: 10.5))
                            Text(mode.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(isSelected ? Color.accentColor : Color.clear)
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.35))
    }

    // MARK: - Detailed List Sortable Header Bar

    private var detailedListHeaderBar: some View {
        HStack(spacing: 10) {
            Text("#")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 34, alignment: .trailing)

            Text("缩略")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 38, alignment: .center)

            sortableColumnHeader("文件名", field: .name, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            sortableColumnHeader("格式", field: .format, alignment: .center)
                .frame(width: 62, alignment: .center)

            sortableColumnHeader("像素尺寸", field: .dimensions, alignment: .trailing)
                .frame(width: 100, alignment: .trailing)

            sortableColumnHeader("大小", field: .fileSize, alignment: .trailing)
                .frame(width: 82, alignment: .trailing)

            sortableColumnHeader("创建时间", field: .createdAt, alignment: .trailing)
                .frame(width: 126, alignment: .trailing)

            sortableColumnHeader("修改时间", field: .modifiedAt, alignment: .trailing)
                .frame(width: 126, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.06))
    }

    private func sortableColumnHeader(_ title: String, field: ImageGallerySortField, alignment: Alignment) -> some View {
        let isActive = (viewModel.gallerySortField == field)
        return Button {
            viewModel.toggleGallerySort(by: field)
        } label: {
            HStack(spacing: 3) {
                if alignment == .trailing, isActive {
                    Image(systemName: viewModel.gallerySortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
                Text(title)
                    .font(.system(size: 11, weight: isActive ? .bold : .semibold))
                    .foregroundStyle(isActive ? Color.accentColor : .white.opacity(0.72))
                if alignment != .trailing, isActive {
                    Image(systemName: viewModel.gallerySortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyFilteredState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28))
                .foregroundStyle(.white.opacity(0.45))
            Text("没有匹配「\(viewModel.galleryFilterText)」的图片")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
            Button("清空筛选条件") {
                viewModel.galleryFilterText = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
