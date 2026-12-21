import XCTest
@testable import QuickFind

final class DiskCleanerTests: XCTestCase {
    func testLargeFileCategoryClassification() {
        XCTAssertEqual(LargeFileCategory.classify(filename: "DemoApp-release-1.apk"), .installers)
        XCTAssertEqual(LargeFileCategory.classify(filename: "Installer.dmg"), .installers)
        XCTAssertEqual(LargeFileCategory.classify(filename: "archive.tar.gz"), .archives)
        XCTAssertEqual(LargeFileCategory.classify(filename: "demo.mp4"), .videos)
        XCTAssertEqual(LargeFileCategory.classify(filename: "java_error.hprof"), .dumpsAndDB)
    }

    func testAllocatedSizeAndSafeCleanGuardrail() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickFindCleanerTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let file = tmpDir.appendingPathComponent("cache.bin")
        let payload = Data(repeating: 0xAB, count: 64 * 1024)
        try payload.write(to: file)

        let sz = DiskCleanerEngine.allocatedSize(ofPath: tmpDir.path)
        XCTAssertGreaterThan(sz, 0)

        // Critical root paths MUST be blocked by safety guardrail
        let blocked = DiskCleanerEngine.shared.executeClean(
            targets: [
                ("/", 1000, false),
                ("/Applications", 1000, false),
                (NSHomeDirectory(), 1000, false),
                (NSHomeDirectory() + "/.ssh", 1000, false)
            ],
            permanent: true
        )
        XCTAssertTrue(blocked.removedPaths.isEmpty)
        XCTAssertEqual(blocked.errors.count, 4)
    }

    func testPrivilegedAppAllowlistAndRelativeParsing() {
        // Direct top-level /Applications/*.app
        let top = DiskCleanerEngine.privilegedAppRelativeComponents("/Applications/WeChat.app")
        XCTAssertNil(top?.folder)
        XCTAssertEqual(top?.appName, "WeChat.app")

        // One-level vendor subfolder (e.g. Adobe Photoshop 2026)
        let nested = DiskCleanerEngine.privilegedAppRelativeComponents("/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app")
        XCTAssertEqual(nested?.folder, "Adobe Photoshop 2026")
        XCTAssertEqual(nested?.appName, "Adobe Photoshop 2026.app")

        // Disallowed paths
        XCTAssertNil(DiskCleanerEngine.privilegedAppRelativeComponents("/Applications/Utilities/Terminal.app"))
        XCTAssertNil(DiskCleanerEngine.privilegedAppRelativeComponents("/Applications/Outer.app/Inner.app"))
        XCTAssertNil(DiskCleanerEngine.privilegedAppRelativeComponents("/Applications/A/B/App.app"))
        XCTAssertNil(DiskCleanerEngine.privilegedAppRelativeComponents("/Applications/../Evil.app"))
        XCTAssertNil(DiskCleanerEngine.privilegedAppRelativeComponents("/Applications/Adobe Photoshop 2026/not-an-app"))
        XCTAssertNil(DiskCleanerEngine.privilegedAppRelativeComponents("/Applications//App.app"))

        // Relative entry + inode spec parsing
        let parsedTop = DiskCleanerEngine.parsePrivilegedRelativeEntry(relPath: "WeChat.app", expectedIdSpec: "16777234:123456")
        XCTAssertNil(parsedTop?.folder)
        XCTAssertNil(parsedTop?.expectedFolderId)
        XCTAssertEqual(parsedTop?.appName, "WeChat.app")
        XCTAssertEqual(parsedTop?.expectedAppId, "16777234:123456")

        let parsedNested = DiskCleanerEngine.parsePrivilegedRelativeEntry(
            relPath: "Adobe Photoshop 2026/Adobe Photoshop 2026.app",
            expectedIdSpec: "16777234:111/16777234:222"
        )
        XCTAssertEqual(parsedNested?.folder, "Adobe Photoshop 2026")
        XCTAssertEqual(parsedNested?.expectedFolderId, "16777234:111")
        XCTAssertEqual(parsedNested?.appName, "Adobe Photoshop 2026.app")
        XCTAssertEqual(parsedNested?.expectedAppId, "16777234:222")

        // Mismatched or malformed inode specs MUST be rejected
        XCTAssertNil(DiskCleanerEngine.parsePrivilegedRelativeEntry(
            relPath: "Adobe Photoshop 2026/Adobe Photoshop 2026.app",
            expectedIdSpec: "16777234:111"
        ))
        XCTAssertNil(DiskCleanerEngine.parsePrivilegedRelativeEntry(
            relPath: "WeChat.app",
            expectedIdSpec: "16777234:111/16777234:222"
        ))
        XCTAssertNil(DiskCleanerEngine.parsePrivilegedRelativeEntry(
            relPath: "WeChat.app",
            expectedIdSpec: "bad:ino"
        ))
        XCTAssertNil(DiskCleanerEngine.parsePrivilegedRelativeEntry(
            relPath: "/Applications/WeChat.app",
            expectedIdSpec: "16777234:111"
        ))
        XCTAssertNil(DiskCleanerEngine.parsePrivilegedRelativeEntry(
            relPath: "Utilities/Terminal.app",
            expectedIdSpec: "16777234:111/16777234:222"
        ))
    }
}
