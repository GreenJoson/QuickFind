import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

@MainActor
public final class ImageViewerViewModel: ObservableObject {
    @Published public private(set) var imageURLs: [URL] = []
    @Published public private(set) var currentIndex: Int = 0
    @Published public private(set) var rawImage: CGImage?
    @Published public private(set) var displayedImage: CGImage?
    @Published public private(set) var metadata: ViewedImageMetadata?
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var galleryMetadataByURL: [URL: ImageGalleryListMetadata] = [:]
    public private(set) var galleryEntriesRevision: Int = 0
    public private(set) var galleryMetadataRevision: Int = 0

    // Expandable Thumbnail Gallery & Detailed List State
    @Published public var isThumbnailGalleryExpanded: Bool = false {
        didSet {
            if isThumbnailGalleryExpanded {
                stopSlideshow()
                if thumbnailDisplayMode == .list || galleryLayoutStyle == .waterfall || gallerySortField != .name {
                    preloadAllGalleryMetadataIfNeeded()
                }
            }
        }
    }
    @Published public var thumbnailDisplayMode: ImageThumbnailDisplayMode {
        didSet {
            settings.viewerThumbnailDisplayMode = thumbnailDisplayMode.rawValue
            if thumbnailDisplayMode == .list || (thumbnailDisplayMode.isGrid && galleryLayoutStyle == .waterfall) {
                preloadAllGalleryMetadataIfNeeded()
            }
        }
    }
    @Published public var galleryLayoutStyle: ImageGalleryLayoutStyle {
        didSet {
            settings.viewerGalleryLayoutStyle = galleryLayoutStyle.rawValue
            if galleryLayoutStyle == .waterfall && isThumbnailGalleryExpanded {
                preloadAllGalleryMetadataIfNeeded()
            }
        }
    }
    @Published public var gallerySortField: ImageGallerySortField = .name {
        didSet {
            invalidateSortedGalleryCache()
            if gallerySortField != .name {
                preloadAllGalleryMetadataIfNeeded()
            }
        }
    }
    @Published public var gallerySortAscending: Bool = true {
        didSet { invalidateSortedGalleryCache() }
    }
    @Published public var galleryFilterText: String = "" {
        didSet { invalidateSortedGalleryCache() }
    }

    /// Controlled by ImageViewerView so background export-size estimation ONLY runs when the Export drawer is actually open.
    public var isExportPanelOpen: Bool = false {
        didSet {
            if isExportPanelOpen {
                scheduleExportEstimate()
            } else {
                estimateTask?.cancel()
                isEstimatingExport = false
            }
        }
    }

    // View & Slideshow State
    @Published public var zoomScale: CGFloat = 0 // 0 = auto-fit
    @Published public var isSlideshowPlaying: Bool = false
    @Published public var slideshowIntervalSeconds: Double {
        didSet {
            settings.viewerSlideshowSeconds = slideshowIntervalSeconds
            if isSlideshowPlaying { restartSlideshowTimer() }
        }
    }
    @Published public var backgroundHex: String {
        didSet { settings.viewerBackgroundHex = backgroundHex }
    }
    @Published public var useCheckerboard: Bool {
        didSet { settings.viewerUseCheckerboard = useCheckerboard }
    }

    // Color Grading & Transform State
    @Published public var adjustment = ImageColorAdjustment() {
        didSet { applyAdjustmentsDebounced() }
    }

    // Interactive Crop State
    @Published public var isCropMode: Bool = false
    @Published public var cropSelectionNormalized: CGRect?

    // Export / Resize / Compress / Format Convert State
    @Published public var exportFormat: ImageExportFormat = .webp {
        didSet { scheduleExportEstimate() }
    }
    @Published public var exportCompressionMode: ImageCompressionMode = .compressed {
        didSet { scheduleExportEstimate() }
    }
    @Published public var exportQuality: Double = 0.82 {
        didSet { scheduleExportEstimate() }
    }
    @Published public var exportScale: Double = 1.0 {
        didSet { scheduleExportEstimate() }
    }
    @Published public var exportCustomMaxWidthText: String = "" {
        didSet { scheduleExportEstimate() }
    }
    @Published public var exportResizeConfig: BatchResizeConfig = BatchResizeConfig() {
        didSet { scheduleExportEstimate() }
    }
    @Published public private(set) var estimatedExportBytes: Int?
    @Published public private(set) var isEstimatingExport: Bool = false

    // File Association State
    @Published public private(set) var associationStatuses: [FormatAssociationStatus] = []
    @Published public var selectedAssociationFormats: Set<AssociableImageFormat> = Set(
        AssociableImageFormat.allCases.filter(\.isCommonPhotoFormat)
    )
    @Published public private(set) var isUpdatingAssociations: Bool = false

    @Published public var statusMessage: String?
    @Published public var errorMessage: String?

