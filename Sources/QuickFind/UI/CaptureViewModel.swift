import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

@MainActor
public final class CaptureViewModel: ObservableObject {
    @Published public var currentImage: CGImage?
    @Published public var currentTitle: String = "未加载截图"
    @Published public var history: [CaptureHistoryItem] = []
    @Published public var selectedHistoryID: UUID?

    // Annotation State
    @Published public var selectedTool: AnnotationTool = .brush
    @Published public var selectedColor: RGBA = .red
    @Published public var lineWidth: CGFloat = 4.5
    @Published public var annotations: [AnnotationItem] = []
    @Published public var redoStack: [AnnotationItem] = []

    // Title / Text Tool State
    @Published public var pendingText: String = ""
    @Published public var textFontSize: CGFloat = 24
    @Published public var textIsBannerTitle: Bool = false
    @Published public var textHasBackground: Bool = true

    // Watermark State
    @Published public var watermark: WatermarkConfig {
        didSet {
            settings.captureWatermarkText = watermark.text
            scheduleSizeEstimate()
        }
    }

    // Export & Compression State
    @Published public var exportFormat: ImageExportFormat {
        didSet {
            settings.captureDefaultFormat = exportFormat.rawValue
            scheduleSizeEstimate()
        }
    }
    @Published public var compressionMode: ImageCompressionMode {
        didSet {
            settings.captureCompressionEnabled = (compressionMode == .compressed)
            scheduleSizeEstimate()
        }
    }
    @Published public var compressionQuality: Double {
        didSet {
            settings.captureCompressionQuality = compressionQuality
            scheduleSizeEstimate()
        }
    }
    @Published public var compressionScale: Double {
        didSet {
            settings.captureCompressionScale = compressionScale
            scheduleSizeEstimate()
        }
    }
    public var hideMainWindowOnCapture: Bool {
        get { settings.captureHideMainWindow }
        set {
            guard settings.captureHideMainWindow != newValue else { return }
            objectWillChange.send()
            settings.captureHideMainWindow = newValue
        }
    }

    // Live Feedback & Size Estimates
    @Published public private(set) var originalByteEstimate: Int?
    @Published public private(set) var outputByteEstimate: Int?
    @Published public private(set) var isEstimatingSize: Bool = false
    @Published public var statusMessage: String?
    @Published public var errorMessage: String?
    @Published public var lastSavedURL: URL?

    public let settings: AppSettings
    public var onHideMainWindowForCapture: (() -> Void)?
    public var onShowCaptureTab: (() -> Void)?
    public var excludedWindowNumbersProvider: (() -> [Int])?

    private let overlayController = RegionSelectionOverlayController()
    private let countdownHUD = CaptureCountdownHUD()
    private var sizeEstimateTask: Task<Void, Never>?
    private var statusToastTask: Task<Void, Never>?

    public init(settings: AppSettings? = nil) {
        let s = settings ?? AppSettings.shared
        self.settings = s
        self.exportFormat = ImageExportFormat(rawValue: s.captureDefaultFormat) ?? .png
        self.compressionMode = s.captureCompressionEnabled ? .compressed : .original
        self.compressionQuality = s.captureCompressionQuality
        self.compressionScale = s.captureCompressionScale
        self.watermark = WatermarkConfig(
            enabled: false,
            text: s.captureWatermarkText.isEmpty ? "QuickFind" : s.captureWatermarkText,
            opacity: 0.42,
            fontSize: 22,
            color: .white,
            layout: .bottomRight
        )
    }

    public var currentExportOptions: ImageExportOptions {
        ImageExportOptions(
            format: exportFormat,
            mode: compressionMode,
            quality: compressionQuality,
            scale: compressionScale
        )
    }

