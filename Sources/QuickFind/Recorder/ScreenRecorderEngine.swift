import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

public enum ScreenRecorderError: LocalizedError {
    case alreadyRecording
    case permissionDenied
    case displayNotFound
    case writerSetupFailed(String)
    case recordingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyRecording:
            return "当前正在录制中"
        case .permissionDenied:
            return "需要开启「屏幕录制」权限：请在 系统设置 → 隐私与安全性 → 屏幕录制 中允许 QuickFind。"
        case .displayNotFound:
            return "未检测到可录制的显示器"
        case .writerSetupFailed(let msg):
            return "初始化录屏编码器失败：\(msg)"
        case .recordingFailed(let msg):
            return "录屏出错：\(msg)"
        }
    }
}

public struct ScreenRecordingConfiguration: Sendable {
    public let region: SelectedScreenRegion?
    public let fps: Int
    public let captureSystemAudio: Bool
    public let captureMicrophone: Bool
    public let outputURL: URL

    public init(
        region: SelectedScreenRegion?,
        fps: Int = 30,
        captureSystemAudio: Bool = true,
        captureMicrophone: Bool = false,
        outputURL: URL
    ) {
        self.region = region
        self.fps = max(15, min(60, fps))
        self.captureSystemAudio = captureSystemAudio
        self.captureMicrophone = captureMicrophone
        self.outputURL = outputURL
    }
}

/// Hardware-accelerated native macOS ScreenCaptureKit → MP4 (H.264 + AAC) screen recorder.
public final class ScreenRecorderEngine: NSObject, @unchecked Sendable {
    private let sampleQueue = DispatchQueue(label: "quickfind.recorder.samples", qos: .userInteractive)
    private let stateLock = NSLock()

    private var stream: SCStream?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var micAudioInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var isStarting = false
    private var isStopping = false
    private var currentOutputURL: URL?

    public var onError: (@Sendable (Error) -> Void)?

    public var isRecording: Bool {
        stateLock.withLock {
            (stream != nil || isStarting) && !isStopping
        }
    }

    public func startRecording(
        config: ScreenRecordingConfiguration,
        excludingWindowNumbers: [Int] = []
    ) async throws -> CGSize {
        let canBegin = stateLock.withLock { () -> Bool in
            guard stream == nil && !isStarting && !isStopping else { return false }
            isStarting = true
            return true
        }
        guard canBegin else {
            throw ScreenRecorderError.alreadyRecording
        }
        var didCommitStart = false
        defer {
            if !didCommitStart {
                stateLock.withLock { isStarting = false }
            }
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            await MainActor.run {
                _ = ScreenCaptureService.hasScreenRecordingPermission(promptIfNeeded: true)
            }
            throw ScreenRecorderError.permissionDenied
        }

        let (scDisplay, scale, captureRect): (SCDisplay, CGFloat, CGRect?) = try await MainActor.run {
            if let region = config.region {
                guard let disp = content.displays.first(where: { $0.displayID == region.displayID }) ?? content.displays.first else {
                    throw ScreenRecorderError.displayNotFound
                }
                return (disp, region.backingScaleFactor, region.displayLocalRectTopLeft)
            } else {
                let mouseLoc = NSEvent.mouseLocation
                let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main
                let dispID = screen.flatMap { ScreenCaptureService.displayID(for: $0) }
                guard let disp = content.displays.first(where: { $0.displayID == dispID }) ?? content.displays.first else {
                    throw ScreenRecorderError.displayNotFound
                }
                return (disp, screen?.backingScaleFactor ?? 2.0, nil)
            }
        }

        let rawW: Int
        let rawH: Int
        if let r = captureRect {
            rawW = Int(round(r.width * scale))
            rawH = Int(round(r.height * scale))
        } else {
            rawW = Int(round(CGFloat(scDisplay.width) * scale))
            rawH = Int(round(CGFloat(scDisplay.height) * scale))
        }

        // Cap extreme 5K/6K displays to 2560px height if needed & guarantee even H.264 dimensions
        let (outW, outH) = VideoProcessingService.computeTargetDimensions(width: rawW, height: rawH, maxHeight: 2160)

        let outputURL = config.outputURL
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw ScreenRecorderError.writerSetupFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true

        let bitRate = max(3_500_000, min(14_000_000, outW * outH * 4))
        let vInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: outW,
                AVVideoHeightKey: outH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitRate,
                    AVVideoMaxKeyFrameIntervalKey: config.fps * 2,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
        )
        vInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(vInput) else {
            throw ScreenRecorderError.writerSetupFailed("无法创建视频写入轨道")
        }
        writer.add(vInput)

