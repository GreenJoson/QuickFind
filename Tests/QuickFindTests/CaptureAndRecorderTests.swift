import AVFoundation
import CoreGraphics
import XCTest
@testable import QuickFind

final class CaptureAndRecorderTests: XCTestCase {

    // MARK: - Helpers

    private func makeTestImage(width: Int = 320, height: Int = 200) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Draw gradient-like colored blocks so compression and pixelation have real texture
        ctx.setFillColor(CGColor(srgbRed: 0.14, green: 0.32, blue: 0.62, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(srgbRed: 0.94, green: 0.72, blue: 0.25, alpha: 1.0))
        ctx.fill(CGRect(x: 20, y: 20, width: width - 40, height: height - 40))
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.68, blue: 0.42, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: 80, y: 40, width: 140, height: 120))
        return ctx.makeImage()!
    }

    // MARK: - Screenshot Annotation & Multi-Format Export Tests

    func testAnnotationRenderingAndMultiFormatExport() throws {
        let base = makeTestImage(width: 480, height: 300)

        let annotations: [AnnotationItem] = [
            .brush(
                id: UUID(),
                points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.5, y: 0.25)],
                color: .red,
                lineWidth: 5
            ),
            .circle(id: UUID(), start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.6, y: 0.7), color: .blue, lineWidth: 4),
            .rectangle(id: UUID(), start: CGPoint(x: 0.55, y: 0.15), end: CGPoint(x: 0.85, y: 0.45), color: .green, lineWidth: 4),
            .arrow(id: UUID(), start: CGPoint(x: 0.15, y: 0.8), end: CGPoint(x: 0.45, y: 0.55), color: .orange, lineWidth: 5),
            .text(
                id: UUID(),
                origin: CGPoint(x: 0.5, y: 0.1),
                text: "QuickFind Test Title",
                color: .white,
                fontSize: 22,
                isBannerTitle: true,
                hasBackground: true
            ),
            .mosaic(id: UUID(), start: CGPoint(x: 0.65, y: 0.65), end: CGPoint(x: 0.9, y: 0.9), blockSize: 12)
        ]

        let watermark = WatermarkConfig(
            enabled: true,
            text: "QuickFind Sample",
            opacity: 0.4,
            fontSize: 18,
            color: .white,
            layout: .tiled
        )

        guard let fullRendered = ImageExportService.renderAnnotatedImage(
            base: base,
            annotations: annotations,
            watermark: watermark,
            scale: 1.0
        ) else {
            return XCTFail("Failed to render annotated image at 1.0x")
        }
        XCTAssertEqual(fullRendered.width, 480)
        XCTAssertEqual(fullRendered.height, 300)

        guard let halfRendered = ImageExportService.renderAnnotatedImage(
            base: base,
            annotations: annotations,
            watermark: watermark,
            scale: 0.5
        ) else {
            return XCTFail("Failed to render scaled image at 0.5x")
        }
        XCTAssertEqual(halfRendered.width, 240)
        XCTAssertEqual(halfRendered.height, 150)

        // PNG export
        let pngData = try ImageExportService.encode(
            cgImage: fullRendered,
            options: ImageExportOptions(format: .png, mode: .original)
        )
        XCTAssertTrue(pngData.starts(with: [0x89, 0x50, 0x4E, 0x47])) // PNG magic header

        // JPG original vs compressed
        let jpgOriginal = try ImageExportService.encode(
            cgImage: fullRendered,
            options: ImageExportOptions(format: .jpg, mode: .original)
        )
        let jpgCompressed = try ImageExportService.encode(
            cgImage: fullRendered,
            options: ImageExportOptions(format: .jpg, mode: .compressed, quality: 0.45, scale: 1.0)
        )
        XCTAssertTrue(jpgOriginal.starts(with: [0xFF, 0xD8])) // JPEG magic header
        XCTAssertLessThan(jpgCompressed.count, jpgOriginal.count)

        // HEIC export
        let heicData = try ImageExportService.encode(
            cgImage: fullRendered,
            options: ImageExportOptions(format: .heic, mode: .compressed, quality: 0.75)
        )
        XCTAssertGreaterThan(heicData.count, 100)

        // WebP export (if cwebp or ffmpeg is installed on this machine)
        if ImageExportService.isWebPEncodingAvailable() {
            let webpLossless = try ImageExportService.encode(
                cgImage: fullRendered,
                options: ImageExportOptions(format: .webp, mode: .original)
            )
            let webpLossy = try ImageExportService.encode(
                cgImage: fullRendered,
                options: ImageExportOptions(format: .webp, mode: .compressed, quality: 0.65)
            )
            // RIFF....WEBP magic bytes
            XCTAssertEqual(String(decoding: webpLossless.prefix(4), as: UTF8.self), "RIFF")
            XCTAssertEqual(String(decoding: webpLossy.dropFirst(8).prefix(4), as: UTF8.self), "WEBP")
            XCTAssertGreaterThan(webpLossy.count, 50)
        }
    }

    // MARK: - Video Trim & Compress MP4 Pipeline Test

    func testVideoTrimAndCompressionExport() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-video-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let srcURL = tmpDir.appendingPathComponent("source.mp4")
        let outURL = tmpDir.appendingPathComponent("trimmed_compact.mp4")

        // Synthesize a 2-second 320x240 15fps H.264 MP4 clip natively via AVAssetWriter
        try await createSyntheticMP4(at: srcURL, width: 320, height: 240, fps: 15, durationSeconds: 2.0)

        let srcMeta = try await VideoProcessingService.loadMetadata(url: srcURL)
        XCTAssertEqual(srcMeta.width, 320)
        XCTAssertEqual(srcMeta.height, 240)
        XCTAssertEqual(srcMeta.durationSeconds, 2.0, accuracy: 0.25)

        // Trim [0.4s ... 1.4s] (~1.0s clip) with compact preset
        let exported = try await VideoProcessingService.exportVideo(
            sourceURL: srcURL,
            outputURL: outURL,
            trimStart: 0.4,
            trimEnd: 1.4,
            preset: .compact
        ) { _ in }

        XCTAssertTrue(FileManager.default.fileExists(atPath: exported.path))
        let outMeta = try await VideoProcessingService.loadMetadata(url: exported)
        XCTAssertEqual(outMeta.durationSeconds, 1.0, accuracy: 0.25)
        XCTAssertGreaterThan(outMeta.fileSizeBytes, 500)

        let thumbs = await VideoProcessingService.generateThumbnails(url: exported, count: 4)
        XCTAssertGreaterThanOrEqual(thumbs.count, 1)
    }

    func testEvenVideoDimensionCalculation() {
        let (w1, h1) = VideoProcessingService.computeTargetDimensions(width: 2560, height: 1440, maxHeight: 720)
        XCTAssertEqual(w1, 1280)
        XCTAssertEqual(h1, 720)

        let (w2, h2) = VideoProcessingService.computeTargetDimensions(width: 1001, height: 703, maxHeight: nil)
        XCTAssertEqual(w2 % 2, 0)
        XCTAssertEqual(h2 % 2, 0)
    }

    func testWorkspaceTabProperties() {
        XCTAssertTrue(WorkspaceTab.search.autoDismissesOnResignKey)
        XCTAssertTrue(WorkspaceTab.translate.autoDismissesOnResignKey)
        XCTAssertFalse(WorkspaceTab.capture.autoDismissesOnResignKey)
        XCTAssertFalse(WorkspaceTab.recorder.autoDismissesOnResignKey)
        XCTAssertFalse(WorkspaceTab.cleaner.autoDismissesOnResignKey)
    }

    // MARK: - Synthetic MP4 Generator

    private func createSyntheticMP4(at url: URL, width: Int, height: Int, fps: Int, durationSeconds: Double) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height
            ]
        )
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let frameCount = Int(Double(fps) * durationSeconds)
        for i in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
            if let buffer = pb {
                CVPixelBufferLockBaseAddress(buffer, [])
                if let base = CVPixelBufferGetBaseAddress(buffer) {
                    let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
                    memset(base, Int32((i * 8) % 255), bytesPerRow * height)
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                let pts = CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))
                adaptor.append(buffer, withPresentationTime: pts)
            }
        }
        input.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "Test", code: 1)
        }
    }
}
