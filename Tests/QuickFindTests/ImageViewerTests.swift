import AppKit
import CoreGraphics
import XCTest
@testable import QuickFind

final class ImageViewerTests: XCTestCase {

    private func makeRectImage(width: Int, height: Int) -> CGImage {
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
        ctx.setFillColor(CGColor(srgbRed: 0.25, green: 0.55, blue: 0.85, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    func testSupportedExtensionsIncludePSDAndWebP() {
        XCTAssertTrue(ImageViewerService.isSupportedImageURL(URL(fileURLWithPath: "/tmp/design.psd")))
        XCTAssertTrue(ImageViewerService.isSupportedImageURL(URL(fileURLWithPath: "/tmp/photo.WEBP")))
        XCTAssertTrue(ImageViewerService.isSupportedImageURL(URL(fileURLWithPath: "/tmp/hero.heic")))
        XCTAssertTrue(ImageViewerService.isSupportedImageURL(URL(fileURLWithPath: "/tmp/icon.svg")))
        XCTAssertTrue(ImageViewerService.isSupportedImageURL(URL(fileURLWithPath: "/tmp/next.avif")))
        XCTAssertFalse(ImageViewerService.isSupportedImageURL(URL(fileURLWithPath: "/tmp/readme.md")))
    }

    func testSiblingFolderIndexingNaturalSort() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-viewer-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let names = ["img10.png", "img2.png", "img1.psd", "notes.txt", ".hidden.png"]
        for n in names {
            try Data([0x01, 0x02]).write(to: dir.appendingPathComponent(n))
        }

        let target = dir.appendingPathComponent("img2.png")
        let indexed = ImageViewerService.indexSiblingImages(for: target)
        let sortedNames = indexed.urls.map(\.lastPathComponent)
        XCTAssertEqual(sortedNames, ["img1.psd", "img2.png", "img10.png"])
        XCTAssertEqual(indexed.currentIndex, 1)
    }

    func testColorGradingAndRotationAndResize() {
        let base = makeRectImage(width: 400, height: 200)
        var adj = ImageColorAdjustment(
            brightness: 0.15,
            contrast: 1.2,
            saturation: 1.3,
            exposure: 0.4,
            warmth: 0.25,
            rotationDegrees: 90,
            flipHorizontal: false,
            flipVertical: false
        )
        XCTAssertFalse(adj.isIdentity)

        let rotated = ImageViewerService.applyAdjustments(adj, to: base)
        XCTAssertEqual(rotated.width, 200)
        XCTAssertEqual(rotated.height, 400)

        let resizedByWidth = ImageViewerService.resizeImage(base, maxWidth: 100, scale: 1.0)
        XCTAssertEqual(resizedByWidth?.width, 100)
        XCTAssertEqual(resizedByWidth?.height, 50)

        let resizedByScale = ImageViewerService.resizeImage(base, maxWidth: nil, scale: 0.5)
        XCTAssertEqual(resizedByScale?.width, 200)
        XCTAssertEqual(resizedByScale?.height, 100)

        adj = ImageColorAdjustment()
        XCTAssertTrue(adj.isIdentity)
    }

    func testHexColorRoundTripAndFormatUTTypes() {
        let black = ImageViewerService.nsColor(fromHex: "#000000")
        XCTAssertEqual(ImageViewerService.hexString(from: black), "#000000")

        let custom = ImageViewerService.nsColor(fromHex: "#1A2B3C")
        XCTAssertEqual(ImageViewerService.hexString(from: custom), "#1A2B3C")

        XCTAssertEqual(AssociableImageFormat.psd.utType?.identifier, "com.adobe.photoshop-image")
        XCTAssertEqual(AssociableImageFormat.webp.utType?.identifier, "org.webmproject.webp")
        XCTAssertEqual(AssociableImageFormat.png.utType?.identifier, "public.png")
    }

    func testAdaptiveGridColumnCountScalesWithWidthAndMode() {
        let narrowSmall = ImageViewerService.adaptiveGridColumnCount(availableWidth: 500, mode: .small)
        let wideSmall = ImageViewerService.adaptiveGridColumnCount(availableWidth: 1200, mode: .small)
        XCTAssertGreaterThan(wideSmall, narrowSmall)

        let colsSmall = ImageViewerService.adaptiveGridColumnCount(availableWidth: 1000, mode: .small)
        let colsMedium = ImageViewerService.adaptiveGridColumnCount(availableWidth: 1000, mode: .medium)
        let colsLarge = ImageViewerService.adaptiveGridColumnCount(availableWidth: 1000, mode: .large)
        let colsList = ImageViewerService.adaptiveGridColumnCount(availableWidth: 1000, mode: .list)

        XCTAssertGreaterThan(colsSmall, colsMedium)
        XCTAssertGreaterThan(colsMedium, colsLarge)
        XCTAssertGreaterThanOrEqual(colsLarge, 2)
        XCTAssertEqual(colsList, 1)
    }

    func testReadGalleryItemMetadataIncludesFormatDimensionsAndDates() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-gallery-meta-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let img = makeRectImage(width: 320, height: 180)
        let pngData = try ImageExportService.encode(
            cgImage: img,
            options: ImageExportOptions(format: .png, mode: .original)
        )
        let fileURL = dir.appendingPathComponent("banner_01.png")
        try pngData.write(to: fileURL)

        let meta = ImageViewerService.readGalleryItemMetadata(url: fileURL, includeDimensions: true)
        XCTAssertEqual(meta.fileName, "banner_01.png")
        XCTAssertEqual(meta.formatLabel, "PNG")
        XCTAssertEqual(meta.pixelWidth, 320)
        XCTAssertEqual(meta.pixelHeight, 180)
        XCTAssertEqual(meta.formattedDimensions, "320 × 180")
        XCTAssertEqual(meta.fileSizeBytes, Int64(pngData.count))
        XCTAssertNotNil(meta.createdAt)
        XCTAssertNotNil(meta.modifiedAt)
        XCTAssertNotEqual(meta.formattedCreatedAt, "—")
    }

    @MainActor
    func testGalleryFilterAndSortByFormatAndName() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-gallery-sort-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let img = makeRectImage(width: 100, height: 100)
        let png = try ImageExportService.encode(cgImage: img, options: ImageExportOptions(format: .png, mode: .original))
        let jpg = try ImageExportService.encode(cgImage: img, options: ImageExportOptions(format: .jpg, mode: .original))
        let u1 = dir.appendingPathComponent("alpha.png")
        let u2 = dir.appendingPathComponent("beta.jpg")
        let u3 = dir.appendingPathComponent("gamma.png")
        try png.write(to: u1)
        try jpg.write(to: u2)
        try png.write(to: u3)

        let vm = ImageViewerViewModel()
        vm.openURL(u1)

        // Filter by format keyword
        vm.galleryFilterText = "jpg"
        let filtered = vm.filteredAndSortedGalleryEntries()
        XCTAssertEqual(filtered.map(\.url.lastPathComponent), ["beta.jpg"])

        // Clear filter and sort descending by name
        vm.galleryFilterText = ""
        vm.gallerySortField = .name
        vm.gallerySortAscending = false
        let desc = vm.filteredAndSortedGalleryEntries()
        XCTAssertEqual(desc.map(\.url.lastPathComponent), ["gamma.png", "beta.jpg", "alpha.png"])

        // Sort ascending by format (jpg before png)
        vm.gallerySortField = .format
        vm.gallerySortAscending = true
        let byFmt = vm.filteredAndSortedGalleryEntries()
        XCTAssertEqual(byFmt.first?.url.lastPathComponent, "beta.jpg")
    }