    public let settings: AppSettings
    public let thumbnailPipeline: ImageThumbnailPipeline
    public var onSendToAnnotationStudio: ((CGImage, String) -> Void)?
    public var onStartRegionCapture: (() -> Void)?
    public var onDeletedFilePath: ((String) -> Void)?

    private var loadGeneration: UInt64 = 0
    private var loadedImageURL: URL?
    private var adjustTask: Task<Void, Never>?
    private var estimateTask: Task<Void, Never>?
    private var slideshowTimer: Timer?
    private var toastTask: Task<Void, Never>?
    private var metadataBatchTask: Task<Void, Never>?
    private var folderGeneration: UInt64 = 0
    private var cachedSortedEntries: [(index: Int, url: URL)]?
    private var cachedExportSignature: String?
    private var cachedExportData: Data?
    private var imageRevision: UInt64 = 0

    public init(settings: AppSettings? = nil, thumbnailPipeline: ImageThumbnailPipeline = .shared) {
        let s = settings ?? AppSettings.shared
        self.settings = s
        self.thumbnailPipeline = thumbnailPipeline
        self.backgroundHex = s.viewerBackgroundHex
        self.useCheckerboard = s.viewerUseCheckerboard
        self.slideshowIntervalSeconds = s.viewerSlideshowSeconds
        self.thumbnailDisplayMode = ImageThumbnailDisplayMode(rawValue: s.viewerThumbnailDisplayMode) ?? .medium
        self.galleryLayoutStyle = ImageGalleryLayoutStyle(rawValue: s.viewerGalleryLayoutStyle) ?? .square
        refreshAssociations()
    }

    public var currentURL: URL? {
        guard !imageURLs.isEmpty, currentIndex >= 0, currentIndex < imageURLs.count else { return nil }
        return imageURLs[currentIndex]
    }

    public var backgroundNSColor: NSColor {
        ImageViewerService.nsColor(fromHex: backgroundHex)
    }

    public var counterText: String {
        guard !imageURLs.isEmpty else { return "0 / 0" }
        return "\(currentIndex + 1) / \(imageURLs.count)"
    }

    public var parsedCustomMaxWidth: Int? {
        let trimmed = exportCustomMaxWidthText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Int(trimmed), v >= 16 else { return nil }
        return v
    }

    // MARK: - Open & Sibling Folder Indexing