    public var canUndo: Bool { !annotations.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var webpAvailable: Bool {
        ImageExportService.isWebPEncodingAvailable()
    }

    // MARK: - Capture Flows

    public func startRegionCapture(delaySeconds: Int = 0) {
        errorMessage = nil
        let shouldHide = hideMainWindowOnCapture
        if shouldHide {
            onHideMainWindowForCapture?()
        }

        let performFreezeAndSelect: @MainActor () -> Void = { [weak self] in
            guard let self = self else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let excluded = shouldHide ? (self.excludedWindowNumbersProvider?() ?? []) : []
                // Grab freeze-frame snapshots FIRST so menus/popovers/hover tooltips stay frozen!
                let freezeFrames: [CGDirectDisplayID: CGImage]?
                do {
                    freezeFrames = try await ScreenCaptureService.captureAllDisplayFreezeFrames(excludingWindowNumbers: excluded)
                } catch {
                    self.errorMessage = error.localizedDescription
                    self.onShowCaptureTab?()
                    return
                }

                self.overlayController.beginSelection(
                    hint: "拖拽框选局部截图区域（画面已定格）",
                    freezeFrames: freezeFrames
                ) { [weak self] region in
                    guard let self = self else { return }
                    guard let region = region else {
                        self.onShowCaptureTab?()
                        return
                    }
                    if let frozen = freezeFrames?[region.displayID],
                       let cropped = ScreenCaptureService.cropFreezeFrame(frozen, region: region) {
                        self.acceptCapturedImage(cropped, title: "局部截图")
                        return
                    }
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        do {
                            let img = try await ScreenCaptureService.captureRegion(region, excludingWindowNumbers: excluded)
                            self.acceptCapturedImage(img, title: "局部截图")
                        } catch {
                            self.errorMessage = error.localizedDescription
                            self.onShowCaptureTab?()
                        }
                    }
                }
            }
        }