    func testSmallMediumLargeMonotonicSizingAcrossAllWidths() {
        for width in stride(from: CGFloat(340), through: CGFloat(2200), by: 20) {
            let colsSmall = ImageViewerService.adaptiveGridColumnCount(availableWidth: width, mode: .small)
            let colsMedium = ImageViewerService.adaptiveGridColumnCount(availableWidth: width, mode: .medium)
            let colsLarge = ImageViewerService.adaptiveGridColumnCount(availableWidth: width, mode: .large)

            XCTAssertGreaterThan(colsSmall, colsMedium, "Width \(width): small must have more columns than medium")
            XCTAssertGreaterThan(colsMedium, colsLarge, "Width \(width): medium must have more columns than large")

            let wSmall = ImageViewerService.adaptiveTileWidth(availableWidth: width, mode: .small, columnCount: colsSmall)
            let wMedium = ImageViewerService.adaptiveTileWidth(availableWidth: width, mode: .medium, columnCount: colsMedium)
            let wLarge = ImageViewerService.adaptiveTileWidth(availableWidth: width, mode: .large, columnCount: colsLarge)

            XCTAssertLessThan(wSmall, wMedium, "Width \(width): small tile must be strictly smaller than medium")
            XCTAssertLessThan(wMedium, wLarge, "Width \(width): medium tile must be strictly smaller than large")
            XCTAssertGreaterThanOrEqual(wMedium, wSmall * 1.35, "Width \(width): medium should be clearly larger than small (\(wSmall) vs \(wMedium))")
            XCTAssertGreaterThanOrEqual(wLarge, wMedium * 1.25, "Width \(width): large should be clearly larger than medium (\(wMedium) vs \(wLarge))")
        }
    }