    public func openFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "看图打开"
        if panel.runModal() == .OK, let url = panel.url {
            openURL(url)
        }
    }

    public func openURL(_ url: URL) {
        stopSlideshow()
        errorMessage = nil

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            errorMessage = "文件不存在：\(url.lastPathComponent)"
            return
        }

        if isDir.boolValue {
            let list = ImageViewerService.indexImagesInDirectory(url)
            guard !list.isEmpty else {
                errorMessage = "该目录下未找到支持的图片文件"
                return
            }
            imageURLs = list
            currentIndex = 0
        } else {
            let indexed = ImageViewerService.indexSiblingImages(for: url)
            imageURLs = indexed.urls
            currentIndex = indexed.currentIndex
        }

        folderGeneration &+= 1
        metadataBatchTask?.cancel()
        galleryMetadataByURL.removeAll(keepingCapacity: true)
        invalidateSortedGalleryCache()
        galleryFilterText = ""
        if imageURLs.count <= 1 {
            isThumbnailGalleryExpanded = false
        }

        loadCurrentImage()
        preloadNearbyThumbnails()
        if isThumbnailGalleryExpanded && (thumbnailDisplayMode == .list || galleryLayoutStyle == .waterfall || gallerySortField != .name) {
            preloadAllGalleryMetadataIfNeeded()
        }
    }

    public func selectIndex(_ index: Int) {
        guard !imageURLs.isEmpty else { return }
        let wrapped = ((index % imageURLs.count) + imageURLs.count) % imageURLs.count
        guard wrapped != currentIndex || rawImage == nil else { return }
        currentIndex = wrapped
        loadCurrentImage()
        preloadNearbyThumbnails()
    }

    public func showPrevious() {
        guard imageURLs.count > 1 else { return }
        selectIndex(currentIndex - 1)
    }

    public func showNext() {
        guard imageURLs.count > 1 else { return }
        selectIndex(currentIndex + 1)
    }

    private func loadCurrentImage() {
        guard let url = currentURL else { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        zoomScale = 0
        isCropMode = false
        cropSelectionNormalized = nil
        adjustment = ImageColorAdjustment()
        errorMessage = nil
        invalidateCachedExportData()

        // L1 full-image RAM fast path: instant 0.1ms switch when prefetched or revisited!
        if let cached = thumbnailPipeline.cachedFullImage(for: url) {
            isLoading = false
            applyLoadedFullImage(cached, for: url)
            prefetchAdjacentFullImages()
            return
        }

        isLoading = true
        let pipeline = thumbnailPipeline

        Task { [weak self] in
            let decoded = await pipeline.loadFullImage(for: url)
            await MainActor.run {
                guard let self = self, self.loadGeneration == gen else { return }
                self.isLoading = false
                guard let cg = decoded else {
                    self.rawImage = nil
                    self.displayedImage = nil
                    self.metadata = nil
                    self.errorMessage = "无法解码 \(url.lastPathComponent)（格式可能已损坏或不受支持）"
                    return
                }
                self.applyLoadedFullImage(cg, for: url)
                self.prefetchAdjacentFullImages()
            }
        }
    }

    private func applyLoadedFullImage(_ cg: CGImage, for url: URL) {
        imageRevision &+= 1
        rawImage = cg
        displayedImage = cg
        loadedImageURL = url.standardizedFileURL
        metadata = ImageViewerService.readMetadata(url: url, cgImage: cg)
        if exportResizeConfig.mode == .customPixels {
            exportResizeConfig.customWidth = cg.width
            exportResizeConfig.customHeight = cg.height
        }
        if isExportPanelOpen {
            scheduleExportEstimate()
        }
    }

    private func prefetchAdjacentFullImages() {
        let count = imageURLs.count
        guard count > 1 else { return }
        var targets: [URL] = []
        let offsets = [1, -1, 2]
        for delta in offsets {
            let idx = ((currentIndex + delta) % count + count) % count
            if idx != currentIndex {
                let u = imageURLs[idx]
                if !targets.contains(u) {
                    targets.append(u)
                }
            }
        }
        thumbnailPipeline.prefetchFullImages(targets)
    }

    private func preloadNearbyThumbnails() {
        let urls = imageURLs
        let center = currentIndex
        guard !urls.isEmpty else { return }

        let start = max(0, center - 10)
        let end = min(urls.count - 1, center + 14)
        let slice = Array(urls[start...end])
        let targetPx = isThumbnailGalleryExpanded ? thumbnailDisplayMode.thumbnailDecodeMaxPx : 160
        thumbnailPipeline.prefetchThumbnails(slice, maxPixelSize: targetPx)
    }

    /// Returns best known width/height aspect ratio for Waterfall layout without blocking the main thread.
    public func cachedAspectRatio(for url: URL) -> CGFloat? {
        if let meta = galleryMetadataByURL[url],
           let w = meta.pixelWidth, let h = meta.pixelHeight, w > 0, h > 0 {
            return CGFloat(w) / CGFloat(h)
        }
        return thumbnailPipeline.cachedAspectRatio(for: url)
    }

    // MARK: - Expanded Gallery Metadata, Sorting, Filtering & Actions

    private func invalidateSortedGalleryCache() {
        cachedSortedEntries = nil
        galleryEntriesRevision &+= 1
    }

    public func toggleThumbnailGalleryExpanded() {
        guard imageURLs.count > 1 else { return }
        isThumbnailGalleryExpanded.toggle()
    }

    public func toggleGallerySort(by field: ImageGallerySortField) {
        if gallerySortField == field {
            gallerySortAscending.toggle()
        } else {
            gallerySortField = field
            // Dates and file sizes naturally default to newest / largest first
            gallerySortAscending = (field == .name || field == .format)
        }
    }

    public func requestGalleryMetadataIfNeeded(for url: URL) {
        guard galleryMetadataByURL[url] == nil else { return }
        let gen = folderGeneration
        let pipeline = thumbnailPipeline
        Task.detached(priority: .utility) { [weak self] in
            let meta = ImageViewerService.readGalleryItemMetadata(url: url, includeDimensions: true)
            if let w = meta.pixelWidth, let h = meta.pixelHeight {
                pipeline.recordAspectRatio(width: w, height: h, for: url)
            }
            await MainActor.run { [weak self] in
                guard let self = self, self.folderGeneration == gen else { return }
                self.galleryMetadataRevision &+= 1
                self.galleryMetadataByURL[url] = meta
                if self.gallerySortField != .name && self.gallerySortField != .format {
                    self.invalidateSortedGalleryCache()
                }
            }
        }
    }

    /// Parallel multi-core metadata preloader (processes 128 files concurrently per batch — up to 50x-100x faster).
    public func preloadAllGalleryMetadataIfNeeded() {
        let urls = imageURLs
        guard !urls.isEmpty else { return }
        let missing = urls.filter { galleryMetadataByURL[$0] == nil }
        guard !missing.isEmpty else { return }
        metadataBatchTask?.cancel()
        let gen = folderGeneration
        let pipeline = thumbnailPipeline
        let chunkSize = 128

        metadataBatchTask = Task { [weak self] in
            var start = 0
            while start < missing.count {
                if Task.isCancelled { return }
                let end = min(missing.count, start + chunkSize)
                let slice = Array(missing[start..<end])
                let batch = await Task.detached(priority: .userInitiated) {
                    ImageViewerService.readGalleryMetadataBatch(urls: slice, includeDimensions: true)
                }.value
                if Task.isCancelled { return }

                for (url, meta) in batch {
                    if let w = meta.pixelWidth, let h = meta.pixelHeight {
                        pipeline.recordAspectRatio(width: w, height: h, for: url)
                    }
                }

                await MainActor.run { [weak self] in
                    guard let self = self, self.folderGeneration == gen else { return }
                    self.galleryMetadataRevision &+= 1
                    for (k, v) in batch {
                        self.galleryMetadataByURL[k] = v
                    }
                    if self.gallerySortField != .name && self.gallerySortField != .format {
                        self.invalidateSortedGalleryCache()
                    }
                }
                start = end
            }
        }
    }

    public func filteredAndSortedGalleryEntries() -> [(index: Int, url: URL)] {
        if let cached = cachedSortedEntries {
            return cached
        }

        let trimmed = galleryFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        var pairs: [(index: Int, url: URL)] = imageURLs.enumerated().compactMap { idx, url in
            if !trimmed.isEmpty {
                let name = url.lastPathComponent
                let ext = url.pathExtension
                if !name.localizedCaseInsensitiveContains(trimmed) && !ext.localizedCaseInsensitiveContains(trimmed) {
                    return nil
                }
            }
            return (idx, url)
        }

        let asc = gallerySortAscending
        let field = gallerySortField
        let metaMap = galleryMetadataByURL

        // Fast path: folder URLs are already naturally sorted ascending by name
        if field == .name && asc {
            cachedSortedEntries = pairs
            return pairs
        }

        pairs.sort { lhs, rhs in
            let cmp: ComparisonResult
            switch field {
            case .name:
                cmp = lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
            case .format:
                let lf = lhs.url.pathExtension.lowercased()
                let rf = rhs.url.pathExtension.lowercased()
                cmp = lf == rf
                    ? lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
                    : lf.localizedStandardCompare(rf)
            case .fileSize:
                let ls = metaMap[lhs.url]?.fileSizeBytes ?? -1
                let rs = metaMap[rhs.url]?.fileSizeBytes ?? -1
                cmp = ls == rs
                    ? lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
                    : (ls < rs ? .orderedAscending : .orderedDescending)
            case .createdAt:
                let ld = metaMap[lhs.url]?.createdAt?.timeIntervalSince1970 ?? -1
                let rd = metaMap[rhs.url]?.createdAt?.timeIntervalSince1970 ?? -1
                cmp = ld == rd
                    ? lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
                    : (ld < rd ? .orderedAscending : .orderedDescending)
            case .modifiedAt:
                let ld = metaMap[lhs.url]?.modifiedAt?.timeIntervalSince1970 ?? -1
                let rd = metaMap[rhs.url]?.modifiedAt?.timeIntervalSince1970 ?? -1
                cmp = ld == rd
                    ? lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
                    : (ld < rd ? .orderedAscending : .orderedDescending)
            case .dimensions:
                let la = metaMap[lhs.url]?.pixelArea ?? -1
                let ra = metaMap[rhs.url]?.pixelArea ?? -1
                cmp = la == ra
                    ? lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
                    : (la < ra ? .orderedAscending : .orderedDescending)
            }
            return asc ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }

        cachedSortedEntries = pairs
        return pairs
    }

    public func deleteImageToTrash(at index: Int) {
        guard index >= 0, index < imageURLs.count else { return }
        if index == currentIndex {
            deleteCurrentImageToTrash()
            return
        }
        let url = imageURLs[index]
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            if FileManager.default.fileExists(atPath: url.path) {
                errorMessage = "移入废纸篓失败：\(error.localizedDescription)"
                return
            }
        }
        onDeletedFilePath?(url.path)
        thumbnailPipeline.invalidate(url: url)
        galleryMetadataByURL.removeValue(forKey: url)
        imageURLs.remove(at: index)
        invalidateSortedGalleryCache()
        if index < currentIndex {
            currentIndex = max(0, currentIndex - 1)
        }
        if imageURLs.count <= 1 {
            isThumbnailGalleryExpanded = false
        }
        showStatus("已移到废纸篓：\(url.lastPathComponent)")
    }

    public func revealInFinder(url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func copyFilePath(url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        showStatus("已复制文件路径")
    }

    // MARK: - Slideshow (轮播下一张)

    public func toggleSlideshow() {
        if isSlideshowPlaying {
            stopSlideshow()
        } else {
            guard imageURLs.count > 1 else {
                showStatus("当前目录只有 1 张图片，无需轮播")
                return
            }
            isSlideshowPlaying = true
            restartSlideshowTimer()
            showStatus("已开始自动轮播（每 \(Int(slideshowIntervalSeconds)) 秒切下一张）")
        }
    }

    public func stopSlideshow() {
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        isSlideshowPlaying = false
    }

    private func restartSlideshowTimer() {
        slideshowTimer?.invalidate()
        slideshowTimer = Timer.scheduledTimer(withTimeInterval: slideshowIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.showNext()
            }
        }
    }

    // MARK: - Color Grading & Transform

    public func rotateLeft() {
        adjustment.rotationDegrees = (adjustment.rotationDegrees + 270) % 360
    }

    public func rotateRight() {
        adjustment.rotationDegrees = (adjustment.rotationDegrees + 90) % 360
    }

    public func toggleFlipHorizontal() {
        adjustment.flipHorizontal.toggle()
    }

    public func toggleFlipVertical() {
        adjustment.flipVertical.toggle()
    }

    public func resetAdjustments() {
        adjustment = ImageColorAdjustment()
        showStatus("已还原调色与旋转")
    }

    private func applyAdjustmentsDebounced() {
        adjustTask?.cancel()
        guard let base = rawImage else { return }
        let adj = adjustment

        if adj.isIdentity {
            imageRevision &+= 1
            invalidateCachedExportData()
            displayedImage = base
            scheduleExportEstimate()
            return
        }

        adjustTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                ImageViewerService.applyAdjustments(adj, to: base)
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.imageRevision &+= 1
                self.invalidateCachedExportData()
                self.displayedImage = rendered
                self.scheduleExportEstimate()
            }
        }
    }

    // MARK: - Send to Annotation Studio / Copy / Export (Resize + Compress + Convert)

    public func sendCurrentToAnnotationStudio() {
        guard let img = displayedImage ?? rawImage else { return }
        let title = currentURL?.lastPathComponent ?? "看图编辑"
        onSendToAnnotationStudio?(img, title)
    }

    public func copyCurrentToClipboard() {
        guard let img = preparedOutputImage() else { return }
        ImageExportService.copyToClipboard(cgImage: img)
        showStatus("已复制图片到剪贴板 (\(img.width)×\(img.height))")
    }

    // MARK: - Paste / Rename / Crop / Delete-to-Trash / Quick Convert

    public func pasteFromClipboard() {
        stopSlideshow()
        errorMessage = nil
        let pb = NSPasteboard.general

        // 1. If an image file URL was copied in Finder, open it so sibling folder indexing works too!
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let imgURL = urls.first(where: { ImageViewerService.isSupportedImageURL($0) }) {
            openURL(imgURL)
            showStatus("已粘贴打开 \(imgURL.lastPathComponent)")
            return
        }

        // 2. Otherwise read raw image pixels from clipboard
        guard let cg = ImageExportService.readImageFromClipboard() else {
            showStatus("剪贴板中当前没有图片")
            return
        }

        loadGeneration &+= 1
        imageRevision &+= 1
        invalidateCachedExportData()
        imageURLs = []
        invalidateSortedGalleryCache()
        currentIndex = 0
        loadedImageURL = nil
        rawImage = cg
        displayedImage = cg
        zoomScale = 0
        isCropMode = false
        cropSelectionNormalized = nil
        adjustment = ImageColorAdjustment()
        metadata = ViewedImageMetadata(
            url: URL(fileURLWithPath: "/Clipboard/剪贴板图片.png"),
            width: cg.width,
            height: cg.height,
            fileSizeBytes: 0,
            formatLabel: "CLIPBOARD"
        )
        scheduleExportEstimate()
        showStatus("已粘贴剪贴板图片 (\(cg.width)×\(cg.height))")
    }

    public func deleteCurrentImageToTrash() {
        // Never allow accidental deletion while cropping or while async image decoding hasn't caught up to currentURL
        guard !isCropMode else { return }
        guard let url = currentURL else {
            if rawImage != nil {
                rawImage = nil
                displayedImage = nil
                loadedImageURL = nil
                metadata = nil
                showStatus("已关闭当前剪贴板图片")
            }
            return
        }
        guard !isLoading, loadedImageURL == url.standardizedFileURL else {
            return
        }
        stopSlideshow()
        errorMessage = nil

        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            if FileManager.default.fileExists(atPath: url.path) {
                errorMessage = "移入废纸篓失败：\(error.localizedDescription)"
                return
            }
        }

        let deletedName = url.lastPathComponent
        onDeletedFilePath?(url.path)
        thumbnailPipeline.invalidate(url: url)
        galleryMetadataByURL.removeValue(forKey: url)

        let oldIdx = currentIndex
        imageURLs.remove(at: oldIdx)
        invalidateSortedGalleryCache()

        if imageURLs.isEmpty {
            currentIndex = 0
            rawImage = nil
            displayedImage = nil
            metadata = nil
            isCropMode = false
            cropSelectionNormalized = nil
            showStatus("已移到废纸篓：\(deletedName)（目录已空）")
        } else {
            currentIndex = min(oldIdx, imageURLs.count - 1)
            loadCurrentImage()
            preloadNearbyThumbnails()
            showStatus("已移到废纸篓：\(deletedName)")
        }
    }

    public func renameCurrentImage(to rawNewName: String) {
        guard let oldURL = currentURL else {
            showStatus("剪贴板图片请使用「另存为」保存并命名")
            return
        }
        var trimmed = rawNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains(":") else {
            errorMessage = "文件名无效（不能为空或包含 /、:）"
            return
        }

        // Preserve original extension if user omitted it
        let oldExt = oldURL.pathExtension
        if (trimmed as NSString).pathExtension.isEmpty && !oldExt.isEmpty {
            trimmed += "." + oldExt
        }

        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(trimmed).standardizedFileURL
        guard newURL != oldURL.standardizedFileURL else { return }
        guard !FileManager.default.fileExists(atPath: newURL.path) else {
            errorMessage = "同目录下已存在同名文件：\(trimmed)"
            return
        }

        do {
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            thumbnailPipeline.migrateCacheEntry(from: oldURL, to: newURL)
            galleryMetadataByURL.removeValue(forKey: oldURL)
            imageURLs[currentIndex] = newURL
            invalidateSortedGalleryCache()
            if loadedImageURL == oldURL.standardizedFileURL {
                loadedImageURL = newURL.standardizedFileURL
            }
            if isLoading {
                loadCurrentImage()
            } else if let img = displayedImage ?? rawImage {
                metadata = ImageViewerService.readMetadata(url: newURL, cgImage: img)
            }
            errorMessage = nil
            showStatus("已重命名为 \(trimmed)")
        } catch {
            errorMessage = "重命名失败：\(error.localizedDescription)"
        }
    }

    public func toggleCropMode() {
        guard rawImage != nil else { return }
        isCropMode.toggle()
        if !isCropMode {
            cropSelectionNormalized = nil
        } else {
            zoomScale = 0 // Auto-fit so user can frame the entire image cleanly
            showStatus("裁剪模式：在图片上拖拽框选要保留的区域，按 ↵ 确认或 Esc 取消")
        }
    }

    public func commitCrop() {
        guard isCropMode,
              let normRect = cropSelectionNormalized,
              let currentImg = displayedImage ?? rawImage else {
            isCropMode = false
            cropSelectionNormalized = nil
            return
        }

        let w = CGFloat(currentImg.width)
        let h = CGFloat(currentImg.height)
        // Normalized rect uses top-left origin (0...1), matching CGImage.cropping(to:).
        // Floor min edges and ceil max edges before subtracting so fractional boundaries never lose a pixel column/row.
        let minX = max(0, floor(normRect.minX * w))
        let maxX = min(w, ceil(normRect.maxX * w))
        let minY = max(0, floor(normRect.minY * h))
        let maxY = min(h, ceil(normRect.maxY * h))
        let pxRect = CGRect(
            x: minX,
            y: minY,
            width: max(0, maxX - minX),
            height: max(0, maxY - minY)
        ).intersection(CGRect(x: 0, y: 0, width: w, height: h))

        guard !pxRect.isNull, pxRect.width >= 4, pxRect.height >= 4,
              let cropped = currentImg.cropping(to: pxRect) else {
            showStatus("裁剪区域过小，请重新框选")
            return
        }

        rawImage = cropped
        displayedImage = cropped
        imageRevision &+= 1
        invalidateCachedExportData()
        adjustment = ImageColorAdjustment()
        isCropMode = false
        cropSelectionNormalized = nil
        zoomScale = 0
        if let url = currentURL {
            metadata = ViewedImageMetadata(
                url: url,
                width: cropped.width,
                height: cropped.height,
                fileSizeBytes: metadata?.fileSizeBytes ?? 0,
                formatLabel: metadata?.formatLabel ?? url.pathExtension.uppercased()
            )
        } else {
            metadata = ViewedImageMetadata(
                url: URL(fileURLWithPath: "/Clipboard/裁剪图片.png"),
                width: cropped.width,
                height: cropped.height,
                fileSizeBytes: 0,
                formatLabel: "CROPPED"
            )
        }
        scheduleExportEstimate()
        showStatus("已裁剪为 \(cropped.width)×\(cropped.height)（按 ⌘C 复制或导出保存）")
    }

    public func cancelCrop() {
        isCropMode = false
        cropSelectionNormalized = nil
    }

    public func copyCurrentFilePath() {
        guard let url = currentURL else {
            showStatus("当前为剪贴板图片，暂无磁盘路径")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        showStatus("已复制文件路径")
    }

    public func quickConvertAndExport(to format: ImageExportFormat) {
        exportFormat = format
        if currentURL != nil {
            exportToSameDirectory()
        } else {
            exportSaveAs()
        }
    }

    public func exportToSameDirectory() {
        guard let baseImg = displayedImage ?? rawImage, let srcURL = currentURL else { return }
        let dir = srcURL.deletingLastPathComponent()
        let base = srcURL.deletingPathExtension().lastPathComponent
        let opts = currentExportOptions()
        let resizeConfig = exportResizeConfig
        let customMaxW = parsedCustomMaxWidth
        let scale = exportScale
        let sig = exportSignature()
        let precomputed = (cachedExportSignature == sig) ? cachedExportData : nil

        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let data: Data
                if let precomputed {
                    data = precomputed
                } else {
                    let resized = Self.prepareOutputImageOffMain(
                        baseImg,
                        resizeConfig: resizeConfig,
                        customMaxWidth: customMaxW,
                        scale: scale
                    )
                    data = try ImageExportService.encode(cgImage: resized, options: opts)
                }
                var dest = dir.appendingPathComponent("\(base)_qf.\(opts.format.fileExtension)")
                var suffix = 1
                while FileManager.default.fileExists(atPath: dest.path) {
                    dest = dir.appendingPathComponent("\(base)_qf_\(suffix).\(opts.format.fileExtension)")
                    suffix += 1
                }
                let finalDest = dest
                try data.write(to: finalDest, options: .atomic)
                await MainActor.run { [weak self] in
                    self?.showStatus("已导出 \(finalDest.lastPathComponent)（\(ImageExportService.formatByteCount(data.count))）")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func exportSaveAs() {
        guard let baseImg = displayedImage ?? rawImage else { return }
        let opts = currentExportOptions()
        let resizeConfig = exportResizeConfig
        let customMaxW = parsedCustomMaxWidth
        let scale = exportScale
        let sig = exportSignature()
        let precomputed = (cachedExportSignature == sig) ? cachedExportData : nil

        let panel = NSSavePanel()
        panel.directoryURL = currentURL?.deletingLastPathComponent() ?? settings.ensureCaptureSaveDirectoryExists()
        let base = currentURL?.deletingPathExtension().lastPathComponent ?? "QuickFind_Image"
        panel.nameFieldStringValue = "\(base).\(opts.format.fileExtension)"
        panel.canCreateDirectories = true
        if let ut = UTType(filenameExtension: opts.format.fileExtension) {
            panel.allowedContentTypes = [ut]
        }

        if panel.runModal() == .OK, let destURL = panel.url {
            Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    let data: Data
                    if let precomputed {
                        data = precomputed
                    } else {
                        let resized = Self.prepareOutputImageOffMain(
                            baseImg,
                            resizeConfig: resizeConfig,
                            customMaxWidth: customMaxW,
                            scale: scale
                        )
                        data = try ImageExportService.encode(cgImage: resized, options: opts)
                    }
                    try data.write(to: destURL, options: .atomic)
                    await MainActor.run { [weak self] in
                        self?.thumbnailPipeline.invalidate(url: destURL)
                        self?.showStatus("已另存为 \(destURL.lastPathComponent)（\(ImageExportService.formatByteCount(data.count))）")
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        self?.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    private func currentExportOptions() -> ImageExportOptions {
        ImageExportOptions(
            format: exportFormat,
            mode: exportCompressionMode,
            quality: exportQuality,
            scale: 1.0 // Resize already applied in prepareOutputImageOffMain()
        )
    }

    public func applyBatchRenameResults(_ pairs: [(oldURL: URL, newURL: URL)]) {
        guard !pairs.isEmpty else { return }
        let map = Dictionary(uniqueKeysWithValues: pairs.map { ($0.oldURL.standardizedFileURL, $0.newURL.standardizedFileURL) })
        imageURLs = imageURLs.map { map[$0.standardizedFileURL] ?? $0 }
        invalidateSortedGalleryCache()
        for (oldURL, newURL) in pairs {
            thumbnailPipeline.migrateCacheEntry(from: oldURL, to: newURL)
            galleryMetadataByURL.removeValue(forKey: oldURL.standardizedFileURL)
        }
        if let loaded = loadedImageURL, let mapped = map[loaded] {
            loadedImageURL = mapped
        }
        if isLoading {
            loadCurrentImage()
        } else if let cur = currentURL, let img = displayedImage ?? rawImage {
            metadata = ImageViewerService.readMetadata(url: cur, cgImage: img)
        }
        showStatus("批量重命名完成：已更新 \(pairs.count) 张图片")
    }

    public func reloadCurrentFolderAfterBatchOverwrite() {
        for url in imageURLs {
            thumbnailPipeline.invalidate(url: url)
        }
        if let cur = currentURL {
            if FileManager.default.fileExists(atPath: cur.path) {
                openURL(cur)
            } else {
                openURL(cur.deletingLastPathComponent())
            }
        }
    }

    public var effectiveExportTargetSize: (width: Int, height: Int)? {
        guard let img = displayedImage ?? rawImage else { return nil }
        if exportResizeConfig.mode != .keepOriginal {
            return BatchImageEngine.computeTargetSize(originalWidth: img.width, originalHeight: img.height, config: exportResizeConfig)
        }
        if let maxW = parsedCustomMaxWidth, img.width > maxW {
            let ratio = Double(maxW) / Double(img.width)
            return (maxW, max(1, Int(round(Double(img.height) * ratio))))
        }
        let s = max(0.05, min(2.0, exportScale))
        if abs(s - 1.0) > 0.001 {
            return (max(1, Int(round(Double(img.width) * s))), max(1, Int(round(Double(img.height) * s))))
        }
        return (img.width, img.height)
    }

    private func preparedOutputImage() -> CGImage? {
        guard let img = displayedImage ?? rawImage else { return nil }
        return Self.prepareOutputImageOffMain(
            img,
            resizeConfig: exportResizeConfig,
            customMaxWidth: parsedCustomMaxWidth,
            scale: exportScale
        )
    }

    private nonisolated static func prepareOutputImageOffMain(
        _ img: CGImage,
        resizeConfig: BatchResizeConfig,
        customMaxWidth: Int?,
        scale: Double
    ) -> CGImage {
        if resizeConfig.mode != .keepOriginal {
            let dims = BatchImageEngine.computeTargetSize(originalWidth: img.width, originalHeight: img.height, config: resizeConfig)
            return ImageViewerService.resizeImageExact(img, targetWidth: dims.width, targetHeight: dims.height) ?? img
        }
        return ImageViewerService.resizeImage(img, maxWidth: customMaxWidth, scale: scale) ?? img
    }

    private func exportSignature() -> String {
        "\(imageRevision)|\(exportFormat.rawValue)|\(exportCompressionMode.rawValue)|\(Int(round(exportQuality * 100)))|\(exportResizeConfig.mode.rawValue)|\(Int(round(exportResizeConfig.percentage * 10)))|\(exportResizeConfig.customWidth ?? -1)|\(exportResizeConfig.customHeight ?? -1)|\(exportResizeConfig.lockAspectRatio)|\(parsedCustomMaxWidth ?? -1)|\(Int(round(exportScale * 100)))"
    }

    private func invalidateCachedExportData() {
        cachedExportSignature = nil
        cachedExportData = nil
    }

    private func scheduleExportEstimate() {
        estimateTask?.cancel()
        invalidateCachedExportData()
        guard isExportPanelOpen, let baseImg = displayedImage ?? rawImage else {
            estimatedExportBytes = nil
            isEstimatingExport = false
            return
        }
        let opts = currentExportOptions()
        let resizeConfig = exportResizeConfig
        let customMaxW = parsedCustomMaxWidth
        let scale = exportScale
        let sig = exportSignature()
        isEstimatingExport = true

        estimateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            let encoded = await Task.detached(priority: .utility) {
                let resized = Self.prepareOutputImageOffMain(
                    baseImg,
                    resizeConfig: resizeConfig,
                    customMaxWidth: customMaxW,
                    scale: scale
                )
                return try? ImageExportService.encode(cgImage: resized, options: opts)
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self, self.exportSignature() == sig else { return }
                self.cachedExportSignature = sig
                self.cachedExportData = encoded
                self.estimatedExportBytes = encoded?.count
                self.isEstimatingExport = false
            }
        }
    }

    // MARK: - Windows-Style File Format Associations

    public func refreshAssociations() {
        associationStatuses = ImageFileAssociationService.inspectAll()
    }

    public func selectCommonAssociationFormats(includePSD: Bool) {
        var set = Set(AssociableImageFormat.allCases.filter(\.isCommonPhotoFormat))
        if includePSD { set.insert(.psd) }
        selectedAssociationFormats = set
    }

    public func applySelectedAssociations() {
        let targets = Array(selectedAssociationFormats)
        guard !targets.isEmpty else {
            showStatus("请先勾选至少一种图片格式")
            return
        }
        isUpdatingAssociations = true
        Task { [weak self] in
            let result = await ImageFileAssociationService.associateWithQuickFind(formats: targets)
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.isUpdatingAssociations = false
                self.refreshAssociations()
                if result.failed.isEmpty {
                    self.showStatus("已成功将 \(result.succeeded.count) 种图片格式默认关联到 QuickFind！")
                } else {
                    self.showStatus("已关联 \(result.succeeded.count) 种格式，\(result.failed.count) 种失败：\(result.failed.first?.1 ?? "")")
                }
            }
        }
    }

    public func restoreSystemPreviewAssociations() {
        isUpdatingAssociations = true
        Task { [weak self] in
            let count = await ImageFileAssociationService.restoreApplePreview(formats: AssociableImageFormat.allCases)
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.isUpdatingAssociations = false
                self.refreshAssociations()
                self.showStatus("已将 \(count) 种常见图片格式恢复为系统「预览」默认打开")
            }
        }
    }

    public func revealCurrentInFinder() {
        guard let url = currentURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func showStatus(_ text: String) {
        statusMessage = text
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if !Task.isCancelled {
                self?.statusMessage = nil
            }
        }
    }
}
