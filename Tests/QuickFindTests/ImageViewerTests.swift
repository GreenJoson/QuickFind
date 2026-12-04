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
}
