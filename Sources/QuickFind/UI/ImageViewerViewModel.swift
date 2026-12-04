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

    private var loadGeneration: UInt64 = 0
    private var adjustTask: Task<Void, Never>?
    private var estimateTask: Task<Void, Never>?
    private var slideshowTimer: Timer?
    private var toastTask: Task<Void, Never>?
    private var thumbTask: Task<Void, Never>?

    public init(settings: AppSettings? = nil) {
        let s = settings ?? AppSettings.shared
        self.settings = s
        self.backgroundHex = s.viewerBackgroundHex
        self.useCheckerboard = s.viewerUseCheckerboard
        self.slideshowIntervalSeconds = s.viewerSlideshowSeconds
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

        loadCurrentImage()
        preloadNearbyThumbnails()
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
                self.metadata = ImageViewerService.readMetadata(url: url, cgImage: cg)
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

        thumbTask = Task { [weak self] in
            for url in slice {
                guard !Task.isCancelled else { return }
                let alreadyCached = await MainActor.run { self?.thumbnails[url] != nil }
                if alreadyCached { continue }
                if let thumb = await ImageViewerService.loadCGImage(from: url, maxPixelSize: 160) {
                    guard !Task.isCancelled else { return }
                    await MainActor.run { [weak self] in
                        guard let self = self else { return }
                        self.thumbnails[url] = thumb
                        if self.thumbnails.count > 64 {
                            self.thumbnails.removeAll(keepingCapacity: true)
                            self.thumbnails[url] = thumb
                        }
                    }
                }
            }
        }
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

    private func preparedOutputImage() -> CGImage? {
        guard let img = displayedImage ?? rawImage else { return nil }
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
