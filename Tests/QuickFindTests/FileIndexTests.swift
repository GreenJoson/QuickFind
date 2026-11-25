import XCTest
@testable import QuickFind

final class FileIndexTests: XCTestCase {
    func testSearchFiltersAndPrunesDeletedFilesImmediately() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickFindTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let keepFile = tmpDir.appendingPathComponent("alpha_keep.txt")
        let deleteFile = tmpDir.appendingPathComponent("alpha_temp.txt")
        try "keep".write(to: keepFile, atomically: true, encoding: .utf8)
        try "temp".write(to: deleteFile, atomically: true, encoding: .utf8)

        let config = IndexConfig(
            roots: [tmpDir.path],
            excludedNames: [],
            excludedSubpaths: [],
            includeHiddenFiles: true
        )
        let index = FileIndex(config: config)

        // Wait for initial scan
        let indexedExp = expectation(description: "Initial index scan completes")
        index.onStatsChanged = { stats in
            if !stats.isIndexing && stats.count >= 2 {
                indexedExp.fulfill()
            }
        }
        index.rebuildIndex()
        wait(for: [indexedExp], timeout: 5.0)
        index.onStatsChanged = nil

        // Delete one file directly on disk (simulating deletion outside FSEvents)
        try FileManager.default.removeItem(at: deleteFile)

        // Search must NOT return the deleted ghost file, and should auto-prune it
        let searchExp = expectation(description: "Search returns only existing file")
        var foundNames: [String] = []
        index.search(query: "^alpha.*\\.txt$", options: SearchOptions()) { outcome in
            foundNames = outcome.matches.map(\.entry.name)
            searchExp.fulfill()
        }
        wait(for: [searchExp], timeout: 5.0)

        XCTAssertEqual(foundNames, ["alpha_keep.txt"])
        XCTAssertNil(index.entry(for: deleteFile.path), "Deleted file should be pruned from in-memory index")
    }

    func testFSEventsPicksUpNewlyCreatedIPAWithinHalfSecond() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickFindLiveTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let config = IndexConfig(
            roots: [tmpDir.path],
            excludedNames: [],
            excludedSubpaths: [],
            includeHiddenFiles: false
        )
        let index = FileIndex(config: config)
        index.start(autoReindexMinutes: 0)

        // Give watcher 0.3s to attach, then create a brand-new .ipa file
        Thread.sleep(forTimeInterval: 0.35)
        let newIPA = tmpDir.appendingPathComponent("DemoApp-iOS-1.1.17.ipa")
        try Data("ipa-payload".utf8).write(to: newIPA)

        // Wait ~0.6s for FSEvents (0.2s latency) to deliver and index it
        Thread.sleep(forTimeInterval: 0.65)

        // Also test matching with U+2011 non-breaking hyphen (commonly copied from LLM chats!)
        let searchExp = expectation(description: "New IPA is immediately searchable via FSEvents")
        let pastedWithNonBreakingHyphen = "DemoApp\u{2011}iOS\u{2011}1.1.17.ipa"
        var matched: [String] = []
        index.search(query: pastedWithNonBreakingHyphen, options: SearchOptions()) { outcome in
            matched = outcome.matches.map(\.entry.name)
            searchExp.fulfill()
        }
        wait(for: [searchExp], timeout: 3.0)
        XCTAssertEqual(matched, ["DemoApp-iOS-1.1.17.ipa"])
    }
}