    func testWaterfallColumnPackingPreservesAspectRatiosAndBalancesHeights() {
        let uWide = URL(fileURLWithPath: "/tmp/wide.jpg")     // 16:9 landscape
        let uSquare = URL(fileURLWithPath: "/tmp/square.jpg") // 1:1 square
        let uTall = URL(fileURLWithPath: "/tmp/tall.jpg")     // 9:16 portrait
        let uTall2 = URL(fileURLWithPath: "/tmp/tall2.jpg")   // 2:3 portrait
        let uWide2 = URL(fileURLWithPath: "/tmp/wide2.jpg")   // 3:2 landscape

        let ratios: [URL: CGFloat] = [
            uWide: 16.0 / 9.0,
            uSquare: 1.0,
            uTall: 9.0 / 16.0,
            uTall2: 2.0 / 3.0,
            uWide2: 3.0 / 2.0
        ]
        let entries: [(index: Int, url: URL)] = [
            (0, uWide), (1, uSquare), (2, uTall), (3, uTall2), (4, uWide2)
        ]

        let cols = ImageViewerService.buildWaterfallColumns(
            entries: entries,
            aspectRatioForURL: { ratios[$0] },
            columnCount: 3,
            innerImageWidth: 160,
            spacing: 10,
            footerHeight: 24
        )

        XCTAssertEqual(cols.count, 3)
        let flat = cols.flatMap { $0 }
        XCTAssertEqual(flat.count, 5)

        let hWide = flat.first(where: { $0.url == uWide })!.imageHeight
        let hSquare = flat.first(where: { $0.url == uSquare })!.imageHeight
        let hTall = flat.first(where: { $0.url == uTall })!.imageHeight

        XCTAssertLessThan(hWide, hSquare)
        XCTAssertLessThan(hSquare, hTall)
        XCTAssertEqual(hWide, round(160.0 / (16.0 / 9.0)))
        XCTAssertEqual(hSquare, 160)
        XCTAssertEqual(hTall, round(160.0 / (9.0 / 16.0)))
    }

    func testThumbnailPipelineL1L2CacheAndBatchMetadata() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-thumb-pipeline-\(UUID().uuidString)", isDirectory: true)
        let imgDir = root.appendingPathComponent("images", isDirectory: true)
        let cacheDir = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var urls: [URL] = []
        for i in 0..<12 {
            let w = (i % 3 == 0) ? 480 : ((i % 3 == 1) ? 300 : 240)
            let h = (i % 3 == 0) ? 270 : ((i % 3 == 1) ? 300 : 420)
            let cg = makeRectImage(width: w, height: h)
            let data = try ImageExportService.encode(cgImage: cg, options: ImageExportOptions(format: .jpg, mode: .compressed, quality: 0.85))
            let url = imgDir.appendingPathComponent(String(format: "photo_%02d.jpg", i))
            try data.write(to: url)
            urls.append(url)
        }

        // Parallel batch metadata
        let batchMeta = ImageViewerService.readGalleryMetadataBatch(urls: urls, includeDimensions: true)
        XCTAssertEqual(batchMeta.count, 12)
        XCTAssertEqual(batchMeta[urls[0]]?.pixelWidth, 480)
        XCTAssertEqual(batchMeta[urls[0]]?.pixelHeight, 270)
        XCTAssertEqual(batchMeta[urls[2]]?.pixelWidth, 240)
        XCTAssertEqual(batchMeta[urls[2]]?.pixelHeight, 420)

        // Isolated L1 + L2 Thumbnail Pipeline
        let pipeline = ImageThumbnailPipeline(diskCacheDirectory: cacheDir)
        let firstThumb = await pipeline.loadThumbnail(for: urls[0], maxPixelSize: 160)
        XCTAssertNotNil(firstThumb)

        // L1 synchronous memory hit
        XCTAssertNotNil(pipeline.cachedThumbnail(for: urls[0], maxPixelSize: 160))
        XCTAssertNotNil(pipeline.cachedAspectRatio(for: urls[0]))

        // Give async L2 disk write a brief moment, then clear RAM and verify L2 disk reload works
        try? await Task.sleep(nanoseconds: 200_000_000)
        pipeline.clearMemoryCaches()
        XCTAssertNil(pipeline.cachedThumbnail(for: urls[0], maxPixelSize: 160))

        let reloadedFromDisk = await pipeline.loadThumbnail(for: urls[0], maxPixelSize: 160)
        XCTAssertNotNil(reloadedFromDisk)
        XCTAssertNotNil(pipeline.cachedThumbnail(for: urls[0], maxPixelSize: 160))