        var sysAudioIn: AVAssetWriterInput?
        if config.captureSystemAudio {
            let audio = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: 2,
                    AVSampleRateKey: 48_000,
                    AVEncoderBitRateKey: 128_000
                ]
            )
            audio.expectsMediaDataInRealTime = true
            if writer.canAdd(audio) {
                writer.add(audio)
                sysAudioIn = audio
            }
        }

        var micIn: AVAssetWriterInput?
        if #available(macOS 15.0, *), config.captureMicrophone {
            // Separate AAC audio track so overlapping system audio & mic timestamps never collide!
            let mic = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: 1,
                    AVSampleRateKey: 48_000,
                    AVEncoderBitRateKey: 96_000
                ]
            )
            mic.expectsMediaDataInRealTime = true
            if writer.canAdd(mic) {
                writer.add(mic)
                micIn = mic
            }
        }

        guard writer.startWriting() else {
            throw ScreenRecorderError.writerSetupFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }

        let excludedSet = Set(excludingWindowNumbers)
        let excludedWindows = content.windows.filter { excludedSet.contains(Int($0.windowID)) }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)

        let streamConfig = SCStreamConfiguration()
        streamConfig.width = outW
        streamConfig.height = outH
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        streamConfig.queueDepth = 6
        streamConfig.showsCursor = true
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
        if let rect = captureRect {
            streamConfig.sourceRect = rect
        }
        streamConfig.capturesAudio = config.captureSystemAudio
        streamConfig.sampleRate = 48_000
        streamConfig.channelCount = 2
        if #available(macOS 15.0, *) {
            streamConfig.captureMicrophone = config.captureMicrophone
        }

        let scStream = SCStream(filter: filter, configuration: streamConfig, delegate: self)

        stateLock.withLock {
            self.assetWriter = writer
            self.videoInput = vInput
            self.systemAudioInput = sysAudioIn
            self.micAudioInput = micIn
            self.sessionStarted = false
            self.isStopping = false
            self.currentOutputURL = outputURL
            self.stream = scStream
            self.isStarting = false
            didCommitStart = true
        }

        do {
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            if config.captureSystemAudio {
                try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            }
            if #available(macOS 15.0, *), config.captureMicrophone {
                try scStream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sampleQueue)
            }
            try await scStream.startCapture()
        } catch {
            writer.cancelWriting()
            stateLock.withLock {
                self.stream = nil
                self.assetWriter = nil
                self.videoInput = nil
                self.systemAudioInput = nil
                self.micAudioInput = nil
                self.currentOutputURL = nil
                self.isStarting = false
            }
            throw ScreenRecorderError.recordingFailed(error.localizedDescription)
        }

        return CGSize(width: outW, height: outH)
    }

    public func stopRecording() async throws -> URL {
        let (activeStream, writer, vInput, sysAudioIn, micIn, outputURL): (SCStream?, AVAssetWriter?, AVAssetWriterInput?, AVAssetWriterInput?, AVAssetWriterInput?, URL?) = stateLock.withLock {
            guard !isStopping else { return (nil, nil, nil, nil, nil, nil) }
            isStopping = true
            return (stream, assetWriter, videoInput, systemAudioInput, micAudioInput, currentOutputURL)
        }

        if let s = activeStream {
            try? await s.stopCapture()
        }

        // Drain any remaining callbacks queued on sampleQueue before finalizing writer
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sampleQueue.async {
                cont.resume()
            }
        }

        let hadSamples = stateLock.withLock { sessionStarted }

        defer {
            stateLock.withLock {
                self.stream = nil
                self.assetWriter = nil
                self.videoInput = nil
                self.systemAudioInput = nil
                self.micAudioInput = nil
                self.sessionStarted = false
                self.isStarting = false
                self.isStopping = false
                self.currentOutputURL = nil
            }
        }

        guard let writer = writer, let url = outputURL else {
            throw ScreenRecorderError.recordingFailed("未找到录制会话")
        }

        if !hadSamples {
            writer.cancelWriting()
            throw ScreenRecorderError.recordingFailed("录制时间过短，未采集到画面帧")
        }

        vInput?.markAsFinished()
        sysAudioIn?.markAsFinished()
        micIn?.markAsFinished()

        final class WriterRef: @unchecked Sendable {
            let writer: AVAssetWriter
            init(_ w: AVAssetWriter) { self.writer = w }
        }
        let writerRef = WriterRef(writer)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            writerRef.writer.finishWriting {
                if writerRef.writer.status == .completed {
                    cont.resume(returning: ())
                } else {
                    cont.resume(throwing: ScreenRecorderError.recordingFailed(writerRef.writer.error?.localizedDescription ?? "封装 MP4 失败"))
                }
            }
        }

        return url
    }
}

