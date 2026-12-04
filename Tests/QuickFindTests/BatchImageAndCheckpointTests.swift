import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import QuickFind

final class BatchImageAndCheckpointTests: XCTestCase {

    // MARK: - Helpers

    private func makeSyntheticCGImage(width: Int, height: Int) -> CGImage {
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
        // Draw smooth multi-color gradient + geometric shapes to simulate a real image
        for y in stride(from: 0, to: height, by: 4) {
            let t = CGFloat(y) / CGFloat(max(1, height))
            ctx.setFillColor(CGColor(red: 0.1 + 0.7 * t, green: 0.25 + 0.5 * (1 - t), blue: 0.65, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: y, width: width, height: 4))
        }
        ctx.setFillColor(CGColor(red: 0.95, green: 0.8, blue: 0.2, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        return ctx.makeImage()!
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    // MARK: - 1. Batch Rename Variable & Two-Phase Swap Tests

    func testBatchRenameVariablesAndDimensions() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-batch-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let imgA = makeSyntheticCGImage(width: 120, height: 80)
        let imgB = makeSyntheticCGImage(width: 240, height: 160)
        let urlA = tmpDir.appendingPathComponent("hero_banner.png")
        let urlB = tmpDir.appendingPathComponent("hero_icon.png")
        try writePNG(imgA, to: urlA)
        try writePNG(imgB, to: urlB)

        let fixedDate = Date(timeIntervalSince1970: 1_764_892_800) // deterministic date
        let cfg = BatchRenameConfig(
            pattern: "{name}_{w}x{h}_{n:03}",
            startNumber: 1,
            step: 1,
            findText: "hero_",
            replaceText: "asset_",
            caseMode: .keep
        )

        let preview = BatchImageEngine.previewRename(urls: [urlA, urlB], config: cfg, referenceDate: fixedDate)
        XCTAssertEqual(preview.count, 2)
        XCTAssertFalse(preview[0].hasConflict)
        XCTAssertFalse(preview[1].hasConflict)
        XCTAssertEqual(preview[0].newName, "asset_banner_120x80_001.png")
        XCTAssertEqual(preview[1].newName, "asset_icon_240x160_002.png")

        let result = BatchImageEngine.executeBatchRename(rows: preview)
        XCTAssertEqual(result.renamedPairs.count, 2)
        XCTAssertTrue(result.errors.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("asset_banner_120x80_001.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("asset_icon_240x160_002.png").path))
    }

    func testBatchRenameTwoPhaseSwapWithoutCollision() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-swap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let url1 = tmpDir.appendingPathComponent("1.png")
        let url2 = tmpDir.appendingPathComponent("2.png")
        try Data("FIRST".utf8).write(to: url1)
        try Data("SECOND".utf8).write(to: url2)

        // Swap names: [url2, url1] -> "{n}" => url2 becomes 1.png, url1 becomes 2.png!
        let rows = BatchImageEngine.previewRename(urls: [url2, url1], config: BatchRenameConfig(pattern: "{n}", startNumber: 1))
        XCTAssertFalse(rows[0].hasConflict)
        XCTAssertFalse(rows[1].hasConflict)

        let res = BatchImageEngine.executeBatchRename(rows: rows)
        XCTAssertEqual(res.renamedPairs.count, 2)
        XCTAssertTrue(res.errors.isEmpty)
        XCTAssertEqual(try String(contentsOf: url1, encoding: .utf8), "SECOND")
        XCTAssertEqual(try String(contentsOf: url2, encoding: .utf8), "FIRST")
    }

    // MARK: - 2. Batch Resize Math Tests (Percentage + Aspect-Locked + Free Custom)

    func testComputeTargetSizePercentagePresetsAndCustom() {
        for (pct, expectedW, expectedH) in [(95.0, 475, 475), (50.0, 250, 250), (20.0, 100, 100), (10.0, 50, 50), (33.0, 165, 165)] {
            let cfg = BatchResizeConfig(mode: .percentage, percentage: pct)
            let dims = BatchImageEngine.computeTargetSize(originalWidth: 500, originalHeight: 500, config: cfg)
            XCTAssertEqual(dims.width, expectedW, "pct=\(pct)")
            XCTAssertEqual(dims.height, expectedH, "pct=\(pct)")
        }
    }

    func testComputeTargetSizeCustomAspectLockedAndUnlocked() {
        // Aspect locked: 500x500 changing width 500 -> 250 yields 250x250!
        let lockedSquare = BatchResizeConfig(
            mode: .customPixels,
            customWidth: 250,
            customHeight: 999, // ignored because anchorAxis == .width & lockAspectRatio == true
            lockAspectRatio: true,
            anchorAxis: .width
        )
        let sq = BatchImageEngine.computeTargetSize(originalWidth: 500, originalHeight: 500, config: lockedSquare)
        XCTAssertEqual(sq.width, 250)
        XCTAssertEqual(sq.height, 250)

        // Aspect locked on 1000x500 image: width 250 -> 250x125
        let rect = BatchImageEngine.computeTargetSize(originalWidth: 1000, originalHeight: 500, config: lockedSquare)
        XCTAssertEqual(rect.width, 250)
        XCTAssertEqual(rect.height, 125)

        // Aspect locked anchored on height: 1000x500 height 250 -> 500x250
        let lockedHeight = BatchResizeConfig(
            mode: .customPixels,
            customWidth: 999,
            customHeight: 250,
            lockAspectRatio: true,
            anchorAxis: .height
        )
        let rectH = BatchImageEngine.computeTargetSize(originalWidth: 1000, originalHeight: 500, config: lockedHeight)
        XCTAssertEqual(rectH.width, 500)
        XCTAssertEqual(rectH.height, 250)

        // Aspect UNLOCKED: exact custom W x H (non-proportional)
        let unlocked = BatchResizeConfig(
            mode: .customPixels,
            customWidth: 250,
            customHeight: 100,
            lockAspectRatio: false
        )
        let custom = BatchImageEngine.computeTargetSize(originalWidth: 500, originalHeight: 500, config: unlocked)
        XCTAssertEqual(custom.width, 250)
        XCTAssertEqual(custom.height, 100)
    }

    func testResizeImageExactNonProportional() {
        let src = makeSyntheticCGImage(width: 200, height: 200)
        let out = ImageViewerService.resizeImageExact(src, targetWidth: 100, targetHeight: 40)
        XCTAssertNotNil(out)
        XCTAssertEqual(out?.width, 100)
        XCTAssertEqual(out?.height, 40)
    }

    // MARK: - 3. Smart Optimal-Algorithm Compression Tests

    func testSmartOptimalAlgorithmCompressionReducesSize() throws {
        let img = makeSyntheticCGImage(width: 320, height: 240)
        let baselinePNG = try ImageExportService.encode(
            cgImage: img,
            options: ImageExportOptions(format: .png, mode: .original)
        )

        let autoCfg = BatchCompressConfig(
            outputFormat: .autoSmallest,
            quality: 0.78,
            lossless: false
        )
        let bestAuto = try BatchImageEngine.compressBestAlgorithm(
            cgImage: img,
            originalExtension: "png",
            config: autoCfg
        )
        XCTAssertFalse(bestAuto.data.isEmpty)
        XCTAssertFalse(bestAuto.algorithmName.isEmpty)
        XCTAssertLessThan(bestAuto.data.count, baselinePNG.count)

        let jpgCfg = BatchCompressConfig(outputFormat: .jpg, quality: 0.80, lossless: false)
        let bestJPG = try BatchImageEngine.compressBestAlgorithm(
            cgImage: img,
            originalExtension: "jpg",
            config: jpgCfg
        )
        XCTAssertEqual(bestJPG.fileExtension, "jpg")
        XCTAssertFalse(bestJPG.data.isEmpty)
    }

    // MARK: - 4. FSEvents Checkpoint & DiskCleaner Symlink Safety Tests

    func testFSEventsKernelEventIdPositive() {
        let evId = FSEventsWatcher.currentKernelEventId()
        XCTAssertGreaterThan(evId, 0)
    }

    func testDiskCleanerAllowsLeafSymlinkUnlinkButBlocksParentSymlinkEscape() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let sandboxDir = URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Caches/QuickFindUnitTest_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandboxDir) }

        // 1. Leaf symlink inside allowed directory can be safely unlinked without following target
        let targetFile = sandboxDir.appendingPathComponent("real_target.txt")
        try Data("keep".utf8).write(to: targetFile)
        let leafLink = sandboxDir.appendingPathComponent("leaf_link.txt")
        try FileManager.default.createSymbolicLink(atPath: leafLink.path, withDestinationPath: targetFile.path)

        let res1 = DiskCleanerEngine.shared.executeClean(
            targets: [(leafLink.path, 16, false)],
            permanent: true,
            allowAdminPrivilegeFallback: false
        )
        XCTAssertTrue(res1.errors.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leafLink.path))
        // Target file must still be untouched!
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetFile.path))

        // 2. Parent directory symlink escape MUST still be blocked!
        let dirLink = sandboxDir.appendingPathComponent("dir_link")
        try FileManager.default.createSymbolicLink(atPath: dirLink.path, withDestinationPath: "/tmp")
        let escapedChild = dirLink.appendingPathComponent("should_not_delete.txt").path
        let res2 = DiskCleanerEngine.shared.executeClean(
            targets: [(escapedChild, 16, false)],
            permanent: true,
            allowAdminPrivilegeFallback: false
        )
        XCTAssertFalse(res2.errors.isEmpty)
        XCTAssertTrue(res2.removedPaths.isEmpty)
    }

    // MARK: - 5. Codex Audit Hardening Tests (Single-pass Token, Strict Lossless/Format, APFS Overwrite, Checkpoint, App Priority, Multi-AI, L10n)

    func testBatchRenameSinglePassDoesNotDoubleInterpolateFilenameTokens() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-token-\(UUID().uuidString)", isDirectory: true)
        let tricky = tmpDir.appendingPathComponent("backup_{date}_{n}.png")
        let rows = BatchImageEngine.previewRename(
            urls: [tricky],
            config: BatchRenameConfig(pattern: "{name}_{n:03}", startNumber: 7)
        )
        XCTAssertEqual(rows.count, 1)
        // Literal "{date}" and "{n}" inside original filename MUST stay intact!
        XCTAssertEqual(rows[0].newName, "backup_{date}_{n}_007.png")
    }

    func testStrictKeepOriginalAndLosslessValidation() {
        let img = makeSyntheticCGImage(width: 100, height: 100)

        // Keep original must NOT silently flatten PSD into PNG/JPG
        let psdCfg = BatchCompressConfig(outputFormat: .keepOriginal, quality: 0.80, lossless: false)
        XCTAssertThrowsError(try BatchImageEngine.compressBestAlgorithm(cgImage: img, originalExtension: "psd", config: psdCfg))

        // Lossless mode must reject JPG explicitly
        let losslessJPG = BatchCompressConfig(outputFormat: .jpg, quality: 1.0, lossless: true)
        XCTAssertThrowsError(try BatchImageEngine.compressBestAlgorithm(cgImage: img, originalExtension: "jpg", config: losslessJPG))
    }

    func testBatchOverwriteCaseInsensitiveSameInodePreservesOutput() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-apfs-case-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let img = makeSyntheticCGImage(width: 160, height: 120)
        let jpgData = try ImageExportService.encode(cgImage: img, options: ImageExportOptions(format: .jpg, mode: .original))
        let upperURL = tmpDir.appendingPathComponent("Photo.JPG")
        try jpgData.write(to: upperURL)

        let cfg = BatchCompressConfig(
            resize: BatchResizeConfig(mode: .percentage, percentage: 50),
            outputFormat: .jpg,
            quality: 0.75,
            lossless: false,
            destination: .overwriteOriginal,
            preventBloat: false
        )
        let summary = await BatchImageEngine.runBatchProcess(urls: [upperURL], config: cfg) { _, _, _ in }
        XCTAssertEqual(summary.successCount, 1)
        XCTAssertEqual(summary.failureCount, 0)
        let outURL = try XCTUnwrap(summary.items.first?.outputURL)
        // Must NOT have deleted the newly written file on case-insensitive APFS!
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))
    }

    func testFileIndexCheckpointPersistenceAndTruncationRejection() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-idx-root-\(UUID().uuidString)", isDirectory: true)
        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-idx-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootDir)
            try? FileManager.default.removeItem(at: cacheDir)
        }

        try Data("hello".utf8).write(to: rootDir.appendingPathComponent("alpha_test.txt"))
        let cfg = IndexConfig(roots: [rootDir.path], excludedNames: [], excludedSubpaths: [], includeHiddenFiles: false)

        let idx1 = FileIndex(config: cfg, cacheDirectory: cacheDir)
        let scanDone = expectation(description: "initial scan completes")
        idx1.onStatsChanged = { stats in
            if !stats.isIndexing && stats.count > 0 {
                scanDone.fulfill()
            }
        }
        idx1.start(autoReindexMinutes: 0)
        wait(for: [scanDone], timeout: 5.0)
        idx1.flushCacheSynchronously()

        let binURL = cacheDir.appendingPathComponent("index_v1.bin")
        let metaURL = cacheDir.appendingPathComponent("index_meta.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: binURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: metaURL.path))

        // Corrupt/truncate index_v1.bin and ensure a fresh FileIndex rejects truncated data and cleanly rebuilds
        var binData = try Data(contentsOf: binURL)
        if binData.count > 12 {
            binData.removeLast(5)
            try binData.write(to: binURL)
        }
        let idx2 = FileIndex(config: cfg, cacheDirectory: cacheDir)
        let rebuildDone = expectation(description: "rebuilds after corrupted cache")
        idx2.onStatsChanged = { stats in
            if !stats.isIndexing && stats.count > 0 {
                rebuildDone.fulfill()
            }
        }
        idx2.start(autoReindexMinutes: 0)
        wait(for: [rebuildDone], timeout: 5.0)
        idx2.flushCacheSynchronously()
    }

    func testApplicationLauncherPriorityAndChineseAliasMatching() throws {
        let query = try CompiledQuery.compile(rawQuery: "antigravity", options: SearchOptions())
        let appEntry = FileEntry(
            path: "/Applications/Antigravity.app",
            name: "Antigravity.app",
            parentPath: "/Applications",
            isDirectory: true,
            size: 0,
            modifiedAt: 0
        )
        let folderEntry = FileEntry(
            path: "/Users/demo/Projects/orca/src/main/antigravity",
            name: "antigravity",
            parentPath: "/Users/demo/Projects/orca/src/main",
            isDirectory: true,
            size: 0,
            modifiedAt: 0
        )

        let appMatch = try XCTUnwrap(query.match(entry: appEntry, options: SearchOptions()))
        let folderMatch = try XCTUnwrap(query.match(entry: folderEntry, options: SearchOptions()))
        XCTAssertGreaterThan(appMatch.0, folderMatch.0, "Applications MUST rank strictly above regular files/folders")

        // Localized Chinese alias matching: "微信" matches WeChat.app
        let cnQuery = try CompiledQuery.compile(rawQuery: "微信", options: SearchOptions())
        let wechatApp = FileEntry(
            path: "/Applications/WeChat.app",
            name: "WeChat.app",
            parentPath: "/Applications",
            isDirectory: true,
            size: 0,
            modifiedAt: 0,
            aliasName: "微信"
        )
        XCTAssertNotNil(cnQuery.match(entry: wechatApp, options: SearchOptions()))
    }

    func testMultiProviderAIPresetsAndLocalization() {
        let ids = Set(AIProviderPreset.all.map(\.id))
        XCTAssertTrue(ids.contains("groq"))
        XCTAssertTrue(ids.contains("deepseek"))
        XCTAssertTrue(ids.contains("siliconflow"))
        XCTAssertTrue(ids.contains("qwen"))
        XCTAssertTrue(ids.contains("zhipu"))
        XCTAssertTrue(ids.contains("moonshot"))
        XCTAssertTrue(ids.contains("volcengine"))
        XCTAssertTrue(ids.contains("openrouter"))
        XCTAssertTrue(ids.contains("openai"))
        XCTAssertTrue(ids.contains("gemini"))
        XCTAssertTrue(ids.contains("ollama"))
        XCTAssertTrue(ids.contains("custom"))

        XCTAssertEqual(L10n.translate("文件搜索", to: .en), "File Search")
        XCTAssertEqual(L10n.translate("文件搜索", to: .zhHant), "檔案搜尋")
        XCTAssertEqual(L10n.translate("文件搜索", to: .ja), "ファイル検索")
        XCTAssertEqual(L10n.translate("文件搜索", to: .zhHans), "文件搜索")
    }
}
