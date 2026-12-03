import XCTest
@testable import QuickFind

final class DirectPathResolverTests: XCTestCase {
    func testDirectUnindexedTempFileAndModifiers() throws {
        // Create a deep nested directory under /private/tmp (outside ~/ indexed root)
        let nestedDir = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("qf-direct-test-\(UUID().uuidString)")
            .appendingPathComponent("workspace-abc")
            .appendingPathComponent("scratchpad", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        defer {
            let top = nestedDir.deletingLastPathComponent().deletingLastPathComponent()
            try? FileManager.default.removeItem(at: top)
        }

        let mdFile = nestedDir.appendingPathComponent("galaxy-experience.md")
        try "# Experience Notes\n".write(to: mdFile, atomically: true, encoding: .utf8)

        // Create a FileIndex whose root does NOT contain /private/tmp
        let emptyRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("qf-empty-root-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: emptyRoot) }

        let index = FileIndex(config: IndexConfig(
            roots: [emptyRoot.path],
            excludedNames: [],
            excludedSubpaths: [],
            includeHiddenFiles: false
        ))

        // 1) Exact path lookup finds the unindexed /private/tmp/... file as #1 result
        let exactExp = expectation(description: "Finds exact unindexed /private/tmp file")
        final class Box: @unchecked Sendable { var value: String? }
        let firstMatchBox = Box()
        index.search(query: mdFile.path, options: SearchOptions()) { outcome in
            firstMatchBox.value = outcome.matches.first?.entry.path
            exactExp.fulfill()
        }
        wait(for: [exactExp], timeout: 3.0)
        XCTAssertEqual(firstMatchBox.value, mdFile.path)

        // 2) Supports quotes, file:// URI, :line suffix, U+2011 hyphens, and terminal hard-wrapped newlines
        let mid = mdFile.path.index(mdFile.path.startIndex, offsetBy: mdFile.path.count / 2)
        let wrappedPath = String(mdFile.path[..<mid]) + "\n  " + String(mdFile.path[mid...])
        let decorated = "\"file://\(wrappedPath.replacingOccurrences(of: "-", with: "\u{2011}")):42\""
        let res = DirectPathResolver.resolve(rawQuery: decorated, options: SearchOptions())
        XCTAssertEqual(res?.matches.first?.entry.path, mdFile.path)

        // 3) Partial filename prefix inside unindexed parent directory completes cleanly
        let partialQuery = nestedDir.path + "/galaxy"
        let partialRes = DirectPathResolver.resolve(rawQuery: partialQuery, options: SearchOptions())
        XCTAssertEqual(partialRes?.matches.first?.entry.path, mdFile.path)

        // 4) If the target file is deleted, falls back to nearest existing ancestor directory
        try FileManager.default.removeItem(at: mdFile)
        let missingFile = nestedDir.appendingPathComponent("deleted-note.md").path
        let fallbackRes = DirectPathResolver.resolve(rawQuery: missingFile, options: SearchOptions())
        XCTAssertEqual(fallbackRes?.matches.first?.entry.path, nestedDir.path)
        XCTAssertTrue(fallbackRes?.noticeMessage?.contains("不存在") ?? false)
    }
}