extension ScreenRecorderEngine: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }

        // Skip idle/empty screen frames
        if type == .screen {
            guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let attachments = attachmentsArray.first,
                  let statusRaw = attachments[.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRaw),
                  status == .complete else {
                return
            }
        }

        stateLock.lock()
        guard !isStopping, stream === self.stream, let writer = assetWriter, writer.status == .writing else {
            stateLock.unlock()
            return
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if !sessionStarted {
            // Wait for the first video frame before starting the AVAssetWriter session
            guard type == .screen else {
                stateLock.unlock()
                return
            }
            writer.startSession(atSourceTime: pts)
            sessionStarted = true
        }
        let vIn = videoInput
        let sysIn = systemAudioInput
        let micIn = micAudioInput
        stateLock.unlock()

        switch type {
        case .screen:
            if let vIn = vIn, vIn.isReadyForMoreMediaData {
                vIn.append(sampleBuffer)
            }
        case .audio:
            if let sysIn = sysIn, sysIn.isReadyForMoreMediaData {
                sysIn.append(sampleBuffer)
            }
        default:
            if #available(macOS 15.0, *), type == .microphone {
                if let micIn = micIn, micIn.isReadyForMoreMediaData {
                    micIn.append(sampleBuffer)
                }
            }
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Always release session state so future recordings are never stuck in `alreadyRecording`!
        let writerToCancel: AVAssetWriter? = stateLock.withLock {
            guard self.stream === stream else { return nil }
            let w = self.assetWriter
            self.stream = nil
            self.assetWriter = nil
            self.videoInput = nil
            self.systemAudioInput = nil
            self.micAudioInput = nil
            self.sessionStarted = false
            self.isStarting = false
            self.isStopping = false
            self.currentOutputURL = nil
            return w
        }
        writerToCancel?.cancelWriting()
        onError?(error)
    }
}

// MARK: - Floating Recording HUD & Region Outline Frame

@MainActor
public final class RecordingHUDController {
    private var hudWindow: NSWindow?
    private var regionBorderWindow: NSWindow?
    private var timer: Timer?
    private var startTime: Date = Date()
    private var timeLabel: NSTextField?
    private var onStop: (() -> Void)?

    public init() {}

    public var windowNumbers: [Int] {
        var ids: [Int] = []
        if let w = hudWindow { ids.append(w.windowNumber) }
        if let b = regionBorderWindow { ids.append(b.windowNumber) }
        return ids
    }

    public func show(region: SelectedScreenRegion?, resolutionText: String, onStop: @escaping () -> Void) {
        hide()
        self.onStop = onStop
        self.startTime = Date()

        // 1. Optional click-through dashed frame around custom recording area
        if let region = region {
            let expanded = region.globalAppKitRect.insetBy(dx: -4, dy: -4)
            let borderWin = NSWindow(
                contentRect: expanded,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            borderWin.setFrame(expanded, display: true)
            borderWin.level = .floating
            borderWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            borderWin.backgroundColor = .clear
            borderWin.isOpaque = false
            borderWin.hasShadow = false
            borderWin.ignoresMouseEvents = true
            borderWin.isReleasedWhenClosed = false
            borderWin.contentView = RegionBorderView(frame: NSRect(origin: .zero, size: expanded.size))
            borderWin.orderFrontRegardless()
            regionBorderWindow = borderWin
        }

        // 2. Slim floating HUD pill at top-center of active screen
        let screen = NSScreen.screens.first(where: {
            if let r = region { return $0.frame.intersects(r.globalAppKitRect) }
            return NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
        }) ?? NSScreen.main

        let pillSize = NSSize(width: 266, height: 42)
        let originX: CGFloat
        let originY: CGFloat
        if let vf = screen?.visibleFrame {
            originX = vf.midX - pillSize.width / 2
            originY = vf.maxY - pillSize.height - 14
        } else {
            originX = 500
            originY = 760
        }

        let win = NSWindow(
            contentRect: NSRect(x: originX, y: originY, width: pillSize.width, height: pillSize.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.level = .statusBar
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.backgroundColor = .clear
        win.isOpaque = false
        win.hasShadow = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false

        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: pillSize))
        container.material = .hudWindow
        container.state = .active
        container.blendingMode = .behindWindow
        container.wantsLayer = true
        container.layer?.cornerRadius = 21
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let dot = NSView(frame: NSRect(x: 15, y: 16, width: 10, height: 10))
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 5
        container.addSubview(dot)

        let label = NSTextField(labelWithString: "REC 00:00  ·  \(resolutionText)")
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor
        label.frame = NSRect(x: 32, y: 12, width: 156, height: 18)
        container.addSubview(label)
        self.timeLabel = label

        let stopBtn = NSButton(title: "停止", target: self, action: #selector(handleStopClick))
        stopBtn.bezelStyle = .rounded
        stopBtn.contentTintColor = .systemRed
        stopBtn.frame = NSRect(x: 196, y: 8, width: 58, height: 26)
        container.addSubview(stopBtn)

        win.contentView = container
        win.orderFrontRegardless()
        hudWindow = win

        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let elapsed = Int(Date().timeIntervalSince(self.startTime))
                let mins = elapsed / 60
                let secs = elapsed % 60
                self.timeLabel?.stringValue = String(format: "REC %02d:%02d  ·  %@", mins, secs, resolutionText)
            }
        }
    }

    public func hide() {
        timer?.invalidate()
        timer = nil
        hudWindow?.orderOut(nil)
        hudWindow = nil
        regionBorderWindow?.orderOut(nil)
        regionBorderWindow = nil
        timeLabel = nil
        onStop = nil
    }

    @objc private func handleStopClick() {
        let cb = onStop
        cb?()
    }
}

private final class RegionBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 2)
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 2.5
        let pattern: [CGFloat] = [8, 5]
        path.setLineDash(pattern, count: 2, phase: 0)
        NSColor.systemRed.withAlphaComponent(0.9).setStroke()
        path.stroke()
    }
}
