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
    @Published public private(set) var thumbnails: [URL: CGImage] = [:]
    @Published public private(set) var galleryMetadataByURL: [URL: ImageGalleryListMetadata] = [:]

    // Expandable Thumbnail Gallery & Detailed List State
    @Published public var isThumbnailGalleryExpanded: Bool = false {
        didSet {
            if isThumbnailGalleryExpanded {
                stopSlideshow()
                if thumbnailDisplayMode == .list || gallerySortField != .name {
                    preloadAllGalleryMetadataIfNeeded()
                }
            }
        }
    }
    @Published public var thumbnailDisplayMode: ImageThumbnailDisplayMode {
        didSet {
            settings.viewerThumbnailDisplayMode = thumbnailDisplayMode.rawValue
            if thumbnailDisplayMode == .list {
                preloadAllGalleryMetadataIfNeeded()
            }
        }
    }
    @Published public var gallerySortField: ImageGallerySortField = .name {
        didSet {
            if gallerySortField != .name {
                preloadAllGalleryMetadataIfNeeded()
            }
        }
    }
    @Published public var gallerySortAscending: Bool = true
    @Published public var galleryFilterText: String = ""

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
    public var onSendToAnnotationStudio: ((CGImage, String) -> Void)?
    public var onStartRegionCapture: (() -> Void)?
    public var onDeletedFilePath: ((String) -> Void)?

    private var loadGeneration: UInt64 = 0
    private var loadedImageURL: URL?
    private var adjustTask: Task<Void, Never>?
    private var estimateTask: Task<Void, Never>?
    private var slideshowTimer: Timer?
    private var toastTask: Task<Void, Never>?
    private var thumbTask: Task<Void, Never>?
    private var metadataBatchTask: Task<Void, Never>?
    private var thumbnailAccessOrder: [URL] = []
    private var thumbnailPixelResolutions: [URL: Int] = [:]
    private var inFlightThumbnailKeys: Set<String> = []
    private var activeThumbnailLoads: Int = 0
    private var pendingThumbnailQueue: [(url: URL, pixelSize: Int)] = []
    private let maxThumbnailCacheCount: Int = 360
    private let maxConcurrentThumbnailLoads: Int = 4
    private var folderGeneration: UInt64 = 0

    public init(settings: AppSettings? = nil) {
        let s = settings ?? AppSettings.shared
        self.settings = s
        self.backgroundHex = s.viewerBackgroundHex
        self.useCheckerboard = s.viewerUseCheckerboard
        self.slideshowIntervalSeconds = s.viewerSlideshowSeconds
        self.thumbnailDisplayMode = ImageThumbnailDisplayMode(rawValue: s.viewerThumbnailDisplayMode) ?? .medium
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
        pendingThumbnailQueue.removeAll(keepingCapacity: true)
        inFlightThumbnailKeys.removeAll(keepingCapacity: true)
        galleryFilterText = ""
        if imageURLs.count <= 1 {
            isThumbnailGalleryExpanded = false
        }

        loadCurrentImage()
        preloadNearbyThumbnails()
        if isThumbnailGalleryExpanded && (thumbnailDisplayMode == .list || gallerySortField != .name) {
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
        isLoading = true
        zoomScale = 0
        isCropMode = false
        cropSelectionNormalized = nil
        adjustment = ImageColorAdjustment()
        errorMessage = nil

        Task { [weak self] in
            let decoded = await ImageViewerService.loadCGImage(from: url)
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
                self.rawImage = cg
                self.displayedImage = cg
                self.loadedImageURL = url.standardizedFileURL
                self.metadata = ImageViewerService.readMetadata(url: url, cgImage: cg)
                if self.exportResizeConfig.mode == .customPixels {
                    self.exportResizeConfig.customWidth = cg.width
                    self.exportResizeConfig.customHeight = cg.height
                }
                self.scheduleExportEstimate()
            }
        }
    }

    private func preloadNearbyThumbnails() {
        thumbTask?.cancel()
        let urls = imageURLs
        let center = currentIndex
        guard !urls.isEmpty else { return }

        let start = max(0, center - 12)
        let end = min(urls.count - 1, center + 16)
        let slice = Array(urls[start...end])
        let targetPx = isThumbnailGalleryExpanded ? thumbnailDisplayMode.thumbnailDecodeMaxPx : 180

        for url in slice {
            requestThumbnailIfNeeded(for: url, targetPixelSize: targetPx)
        }
    }

    /// Lazy LRU thumbnail loader safe for folders with hundreds/thousands of images.
    /// Automatically upgrades resolution when switching from Small -> Medium -> Large!
    public func requestThumbnailIfNeeded(for url: URL, targetPixelSize: Int) {
        let clampedPx = max(96, min(512, targetPixelSize))
        if thumbnails[url] != nil, (thumbnailPixelResolutions[url] ?? 0) >= clampedPx {
            touchThumbnailLRU(url)
            return
        }
        let reqKey = "\(url.path)#\(clampedPx)"
        guard !inFlightThumbnailKeys.contains(reqKey) else { return }
        inFlightThumbnailKeys.insert(reqKey)
        pendingThumbnailQueue.append((url, clampedPx))
        drainThumbnailQueue()
    }

    private func drainThumbnailQueue() {
        while activeThumbnailLoads < maxConcurrentThumbnailLoads, !pendingThumbnailQueue.isEmpty {
            let next = pendingThumbnailQueue.removeFirst()
            let gen = folderGeneration
            activeThumbnailLoads += 1
            let reqKey = "\(next.url.path)#\(next.pixelSize)"

            Task { [weak self] in
                let thumb = await ImageViewerService.loadCGImage(from: next.url, maxPixelSize: next.pixelSize)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.activeThumbnailLoads = max(0, self.activeThumbnailLoads - 1)
                    self.inFlightThumbnailKeys.remove(reqKey)
                    if self.folderGeneration == gen, let thumb {
                        let existingRes = self.thumbnailPixelResolutions[next.url] ?? 0
                        if self.thumbnails[next.url] == nil || next.pixelSize >= existingRes {
                            self.thumbnails[next.url] = thumb
                            self.thumbnailPixelResolutions[next.url] = next.pixelSize
                            self.touchThumbnailLRU(next.url)
                            self.evictThumbnailsIfNeeded()
                        }
                    }
                    self.drainThumbnailQueue()
                }
            }
        }
    }

    private func touchThumbnailLRU(_ url: URL) {
        if let existing = thumbnailAccessOrder.firstIndex(of: url) {
            thumbnailAccessOrder.remove(at: existing)
        }
        thumbnailAccessOrder.append(url)
    }

    private func evictThumbnailsIfNeeded() {
        while thumbnails.count > maxThumbnailCacheCount, !thumbnailAccessOrder.isEmpty {
            let oldest = thumbnailAccessOrder.removeFirst()
            thumbnails.removeValue(forKey: oldest)
            thumbnailPixelResolutions.removeValue(forKey: oldest)
        }
    }

    // MARK: - Expanded Gallery Metadata, Sorting, Filtering & Actions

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
        Task.detached(priority: .utility) { [weak self] in
            let meta = ImageViewerService.readGalleryItemMetadata(url: url, includeDimensions: true)
            await MainActor.run { [weak self] in
                guard let self = self, self.folderGeneration == gen else { return }
                self.galleryMetadataByURL[url] = meta
            }
        }
    }

    public func preloadAllGalleryMetadataIfNeeded() {
        let urls = imageURLs
        guard !urls.isEmpty else { return }
        let missing = urls.filter { galleryMetadataByURL[$0] == nil }
        guard !missing.isEmpty else { return }
        metadataBatchTask?.cancel()
        let gen = folderGeneration

        metadataBatchTask = Task { [weak self] in
            var batch: [URL: ImageGalleryListMetadata] = [:]
            batch.reserveCapacity(32)
            for (i, url) in missing.enumerated() {
                if Task.isCancelled { return }
                let meta = await Task.detached(priority: .utility) {
                    ImageViewerService.readGalleryItemMetadata(url: url, includeDimensions: true)
                }.value
                if Task.isCancelled { return }
                batch[url] = meta
                if batch.count >= 24 || i == missing.count - 1 {
                    let flush = batch
                    batch.removeAll(keepingCapacity: true)
                    await MainActor.run { [weak self] in
                        guard let self = self, self.folderGeneration == gen else { return }
                        for (k, v) in flush {
                            self.galleryMetadataByURL[k] = v
                        }
                    }
                }
            }
        }
    }

    public func filteredAndSortedGalleryEntries() -> [(index: Int, url: URL)] {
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
        thumbnails.removeValue(forKey: url)
        thumbnailPixelResolutions.removeValue(forKey: url)
        galleryMetadataByURL.removeValue(forKey: url)
        imageURLs.remove(at: index)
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
                self?.displayedImage = rendered
                self?.scheduleExportEstimate()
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
        imageURLs = []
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
        thumbnails.removeValue(forKey: url)
        thumbnailPixelResolutions.removeValue(forKey: url)
        galleryMetadataByURL.removeValue(forKey: url)

        let oldIdx = currentIndex
        imageURLs.remove(at: oldIdx)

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
            if let oldThumb = thumbnails.removeValue(forKey: oldURL) {
                thumbnails[newURL] = oldThumb
            }
            if let oldRes = thumbnailPixelResolutions.removeValue(forKey: oldURL) {
                thumbnailPixelResolutions[newURL] = oldRes
            }
            galleryMetadataByURL.removeValue(forKey: oldURL)
            imageURLs[currentIndex] = newURL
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
        guard let img = preparedOutputImage(), let srcURL = currentURL else { return }
        let dir = srcURL.deletingLastPathComponent()
        let base = srcURL.deletingPathExtension().lastPathComponent
        let opts = currentExportOptions()

        Task { [weak self] in
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try ImageExportService.encode(cgImage: img, options: opts)
                }.value
                var dest = dir.appendingPathComponent("\(base)_qf.\(opts.format.fileExtension)")
                var suffix = 1
                while FileManager.default.fileExists(atPath: dest.path) {
                    dest = dir.appendingPathComponent("\(base)_qf_\(suffix).\(opts.format.fileExtension)")
                    suffix += 1
                }
                try data.write(to: dest, options: .atomic)
                await MainActor.run { [weak self] in
                    self?.showStatus("已导出 \(dest.lastPathComponent)（\(ImageExportService.formatByteCount(data.count))）")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func exportSaveAs() {
        guard let img = preparedOutputImage() else { return }
        let opts = currentExportOptions()
        let panel = NSSavePanel()
        panel.directoryURL = currentURL?.deletingLastPathComponent() ?? settings.ensureCaptureSaveDirectoryExists()
        let base = currentURL?.deletingPathExtension().lastPathComponent ?? "QuickFind_Image"
        panel.nameFieldStringValue = "\(base).\(opts.format.fileExtension)"
        panel.canCreateDirectories = true
        if let ut = UTType(filenameExtension: opts.format.fileExtension) {
            panel.allowedContentTypes = [ut]
        }

        if panel.runModal() == .OK, let destURL = panel.url {
            Task { [weak self] in
                do {
                    let data = try await Task.detached(priority: .userInitiated) {
                        try ImageExportService.encode(cgImage: img, options: opts)
                    }.value
                    try data.write(to: destURL, options: .atomic)
                    await MainActor.run { [weak self] in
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
            scale: 1.0 // Resize already applied in preparedOutputImage()
        )
    }

    public func applyBatchRenameResults(_ pairs: [(oldURL: URL, newURL: URL)]) {
        guard !pairs.isEmpty else { return }
        let map = Dictionary(uniqueKeysWithValues: pairs.map { ($0.oldURL.standardizedFileURL, $0.newURL.standardizedFileURL) })
        imageURLs = imageURLs.map { map[$0.standardizedFileURL] ?? $0 }
        for (oldURL, newURL) in pairs {
            if let thumb = thumbnails.removeValue(forKey: oldURL.standardizedFileURL) {
                thumbnails[newURL.standardizedFileURL] = thumb
            }
            if let res = thumbnailPixelResolutions.removeValue(forKey: oldURL.standardizedFileURL) {
                thumbnailPixelResolutions[newURL.standardizedFileURL] = res
            }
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
        if exportResizeConfig.mode != .keepOriginal {
            let dims = BatchImageEngine.computeTargetSize(originalWidth: img.width, originalHeight: img.height, config: exportResizeConfig)
            return ImageViewerService.resizeImageExact(img, targetWidth: dims.width, targetHeight: dims.height) ?? img
        }
        return ImageViewerService.resizeImage(img, maxWidth: parsedCustomMaxWidth, scale: exportScale) ?? img
    }

    private func scheduleExportEstimate() {
        estimateTask?.cancel()
        guard let img = preparedOutputImage() else {
            estimatedExportBytes = nil
            isEstimatingExport = false
            return
        }
        let opts = currentExportOptions()
        isEstimatingExport = true

        estimateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            let size = await Task.detached(priority: .utility) {
                (try? ImageExportService.encode(cgImage: img, options: opts))?.count
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                self?.estimatedExportBytes = size
                self?.isEstimatingExport = false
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