        // Invalidation evicts L1 cache cleanly
        pipeline.invalidate(url: urls[0])
        XCTAssertNil(pipeline.cachedThumbnail(for: urls[0], maxPixelSize: 160))
    }

    @MainActor
    func testNativeGalleryCollectionLayout5000ItemsInstantSwitching() {
        let layout = GalleryCollectionLayout()
        layout.itemCount = 5000
        layout.aspectRatioProvider = { idx in
            switch idx % 3 {
            case 0: return 16.0 / 9.0
            case 1: return 1.0
            default: return 9.0 / 16.0
            }
        }

        let start = CFAbsoluteTimeGetCurrent()
        let configs: [(ImageThumbnailDisplayMode, ImageGalleryLayoutStyle)] = [
            (.small, .square),
            (.medium, .square),
            (.large, .square),
            (.medium, .waterfall),
            (.small, .waterfall),
            (.list, .square)
        ]

        var tileWidths: [ImageThumbnailDisplayMode: CGFloat] = [:]
        for (mode, style) in configs {
            layout.displayMode = mode
            layout.layoutStyle = style
            layout.prepareFrames(forWidth: 1000)
            if style == .square && mode.isGrid {
                tileWidths[mode] = layout.lastTileWidth
            }
            // Spatial bucket lookup for a single 800pt viewport should return only a tiny visible slice
            let visible = layout.layoutAttributesForElements(in: NSRect(x: 0, y: 2000, width: 1000, height: 800))
            XCTAssertFalse(visible.isEmpty)
            XCTAssertLessThan(visible.count, 260)
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        XCTAssertLessThan(tileWidths[.small]!, tileWidths[.medium]!)
        XCTAssertLessThan(tileWidths[.medium]!, tileWidths[.large]!)
        // All 6 full layout passes over 5,000 items should finish well under 250ms even in Debug builds
        XCTAssertLessThan(elapsedMs, 250.0, "6 layout switches for 5000 items took \(elapsedMs) ms")
    }

    func testDockVisibilityModesControlDockAndCmdTabPolicy() {
        XCTAssertTrue(DockVisibilityMode.whenWindowOpen.shouldShowInDockAndSwitcher(windowVisible: true))
        XCTAssertFalse(DockVisibilityMode.whenWindowOpen.shouldShowInDockAndSwitcher(windowVisible: false))

        XCTAssertTrue(DockVisibilityMode.always.shouldShowInDockAndSwitcher(windowVisible: true))
        XCTAssertTrue(DockVisibilityMode.always.shouldShowInDockAndSwitcher(windowVisible: false))

        XCTAssertFalse(DockVisibilityMode.menuBarOnly.shouldShowInDockAndSwitcher(windowVisible: true))
        XCTAssertFalse(DockVisibilityMode.menuBarOnly.shouldShowInDockAndSwitcher(windowVisible: false))
    }

    @MainActor
    func testWindowNormalLevelUnboundedResizeAndMaximizePreservedAcrossTabSwitches() {
        let panel = FloatingSearchPanel(contentView: NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 600)))
        XCTAssertEqual(panel.level, .normal)
        XCTAssertTrue(panel.styleMask.contains(.resizable))
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenPrimary))
        XCTAssertFalse(panel.standardWindowButton(.zoomButton)?.isHidden ?? true)
        XCTAssertGreaterThan(panel.maxSize.width, 100_000)
        XCTAssertGreaterThan(panel.maxSize.height, 100_000)

        // Maximize to full constrained visible screen edge-to-edge (works on primary AND secondary monitors!)
        panel.toggleZoomWorkspace()
        let maximizedFrame = panel.frame
        XCTAssertTrue(panel.isWindowMaximized)
        if let screen = panel.screen ?? NSScreen.main {
            let expected = panel.constrainFrameRect(screen.visibleFrame, to: screen)
            XCTAssertEqual(maximizedFrame.width, expected.width, accuracy: 4.0)
            XCTAssertEqual(maximizedFrame.height, expected.height, accuracy: 4.0)
        }

        // Switching from Search -> Viewer -> Capture -> Search must NOT shrink the maximized window!
        panel.applyWindowStyle(for: .viewer, animateResize: false)
        XCTAssertEqual(panel.frame.size.width, maximizedFrame.size.width, accuracy: 2.0)
        XCTAssertEqual(panel.frame.size.height, maximizedFrame.size.height, accuracy: 2.0)
        XCTAssertTrue(panel.isWindowMaximized)
        XCTAssertEqual(panel.level, .normal)

        panel.applyWindowStyle(for: .search, animateResize: false)
        XCTAssertEqual(panel.frame.size.width, maximizedFrame.size.width, accuracy: 2.0)
        XCTAssertEqual(panel.frame.size.height, maximizedFrame.size.height, accuracy: 2.0)
        XCTAssertEqual(panel.level, .normal)
    }
}
