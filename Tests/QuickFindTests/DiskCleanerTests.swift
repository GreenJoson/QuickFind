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
}
