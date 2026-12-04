import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

@MainActor
public final class RecorderViewModel: ObservableObject {
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var recordingElapsedSeconds: Int = 0
    @Published public private(set) var recordingResolutionText: String = ""

    // Settings synced with AppSettings
    @Published public var fps: Int {
        didSet { settings.recordingFPS = fps }
    }
    @Published public var captureSystemAudio: Bool {
        didSet { settings.recordingCaptureSystemAudio = captureSystemAudio }
    }
    @Published public var captureMicrophone: Bool {
        didSet { settings.recordingCaptureMicrophone = captureMicrophone }
    }
    @Published public var exportPreset: VideoExportPreset {
        didSet { settings.recordingExportPreset = exportPreset.rawValue }
    }

    // Video Editor / Trim State
    @Published public private(set) var loadedVideoURL: URL?
    @Published public private(set) var metadata: VideoMetadata?
    @Published public private(set) var thumbnails: [CGImage] = []
    @Published public var trimStart: Double = 0
    @Published public var trimEnd: Double = 0
    @Published public var player: AVPlayer?

    // Export State
    @Published public private(set) var isExporting: Bool = false
    @Published public private(set) var exportProgress: Double = 0
    @Published public private(set) var lastExportedURL: URL?
    @Published public private(set) var lastExportedSizeBytes: Int64?
    @Published public private(set) var recentRecordings: [URL] = []

    @Published public var statusMessage: String?
    @Published public var errorMessage: String?

    public let settings: AppSettings
    public var onHideMainWindowForRecording: (() -> Void)?
    public var onShowRecorderTab: (() -> Void)?
    public var onRecordingStateChanged: ((Bool) -> Void)?
    public var excludedWindowNumbersProvider: (() -> [Int])?

    private let engine = ScreenRecorderEngine()
    private let overlayController = RegionSelectionOverlayController()
    private let hudController = RecordingHUDController()
    private var elapsedTimer: Timer?
    private var toastTask: Task<Void, Never>?

    public init(settings: AppSettings? = nil) {
        let s = settings ?? AppSettings.shared
        self.settings = s
        self.fps = s.recordingFPS
        self.captureSystemAudio = s.recordingCaptureSystemAudio
        self.captureMicrophone = s.recordingCaptureMicrophone
        self.exportPreset = VideoExportPreset(rawValue: s.recordingExportPreset) ?? .balanced

        engine.onError = { [weak self] err in
            Task { @MainActor [weak self] in
                self?.errorMessage = err.localizedDescription
                self?.cleanupRecordingUI()
            }
        }
    }

