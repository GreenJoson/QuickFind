import AppKit
import SwiftUI

/// Zero-churn per-cell asynchronous thumbnail view backed by `ImageThumbnailPipeline` (L1 RAM + L2 Disk + LIFO decode).
/// Updating a decoded thumbnail only re-renders this single cell — never the entire gallery or viewer!
struct AsyncThumbnailImageView: View {
    let url: URL
    let targetPixelSize: Int
    let pipeline: ImageThumbnailPipeline
    let contentMode: ContentMode
    let placeholderIconSize: CGFloat
    let showFormatLabel: Bool

    @State private var image: CGImage?
    @State private var loadedBucket: Int = 0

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

        let bucket = ImageThumbnailPipeline.bucketSize(for: targetPixelSize)
        if let exact = pipeline.cachedThumbnail(for: url, maxPixelSize: bucket) {
            _image = State(initialValue: exact)
            _loadedBucket = State(initialValue: bucket)
        } else if let fallback = pipeline.anyCachedThumbnailPlaceholder(for: url) {
            _image = State(initialValue: fallback)
            _loadedBucket = State(initialValue: 0)
        } else {
            _image = State(initialValue: nil)
            _loadedBucket = State(initialValue: 0)
        }
    }

    private var bucket: Int {
        ImageThumbnailPipeline.bucketSize(for: targetPixelSize)
    }

    var body: some View {
        let currentImage = image ?? pipeline.cachedThumbnail(for: url, maxPixelSize: bucket) ?? pipeline.anyCachedThumbnailPlaceholder(for: url)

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
        .task(id: "\(url.path)#\(bucket)") {
            let targetBucket = bucket
            if let exact = pipeline.cachedThumbnail(for: url, maxPixelSize: targetBucket) {
                image = exact
                loadedBucket = targetBucket
                return
            }
            if loadedBucket < targetBucket {
                let decoded = await pipeline.loadThumbnail(for: url, maxPixelSize: targetBucket)
                if !Task.isCancelled, let decoded {
                    image = decoded
                    loadedBucket = targetBucket
                }
            }
        }
    }
}

