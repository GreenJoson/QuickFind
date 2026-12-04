import AVFoundation
import CoreGraphics
import Foundation

public enum VideoExportPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case original
    case balanced
    case compact
    case ultraCompact

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "原画 (MP4)"
        case .balanced: return "均衡压缩 (1080p)"
        case .compact: return "高压缩 (720p)"
        case .ultraCompact: return "极限体积 (540p)"
        }
    }

    public var subtitle: String {
        switch self {
        case .original: return "保持原始分辨率与高画质"
        case .balanced: return "清晰流畅 · ~3.5 Mbps"
        case .compact: return "微信/飞书友好 · ~1.4 Mbps"
        case .ultraCompact: return "最小体积 · ~750 kbps"
        }
    }

    public var maxHeight: Int? {
        switch self {
        case .original: return nil
        case .balanced: return 1080
        case .compact: return 720
        case .ultraCompact: return 540
        }
    }

    public var targetBitRate: Int? {
        switch self {
        case .original: return nil
        case .balanced: return 3_500_000
        case .compact: return 1_400_000
        case .ultraCompact: return 750_000
        }
    }
}

public struct VideoMetadata: Sendable, Equatable {
    public let durationSeconds: Double
    public let width: Int
    public let height: Int
    public let fileSizeBytes: Int64
    public let hasAudio: Bool
    public let nominalFPS: Double

    public var formattedDuration: String {
        Self.formatTime(durationSeconds)
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    public static func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = Int(clamped) % 60
        let tenths = Int((clamped - floor(clamped)) * 10)
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }
}

public enum VideoProcessingError: LocalizedError {
    case invalidVideoTrack
    case invalidTimeRange
    case readerCreationFailed(String)
    case writerCreationFailed(String)
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidVideoTrack:
            return "未检测到有效的视频轨道"
        case .invalidTimeRange:
            return "裁剪区间无效，请确保结束时间大于开始时间"
        case .readerCreationFailed(let msg):
            return "读取视频失败：\(msg)"
        case .writerCreationFailed(let msg):
            return "初始化 MP4 编码器失败：\(msg)"
        case .exportFailed(let msg):
            return "导出视频失败：\(msg)"
        }
    }
}

public enum VideoProcessingService {

    public static func loadMetadata(url: URL) async throws -> VideoMetadata {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)

        var width = 0
        var height = 0
        var fps: Double = 30
        if let vTrack = videoTracks.first {
            let natural = try await vTrack.load(.naturalSize)
            let transform = try await vTrack.load(.preferredTransform)
            let transformed = natural.applying(transform)
            width = Int(round(abs(transformed.width)))
            height = Int(round(abs(transformed.height)))
            let rate = try await vTrack.load(.nominalFrameRate)
            if rate > 0 { fps = Double(rate) }
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        return VideoMetadata(
            durationSeconds: max(0, CMTimeGetSeconds(duration)),
            width: width,
            height: height,
            fileSizeBytes: fileSize,
            hasAudio: !audioTracks.isEmpty,
            nominalFPS: fps
        )
    }