    public var formattedElapsed: String {
        let mins = recordingElapsedSeconds / 60
        let secs = recordingElapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public var trimmedDuration: Double {
        max(0, trimEnd - trimStart)
    }

    public var isTrimmed: Bool {
        guard let meta = metadata else { return false }
        return trimStart > 0.05 || (meta.durationSeconds - trimEnd) > 0.05
    }

    // MARK: - Recording Controls

    public func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startFullscreenRecording()
        }
    }

    public func startFullscreenRecording() {
        guard !isRecording else { return }
        errorMessage = nil
        onHideMainWindowForRecording?()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            self?.beginRecording(region: nil)
        }
    }

    public func startRegionRecording() {
        guard !isRecording else { return }
        errorMessage = nil
        onHideMainWindowForRecording?()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            guard let self = self else { return }
            self.overlayController.beginSelection(hint: "拖拽框选录屏区域（松开即开始录制）") { [weak self] region in
                guard let self = self else { return }
                guard let region = region else {
                    self.onShowRecorderTab?()
                    return
                }
                self.beginRecording(region: region)
            }
        }
    }

    private func beginRecording(region: SelectedScreenRegion?) {
        let saveDir = settings.ensureCaptureSaveDirectoryExists()
        let filename = ImageExportService.makeTimestampFilename(prefix: "QuickFind_Rec", ext: "mp4")
        let outputURL = saveDir.appendingPathComponent(filename)

        let config = ScreenRecordingConfiguration(
            region: region,
            fps: fps,
            captureSystemAudio: captureSystemAudio,
            captureMicrophone: captureMicrophone,
            outputURL: outputURL
        )

        // Show HUD first so we can pass its window numbers into ScreenCaptureKit's exclusion filter
        let initialRes = region.map {
            "\(Int(round($0.displayLocalRectTopLeft.width * $0.backingScaleFactor)))×\(Int(round($0.displayLocalRectTopLeft.height * $0.backingScaleFactor)))"
        } ?? "全屏"

        hudController.show(region: region, resolutionText: initialRes) { [weak self] in
            self?.stopRecording()
        }

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                var excluded = self.excludedWindowNumbersProvider?() ?? []
                excluded.append(contentsOf: self.hudController.windowNumbers)

                let actualSize = try await self.engine.startRecording(config: config, excludingWindowNumbers: excluded)
                self.isRecording = true
                self.recordingElapsedSeconds = 0
                self.recordingResolutionText = "\(Int(actualSize.width))×\(Int(actualSize.height)) · \(self.fps)fps"
                self.onRecordingStateChanged?(true)

                self.elapsedTimer?.invalidate()
                self.elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.recordingElapsedSeconds += 1
                    }
                }
            } catch {
                self.cleanupRecordingUI()
                self.errorMessage = error.localizedDescription
                self.onShowRecorderTab?()
            }
        }
    }

    public func stopRecording() {
        guard isRecording else { return }
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let savedURL = try await self.engine.stopRecording()
                self.cleanupRecordingUI()
                await self.loadVideo(url: savedURL)
                self.showStatus("录屏已保存为 \(savedURL.lastPathComponent)，可直接裁剪或压缩导出")
                self.onShowRecorderTab?()
            } catch {
                self.cleanupRecordingUI()
                self.errorMessage = error.localizedDescription
                self.onShowRecorderTab?()
            }
        }
    }

    private func cleanupRecordingUI() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        hudController.hide()
        isRecording = false
        onRecordingStateChanged?(false)
    }

    // MARK: - Video Loading & Seeking

    public func openLocalVideo() {
        errorMessage = nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
        panel.directoryURL = settings.ensureCaptureSaveDirectoryExists()
        panel.prompt = "导入视频"
        if panel.runModal() == .OK, let url = panel.url {
            Task { @MainActor [weak self] in
                await self?.loadVideo(url: url)
            }
        }
    }

    public func loadVideo(url: URL) async {
        errorMessage = nil
        lastExportedURL = nil
        lastExportedSizeBytes = nil
        player?.pause()

        do {
            let meta = try await VideoProcessingService.loadMetadata(url: url)
            loadedVideoURL = url
            metadata = meta
            trimStart = 0
            trimEnd = meta.durationSeconds
            player = AVPlayer(url: url)

            if !recentRecordings.contains(url) {
                recentRecordings.insert(url, at: 0)
                if recentRecordings.count > 10 {
                    recentRecordings = Array(recentRecordings.prefix(10))
                }
            }

            thumbnails = await VideoProcessingService.generateThumbnails(url: url, count: 10)
        } catch {
            errorMessage = "读取视频失败：\(error.localizedDescription)"
        }
    }

    public func seekPreview(to seconds: Double) {
        guard let player = player else { return }
        let t = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    public func resetTrimRange() {
        guard let meta = metadata else { return }
        trimStart = 0
        trimEnd = meta.durationSeconds
        seekPreview(to: 0)
    }

    public func playTrimmedPreview() {
        guard let player = player else { return }
        let startTime = CMTime(seconds: trimStart, preferredTimescale: 600)
        if trimEnd > trimStart {
            player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: trimEnd, preferredTimescale: 600)
        } else {
            player.currentItem?.forwardPlaybackEndTime = .invalid
        }
        player.seek(to: startTime, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            player.play()
        }
    }

    // MARK: - Trim & Compress MP4 Export

    public func exportToDefaultFolder() {
        guard let src = loadedVideoURL, !isExporting else { return }
        let dir = settings.ensureCaptureSaveDirectoryExists()
        let baseName = src.deletingPathExtension().lastPathComponent
        let tag = exportPreset == .original ? (isTrimmed ? "trimmed" : "copy") : exportPreset.rawValue
        var dest = dir.appendingPathComponent("\(baseName)_\(tag).mp4")
        var suffix = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent("\(baseName)_\(tag)_\(suffix).mp4")
            suffix += 1
        }
        runExport(sourceURL: src, destinationURL: dest)
    }

    public func exportSaveAs() {
        guard let src = loadedVideoURL, !isExporting else { return }
        let panel = NSSavePanel()
        panel.directoryURL = settings.ensureCaptureSaveDirectoryExists()
        let baseName = src.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(baseName)_export.mp4"
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let dest = panel.url {
            runExport(sourceURL: src, destinationURL: dest)
        }
    }

    private func runExport(sourceURL: URL, destinationURL: URL) {
        errorMessage = nil
        isExporting = true
        exportProgress = 0.02

        let start = trimStart
        let end = trimEnd
        let preset = exportPreset

        // Avoid overwriting the currently playing source file in-place
        let finalDest: URL
        if sourceURL.standardizedFileURL == destinationURL.standardizedFileURL {
            let parent = destinationURL.deletingLastPathComponent()
            let base = destinationURL.deletingPathExtension().lastPathComponent
            finalDest = parent.appendingPathComponent("\(base)_exported.mp4")
        } else {
            finalDest = destinationURL
        }

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let out = try await VideoProcessingService.exportVideo(
                    sourceURL: sourceURL,
                    outputURL: finalDest,
                    trimStart: start,
                    trimEnd: end,
                    preset: preset
                ) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        self?.exportProgress = progress
                    }
                }
                let attrs = try? FileManager.default.attributesOfItem(atPath: out.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                self.isExporting = false
                self.exportProgress = 1.0
                self.lastExportedURL = out
                self.lastExportedSizeBytes = size
                let sizeStr = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                self.showStatus("导出完成：\(out.lastPathComponent)（\(sizeStr)）")
            } catch {
                self.isExporting = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        showStatus("已复制视频路径")
    }

    public func showStatus(_ text: String) {
        statusMessage = text
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled {
                self?.statusMessage = nil
            }
        }
    }
}