        if delaySeconds > 0 {
            countdownHUD.runCountdown(seconds: delaySeconds, completion: performFreezeAndSelect)
        } else {
            let waitSec: Double = shouldHide ? 0.14 : 0.02
            DispatchQueue.main.asyncAfter(deadline: .now() + waitSec) {
                performFreezeAndSelect()
            }
        }
    }

    public func startFullscreenCapture(delaySeconds: Int = 0) {
        errorMessage = nil
        let shouldHide = hideMainWindowOnCapture
        if shouldHide {
            onHideMainWindowForCapture?()
        }

        let performCapture: @MainActor () -> Void = { [weak self] in
            guard let self = self else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                do {
                    let excluded = shouldHide ? (self.excludedWindowNumbersProvider?() ?? []) : []
                    let img = try await ScreenCaptureService.captureFullscreen(excludingWindowNumbers: excluded)
                    self.acceptCapturedImage(img, title: "全屏截图")
                } catch {
                    self.errorMessage = error.localizedDescription
                    self.onShowCaptureTab?()
                }
            }
        }

        if delaySeconds > 0 {
            countdownHUD.runCountdown(seconds: delaySeconds, completion: performCapture)
        } else {
            let waitSec: Double = shouldHide ? 0.16 : 0.02
            DispatchQueue.main.asyncAfter(deadline: .now() + waitSec) {
                performCapture()
            }
        }
    }

    public func pasteFromClipboard() {
        errorMessage = nil
        guard let cg = ImageExportService.readImageFromClipboard() else {
            showStatus("剪贴板中当前没有图片")
            return
        }
        loadNewImage(cg, title: "剪贴板图片", autoCopy: false, autoSave: false)
        showStatus("已从剪贴板导入图片 (\(cg.width)×\(cg.height))")
    }

    public func openImageFromDisk() {
        errorMessage = nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "打开图片"
        if panel.runModal() == .OK, let url = panel.url {
            guard let nsImage = NSImage(contentsOf: url) else {
                errorMessage = "无法读取该图片文件"
                return
            }
            var rect = CGRect(origin: .zero, size: nsImage.size)
            guard let cg = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
                errorMessage = "无法解码该图片"
                return
            }
            loadNewImage(cg, title: url.lastPathComponent, autoCopy: false, autoSave: false)
            showStatus("已加载 \(url.lastPathComponent)")
        }
    }

    private func acceptCapturedImage(_ cgImage: CGImage, title: String) {
        loadNewImage(
            cgImage,
            title: title,
            autoCopy: settings.captureAutoCopyToClipboard,
            autoSave: settings.captureAutoSaveToFolder
        )
        onShowCaptureTab?()
    }

    public func loadImageForAnnotation(_ cgImage: CGImage, title: String) {
        loadNewImage(cgImage, title: title, autoCopy: false, autoSave: false)
    }

    private func loadNewImage(_ cgImage: CGImage, title: String, autoCopy: Bool, autoSave: Bool) {
        persistCurrentAnnotationsToHistory()
        let item = CaptureHistoryItem(baseImage: cgImage, title: title)
        history.insert(item, at: 0)
        if history.count > 16 {
            history = Array(history.prefix(16))
        }
        selectedHistoryID = item.id
        currentImage = cgImage
        currentTitle = title
        annotations = []
        redoStack = []
        lastSavedURL = nil
        errorMessage = nil

        if autoCopy {
            ImageExportService.copyToClipboard(cgImage: cgImage)
        }

        if autoSave {
            saveToDefaultFolder(silentToast: true)
            showStatus(autoCopy ? "截图已自动复制到剪贴板并保存到默认目录" : "截图已自动保存到默认目录")
        } else if autoCopy {
            showStatus("截图完成，已自动复制到剪贴板（可直接 ⌘V 粘贴或在此标注）")
        }

        scheduleSizeEstimate()
    }

    private func persistCurrentAnnotationsToHistory() {
        guard let curID = selectedHistoryID,
              let idx = history.firstIndex(where: { $0.id == curID }) else { return }
        history[idx].annotations = annotations
        history[idx].redoStack = redoStack
        history[idx].savedURL = lastSavedURL
    }

    public func selectHistoryItem(_ item: CaptureHistoryItem) {
        guard selectedHistoryID != item.id else { return }
        persistCurrentAnnotationsToHistory()
        selectedHistoryID = item.id
        currentImage = item.baseImage
        currentTitle = item.title
        if let fresh = history.first(where: { $0.id == item.id }) {
            annotations = fresh.annotations
            redoStack = fresh.redoStack
            lastSavedURL = fresh.savedURL
        } else {
            annotations = item.annotations
            redoStack = item.redoStack
            lastSavedURL = item.savedURL
        }
        errorMessage = nil
        scheduleSizeEstimate()
    }

    // MARK: - Annotation Mutations

    public func addAnnotation(_ item: AnnotationItem) {
        annotations.append(item)
        redoStack.removeAll()
        scheduleSizeEstimate()
    }

    public func addQuickBannerTitle(atTop: Bool) {
        let trimmed = pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, currentImage != nil else { return }
        let y: CGFloat = atTop ? 0.09 : 0.91
        let item = AnnotationItem.text(
            id: UUID(),
            origin: CGPoint(x: 0.5, y: y),
            text: trimmed,
            color: selectedColor,
            fontSize: max(22, textFontSize),
            isBannerTitle: true,
            hasBackground: textHasBackground
        )
        addAnnotation(item)
        pendingText = ""
        showStatus("已添加标题标注")
    }

    public func placeTextAnnotation(at normalizedPoint: CGPoint) {
        let trimmed = pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showStatus("请先在上方输入框输入标题/文字内容，再点击画面放置")
            return
        }
        let item = AnnotationItem.text(
            id: UUID(),
            origin: normalizedPoint,
            text: trimmed,
            color: selectedColor,
            fontSize: textFontSize,
            isBannerTitle: textIsBannerTitle,
            hasBackground: textHasBackground
        )
        addAnnotation(item)
        pendingText = ""
        showStatus("已放置文字标注")
    }

    public func undo() {
        guard let last = annotations.popLast() else { return }
        redoStack.append(last)
        scheduleSizeEstimate()
    }

    public func redo() {
        guard let item = redoStack.popLast() else { return }
        annotations.append(item)
        scheduleSizeEstimate()
    }

    public func clearAnnotations() {
        guard !annotations.isEmpty else { return }
        annotations.removeAll()
        redoStack.removeAll()
        scheduleSizeEstimate()
        showStatus("已清空全部标注")
    }

    // MARK: - Copy / Save / Save As

    public func copyRenderedToClipboard() {
        guard let base = currentImage else { return }
        let scale = currentExportOptions.effectiveScale
        guard let rendered = ImageExportService.renderAnnotatedImage(
            base: base,
            annotations: annotations,
            watermark: watermark,
            scale: scale
        ) else {
            errorMessage = "渲染图像失败"
            return
        }
        ImageExportService.copyToClipboard(cgImage: rendered)
        showStatus("已复制标注后图片到剪贴板 (\(rendered.width)×\(rendered.height))")
    }

    public func saveToDefaultFolder(silentToast: Bool = false) {
        guard let base = currentImage else { return }
        let options = currentExportOptions
        let dir = settings.ensureCaptureSaveDirectoryExists()

        do {
            guard let rendered = ImageExportService.renderAnnotatedImage(
                base: base,
                annotations: annotations,
                watermark: watermark,
                scale: options.effectiveScale
            ) else {
                throw ImageExportError.renderFailed
            }
            let data = try ImageExportService.encode(cgImage: rendered, options: options)
            let saved = try ImageExportService.save(data: data, toDirectory: dir, prefix: "QuickFind", ext: options.format.fileExtension)
            lastSavedURL = saved
            if let selID = selectedHistoryID, let idx = history.firstIndex(where: { $0.id == selID }) {
                history[idx].savedURL = saved
            }
            if !silentToast {
                showStatus("已保存 \(saved.lastPathComponent)（\(ImageExportService.formatByteCount(data.count))）")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func saveAs() {
        guard let base = currentImage else { return }
        let options = currentExportOptions

        let panel = NSSavePanel()
        panel.directoryURL = settings.ensureCaptureSaveDirectoryExists()
        panel.nameFieldStringValue = ImageExportService.makeTimestampFilename(prefix: "QuickFind", ext: options.format.fileExtension)
        panel.canCreateDirectories = true
        if let utType = UTType(filenameExtension: options.format.fileExtension) {
            panel.allowedContentTypes = [utType]
        }

        if panel.runModal() == .OK, let destURL = panel.url {
            do {
                guard let rendered = ImageExportService.renderAnnotatedImage(
                    base: base,
                    annotations: annotations,
                    watermark: watermark,
                    scale: options.effectiveScale
                ) else {
                    throw ImageExportError.renderFailed
                }
                let data = try ImageExportService.encode(cgImage: rendered, options: options)
                try data.write(to: destURL, options: .atomic)
                lastSavedURL = destURL
                showStatus("已另存为 \(destURL.lastPathComponent)（\(ImageExportService.formatByteCount(data.count))）")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func chooseDefaultSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.ensureCaptureSaveDirectoryExists()
        panel.prompt = "设为默认保存目录"

        if panel.runModal() == .OK, let url = panel.url {
            settings.captureSaveDirectory = url.path
            showStatus("默认保存目录已更新：\(url.path)")
        }
    }

    public func revealLastSavedInFinder() {
        if let url = lastSavedURL, FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let dir = settings.ensureCaptureSaveDirectoryExists()
            NSWorkspace.shared.open(dir)
        }
    }

    // MARK: - Live Debounced Size Estimation

    private func scheduleSizeEstimate() {
        sizeEstimateTask?.cancel()
        guard let base = currentImage else {
            originalByteEstimate = nil
            outputByteEstimate = nil
            isEstimatingSize = false
            return
        }

        let ann = annotations
        let wm = watermark
        let opts = currentExportOptions
        isEstimatingSize = true

        sizeEstimateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }

            let result: (Int?, Int?) = await Task.detached(priority: .utility) {
                let origPNG = try? ImageExportService.encode(
                    cgImage: base,
                    options: ImageExportOptions(format: .png, mode: .original)
                )
                guard let rendered = ImageExportService.renderAnnotatedImage(
                    base: base,
                    annotations: ann,
                    watermark: wm,
                    scale: opts.effectiveScale
                ) else {
                    return (origPNG?.count, nil)
                }
                let outData = try? ImageExportService.encode(cgImage: rendered, options: opts)
                return (origPNG?.count, outData?.count)
            }.value

            guard !Task.isCancelled, let self = self else { return }
            self.originalByteEstimate = result.0
            self.outputByteEstimate = result.1
            self.isEstimatingSize = false
        }
    }

    public func showStatus(_ text: String) {
        statusMessage = text
        statusToastTask?.cancel()
        statusToastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                self?.statusMessage = nil
            }
        }
    }
}