/// Expandable full-area thumbnail gallery & detailed list drawer for ImageViewerView.
/// - Mobile-style smooth elastic vertical scrolling & drag-down handle to collapse
/// - Display modes: Small / Medium / Large adaptive grid + Detailed List (Name, Format, Dimensions, Size, Created, Modified)
/// - Grid layouts: Square (uniform 1:1 tiles) & Waterfall / Masonry (preserves original rectangular aspect ratios!)
/// - Backed by L1 RAM + L2 Disk cache + zero-churn per-tile rendering for 100x smoother scrolling on large folders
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
                } else if mode == .list {
                    detailedListView(entries: entries)
                } else if viewModel.galleryLayoutStyle == .waterfall {
                    waterfallGridView(
                        entries: entries,
                        columnCount: colCount,
                        containerWidth: geo.size.width,
                        mode: mode,
                        spacing: spacing
                    )
                } else {
                    squareGridView(
                        entries: entries,
                        columnCount: colCount,
                        containerWidth: geo.size.width,
                        mode: mode,
                        spacing: spacing
                    )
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

            // Grid Shape Switcher: Square vs Waterfall (Masonry)
            if viewModel.thumbnailDisplayMode.isGrid {
                HStack(spacing: 2) {
                    ForEach(ImageGalleryLayoutStyle.allCases) { style in
                        let isSelected = (viewModel.galleryLayoutStyle == style)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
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

            // Size & List Display Mode Switcher (小 / 中 / 大 / 列表)
            HStack(spacing: 2) {
                ForEach(ImageThumbnailDisplayMode.allCases) { mode in
                    let isSelected = (viewModel.thumbnailDisplayMode == mode)
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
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

    // MARK: - Square Adaptive Multi-Column Grid (Strictly Sized Small / Medium / Large)

    private func squareGridView(
        entries: [(index: Int, url: URL)],
        columnCount: Int,
        containerWidth: CGFloat,
        mode: ImageThumbnailDisplayMode,
        spacing: CGFloat
    ) -> some View {
        let tileWidth = ImageViewerService.adaptiveTileWidth(
            availableWidth: containerWidth,
            mode: mode,
            columnCount: columnCount,
            spacing: spacing,
            horizontalPadding: gridHorizontalPadding
        )
        let cardPadding: CGFloat = mode == .small ? 2 : 5
        let innerSize = max(44, tileWidth - cardPadding * 2)
        let columns = Array(repeating: GridItem(.fixed(tileWidth), spacing: spacing), count: max(1, columnCount))
        let decodePx = mode.thumbnailDecodeMaxPx

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVGrid(columns: columns, spacing: spacing) {
                    ForEach(entries, id: \.url) { item in
                        let isSelected = (item.index == viewModel.currentIndex)
                        galleryCard(
                            index: item.index,
                            url: item.url,
                            isSelected: isSelected,
                            cardWidth: tileWidth,
                            innerWidth: innerSize,
                            imageHeight: innerSize,
                            cardPadding: cardPadding,
                            mode: mode,
                            decodePx: decodePx,
                            contentMode: .fill
                        )
                        .id(item.index)
                    }
                }
                .padding(.horizontal, gridHorizontalPadding)
                .padding(.vertical, 12)
                .background(MobileElasticScrollConfigurator())
            }
            .onAppear {
                DispatchQueue.main.async {
                    proxy.scrollTo(viewModel.currentIndex, anchor: .center)
                }
            }
            .onChange(of: scrollToCurrentToken) { _, _ in
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(viewModel.currentIndex, anchor: .center)
                }
            }
        }
    }

    // MARK: - Waterfall / Masonry Multi-Column Grid (Preserves Original Rectangular Proportions!)

    private func waterfallGridView(
        entries: [(index: Int, url: URL)],
        columnCount: Int,
        containerWidth: CGFloat,
        mode: ImageThumbnailDisplayMode,
        spacing: CGFloat
    ) -> some View {
        let tileWidth = ImageViewerService.adaptiveTileWidth(
            availableWidth: containerWidth,
            mode: mode,
            columnCount: columnCount,
            spacing: spacing,
            horizontalPadding: gridHorizontalPadding
        )
        let cardPadding: CGFloat = mode == .small ? 2 : 5
        let innerWidth = max(44, tileWidth - cardPadding * 2)
        let footerHeight: CGFloat = {
            switch mode {
            case .small: return cardPadding * 2
            case .medium: return cardPadding * 2 + 24
            case .large: return cardPadding * 2 + 40
            case .list: return 0
            }
        }()
        let decodePx = mode.thumbnailDecodeMaxPx

        let waterfallColumns = ImageViewerService.buildWaterfallColumns(
            entries: entries,
            aspectRatioForURL: { viewModel.cachedAspectRatio(for: $0) },
            columnCount: columnCount,
            innerImageWidth: innerWidth,
            spacing: spacing,
            footerHeight: footerHeight
        )

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(0..<waterfallColumns.count, id: \.self) { colIdx in
                        LazyVStack(spacing: spacing) {
                            ForEach(waterfallColumns[colIdx]) { placement in
                                let isSelected = (placement.index == viewModel.currentIndex)
                                galleryCard(
                                    index: placement.index,
                                    url: placement.url,
                                    isSelected: isSelected,
                                    cardWidth: tileWidth,
                                    innerWidth: innerWidth,
                                    imageHeight: placement.imageHeight,
                                    cardPadding: cardPadding,
                                    mode: mode,
                                    decodePx: decodePx,
                                    contentMode: .fill
                                )
                                .id(placement.index)
                            }
                        }
                        .frame(width: tileWidth)
                    }
                }
                .padding(.horizontal, gridHorizontalPadding)
                .padding(.vertical, 12)
                .background(MobileElasticScrollConfigurator())
            }
            .onAppear {
                DispatchQueue.main.async {
                    proxy.scrollTo(viewModel.currentIndex, anchor: .center)
                }
            }
            .onChange(of: scrollToCurrentToken) { _, _ in
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(viewModel.currentIndex, anchor: .center)
                }
            }
        }
    }

    // MARK: - Shared Grid / Waterfall Card (Pixel-Exact Sizing, Zero Overflow)

    private func galleryCard(
        index: Int,
        url: URL,
        isSelected: Bool,
        cardWidth: CGFloat,
        innerWidth: CGFloat,
        imageHeight: CGFloat,
        cardPadding: CGFloat,
        mode: ImageThumbnailDisplayMode,
        decodePx: Int,
        contentMode: ContentMode
    ) -> some View {
        let ext = url.pathExtension.uppercased()

        return Button {
            onSelectAndCollapse(index)
        } label: {
            VStack(alignment: .leading, spacing: mode == .small ? 0 : 5) {
                // Exact fixed-frame image viewport prevents SwiftUI aspectRatio(.fill) from ever stretching columns!
                Color.white.opacity(0.06)
                    .frame(width: innerWidth, height: imageHeight)
                    .overlay {
                        AsyncThumbnailImageView(
                            url: url,
                            targetPixelSize: decodePx,
                            pipeline: viewModel.thumbnailPipeline,
                            contentMode: contentMode,
                            placeholderIconSize: mode == .small ? 13 : 20,
                            showFormatLabel: mode != .small
                        )
                        .frame(width: innerWidth, height: imageHeight)
                    }
                    .clipped()
                    .overlay(alignment: .topLeading) {
                        // Top-left index & format badges
                        HStack(spacing: 3) {
                            Text("#\(index + 1)")
                                .font(.system(size: mode == .small ? 8.5 : 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, mode == .small ? 4 : 5)
                                .padding(.vertical, 1.5)
                                .background(isSelected ? Color.accentColor : Color.black.opacity(0.58))
                                .clipShape(Capsule())

                            if mode != .small && !ext.isEmpty {
                                Text(ext)
                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color.black.opacity(0.55))
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(mode == .small ? 4 : 6)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: mode == .small ? 5 : 8, style: .continuous))

                if mode != .small {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent)
                            .font(.system(size: mode == .large ? 12 : 11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if mode == .large, let meta = viewModel.galleryMetadataByURL[url] {
                            HStack(spacing: 5) {
                                Text(meta.formattedDimensions)
                                Text("·")
                                Text(meta.formattedSize)
                            }
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                        }
                    }
                    .frame(width: innerWidth, alignment: .leading)
                    .padding(.horizontal, 2)
                    .padding(.bottom, 2)
                }
            }
            .padding(cardPadding)
            .frame(width: cardWidth)
            .background(
                RoundedRectangle(cornerRadius: mode == .small ? 7 : 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: mode == .small ? 7 : 10, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.10), lineWidth: isSelected ? 2.2 : 0.8)
            )
        }
        .buttonStyle(.plain)
        .help(url.lastPathComponent)
        .onAppear {
            if mode == .large {
                viewModel.requestGalleryMetadataIfNeeded(for: url)
            }
        }
        .contextMenu {
            tileContextMenu(index: index, url: url)
        }
    }

    // MARK: - Detailed List Mode (Filename, Format, Dimensions, Size, Created, Modified)

    private func detailedListView(entries: [(index: Int, url: URL)]) -> some View {
        VStack(spacing: 0) {
            // Clickable Sortable Table Header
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

            Divider().opacity(0.3)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(entries.enumerated()), id: \.element.url) { rowIdx, item in
                            let isSelected = (item.index == viewModel.currentIndex)
                            detailedListRow(
                                rowIdx: rowIdx,
                                imageIndex: item.index,
                                url: item.url,
                                isSelected: isSelected
                            )
                            .id(item.index)
                        }
                    }
                    .padding(.vertical, 4)
                    .background(MobileElasticScrollConfigurator())
                }
                .onAppear {
                    DispatchQueue.main.async {
                        proxy.scrollTo(viewModel.currentIndex, anchor: .center)
                    }
                }
                .onChange(of: scrollToCurrentToken) { _, _ in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        proxy.scrollTo(viewModel.currentIndex, anchor: .center)
                    }
                }
            }
        }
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
        }
        .buttonStyle(.plain)
    }

    private func detailedListRow(
        rowIdx: Int,
        imageIndex: Int,
        url: URL,
        isSelected: Bool
    ) -> some View {
        let meta = viewModel.galleryMetadataByURL[url]
        let ext = meta?.formatLabel ?? url.pathExtension.uppercased()

        return Button {
            onSelectAndCollapse(imageIndex)
        } label: {
            HStack(spacing: 10) {
                Text("\(imageIndex + 1)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.45))
                    .frame(width: 34, alignment: .trailing)

                Color.white.opacity(0.08)
                    .frame(width: 36, height: 28)
                    .overlay {
                        AsyncThumbnailImageView(
                            url: url,
                            targetPixelSize: ImageThumbnailDisplayMode.list.thumbnailDecodeMaxPx,
                            pipeline: viewModel.thumbnailPipeline,
                            contentMode: .fill,
                            placeholderIconSize: 11,
                            showFormatLabel: false
                        )
                        .frame(width: 36, height: 28)
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.14), lineWidth: isSelected ? 1.5 : 0.6)
                    )

                Text(url.lastPathComponent)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(ext.isEmpty ? "IMG" : ext)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(formatBadgeColor(ext))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(formatBadgeColor(ext).opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .frame(width: 62, alignment: .center)

                Text(meta?.formattedDimensions ?? "…")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 100, alignment: .trailing)

                Text(meta?.formattedSize ?? "…")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 82, alignment: .trailing)

                Text(meta?.formattedCreatedAt ?? "…")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(width: 126, alignment: .trailing)

                Text(meta?.formattedModifiedAt ?? "…")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(width: 126, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.28)
                    : (rowIdx % 2 == 0 ? Color.white.opacity(0.025) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear {
            viewModel.requestGalleryMetadataIfNeeded(for: url)
        }
        .contextMenu {
            tileContextMenu(index: imageIndex, url: url)
        }
    }

    private func formatBadgeColor(_ ext: String) -> Color {
        switch ext.uppercased() {
        case "PNG": return .cyan
        case "JPG", "JPEG": return .green
        case "WEBP", "AVIF": return .orange
        case "PSD": return .blue
        case "HEIC", "HEIF": return .purple
        case "GIF": return .pink
        case "SVG": return .yellow
        default: return .gray
        }
    }

    @ViewBuilder
    private func tileContextMenu(index: Int, url: URL) -> some View {
        Button("查看大图") {
            onSelectAndCollapse(index)
        }
        Divider()
        Button("复制文件路径") {
            viewModel.copyFilePath(url: url)
        }
        Button("在 Finder 中显示") {
            viewModel.revealInFinder(url: url)
        }
        Divider()
        Button("移到废纸篓", role: .destructive) {
            viewModel.deleteImageToTrash(at: index)
        }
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

/// Ensures the enclosing NSScrollView uses smooth mobile-like rubber-band vertical elasticity.
private struct MobileElasticScrollConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configureScrollView(from: view)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configureScrollView(from: nsView)
        }
    }

    private func configureScrollView(from view: NSView) {
        var cursor: NSView? = view.superview
        while let current = cursor {
            if let scroll = current as? NSScrollView {
                scroll.verticalScrollElasticity = .allowed
                scroll.horizontalScrollElasticity = .none
                scroll.usesPredominantAxisScrolling = true
                return
            }
            cursor = current.superview
        }
    }
}
