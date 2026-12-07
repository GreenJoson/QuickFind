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
}