    public static func generateThumbnails(url: URL, count: Int = 8) async -> [CGImage] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return [] }
        let totalSecs = CMTimeGetSeconds(duration)
        guard totalSecs.isFinite, totalSecs > 0 else { return [] }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 220, height: 140)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

        let n = max(1, count)
        var images: [CGImage] = []
        for i in 0..<n {
            let fraction = n == 1 ? 0.0 : Double(i) / Double(n - 1)
            let t = CMTime(seconds: max(0, min(totalSecs - 0.02, totalSecs * fraction)), preferredTimescale: 600)
            if let cg = try? await generator.image(at: t).image {
                images.append(cg)
            }
        }
        return images
    }

    /// Trims and optionally compresses a video into a standard H.264/AAC `.mp4` file.
    public static func exportVideo(
        sourceURL: URL,
        outputURL: URL,
        trimStart: Double,
        trimEnd: Double,
        preset: VideoExportPreset,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let totalDuration = try await asset.load(.duration)
        let totalSeconds = CMTimeGetSeconds(totalDuration)
        guard totalSeconds.isFinite, totalSeconds > 0 else {
            throw VideoProcessingError.invalidTimeRange
        }

        let startSec = max(0, min(trimStart, totalSeconds))
        let endSec = max(startSec, min(trimEnd > 0 ? trimEnd : totalSeconds, totalSeconds))
        let clipDuration = endSec - startSec
        guard clipDuration >= 0.05 else {
            throw VideoProcessingError.invalidTimeRange
        }

        let timeRange = CMTimeRange(
            start: CMTime(seconds: startSec, preferredTimescale: 600),
            duration: CMTime(seconds: clipDuration, preferredTimescale: 600)
        )

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Fast path for Original preset when MP4 passthrough is supported
        if preset == .original,
           let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
           session.supportedFileTypes.contains(.mp4) {
            session.outputURL = outputURL
            session.outputFileType = .mp4
            session.timeRange = timeRange
            session.shouldOptimizeForNetworkUse = true

            let progressTask = Task {
                while !Task.isCancelled {
                    onProgress(Double(session.progress))
                    try? await Task.sleep(nanoseconds: 80_000_000)
                }
            }
            await session.export()
            progressTask.cancel()

            if session.status == .completed {
                onProgress(1.0)
                return outputURL
            }
            // Fall through to full re-encode if passthrough fails (e.g. non-MP4 codec source)
            try? FileManager.default.removeItem(at: outputURL)
        }

        return try await transcodeToMP4(
            asset: asset,
            outputURL: outputURL,
            timeRange: timeRange,
            preset: preset,
            onProgress: onProgress
        )
    }

    private static func transcodeToMP4(
        asset: AVURLAsset,
        outputURL: URL,
        timeRange: CMTimeRange,
        preset: VideoExportPreset,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw VideoProcessingError.invalidVideoTrack
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let oriented = naturalSize.applying(preferredTransform)
        let srcW = max(2, Int(round(abs(oriented.width))))
        let srcH = max(2, Int(round(abs(oriented.height))))

        let (targetW, targetH) = computeTargetDimensions(width: srcW, height: srcH, maxHeight: preset.maxHeight)
        let bitRate = preset.targetBitRate ?? max(4_000_000, min(14_000_000, targetW * targetH * 5))

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw VideoProcessingError.readerCreationFailed(error.localizedDescription)
        }
        reader.timeRange = timeRange

        let videoReaderOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        videoReaderOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoReaderOutput) else {
            throw VideoProcessingError.readerCreationFailed("无法添加视频读取轨道")
        }
        reader.add(videoReaderOutput)

        var audioReaderOutput: AVAssetReaderTrackOutput?
        if let aTrack = audioTracks.first {
            let aOut = AVAssetReaderTrackOutput(
                track: aTrack,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
            )
            aOut.alwaysCopiesSampleData = false
            if reader.canAdd(aOut) {
                reader.add(aOut)
                audioReaderOutput = aOut
            }
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw VideoProcessingError.writerCreationFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true

        let videoWriterInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: targetW,
                AVVideoHeightKey: targetH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitRate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
        )
        videoWriterInput.expectsMediaDataInRealTime = false
        videoWriterInput.transform = preferredTransform
        guard writer.canAdd(videoWriterInput) else {
            throw VideoProcessingError.writerCreationFailed("无法添加视频写入轨道")
        }
        writer.add(videoWriterInput)

        var audioWriterInput: AVAssetWriterInput?
        if audioReaderOutput != nil {
            let aIn = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: 2,
                    AVSampleRateKey: 44_100,
                    AVEncoderBitRateKey: 128_000
                ]
            )
            aIn.expectsMediaDataInRealTime = false
            if writer.canAdd(aIn) {
                writer.add(aIn)
                audioWriterInput = aIn
            }
        }

        guard reader.startReading() else {
            throw VideoProcessingError.readerCreationFailed(reader.error?.localizedDescription ?? "startReading failed")
        }
        guard writer.startWriting() else {
            throw VideoProcessingError.writerCreationFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: timeRange.start)

        let clipStartSec = CMTimeGetSeconds(timeRange.start)
        let clipDurSec = max(0.05, CMTimeGetSeconds(timeRange.duration))

        let vOutBox = UncheckedBox(videoReaderOutput)
        let vInBox = UncheckedBox(videoWriterInput)
        let aOutBox = audioReaderOutput.map { UncheckedBox($0) }
        let aInBox = audioWriterInput.map { UncheckedBox($0) }
        let writerBox = UncheckedBox(writer)
        let readerBox = UncheckedBox(reader)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let group = DispatchGroup()
            let videoQueue = DispatchQueue(label: "quickfind.video.transcode.video")
            let audioQueue = DispatchQueue(label: "quickfind.video.transcode.audio")

            group.enter()
            var videoDone = false
            vInBox.value.requestMediaDataWhenReady(on: videoQueue) {
                while vInBox.value.isReadyForMoreMediaData {
                    if let sample = vOutBox.value.copyNextSampleBuffer() {
                        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                        if pts.isFinite {
                            let pct = max(0, min(0.99, (pts - clipStartSec) / clipDurSec))
                            onProgress(pct)
                        }
                        if !vInBox.value.append(sample) {
                            break
                        }
                    } else {
                        if !videoDone {
                            videoDone = true
                            vInBox.value.markAsFinished()
                            group.leave()
                        }
                        break
                    }
                }
            }

            if let aOut = aOutBox, let aIn = aInBox {
                group.enter()
                var audioDone = false
                aIn.value.requestMediaDataWhenReady(on: audioQueue) {
                    while aIn.value.isReadyForMoreMediaData {
                        if let sample = aOut.value.copyNextSampleBuffer() {
                            if !aIn.value.append(sample) {
                                break
                            }
                        } else {
                            if !audioDone {
                                audioDone = true
                                aIn.value.markAsFinished()
                                group.leave()
                            }
                            break
                        }
                    }
                }
            }

            group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                if readerBox.value.status == .failed {
                    writerBox.value.cancelWriting()
                    continuation.resume(throwing: VideoProcessingError.exportFailed(readerBox.value.error?.localizedDescription ?? "读取中断"))
                    return
                }
                writerBox.value.finishWriting {
                    if writerBox.value.status == .completed {
                        onProgress(1.0)
                        continuation.resume(returning: ())
                    } else {
                        continuation.resume(throwing: VideoProcessingError.exportFailed(writerBox.value.error?.localizedDescription ?? "写入失败"))
                    }
                }
            }
        }

        return outputURL
    }

    public static func computeTargetDimensions(width: Int, height: Int, maxHeight: Int?) -> (Int, Int) {
        var w = max(2, width)
        var h = max(2, height)
        if let capH = maxHeight, h > capH {
            let ratio = Double(capH) / Double(h)
            h = capH
            w = max(2, Int(round(Double(w) * ratio)))
        }
        // H.264 requires even pixel dimensions
        w = max(2, (w / 2) * 2)
        h = max(2, (h / 2) * 2)
        return (w, h)
    }
}

private final class UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
