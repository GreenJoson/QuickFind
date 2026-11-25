import XCTest
@testable import QuickFind

final class QueryMatcherTests: XCTestCase {
    private let sampleEntries: [FileEntry] = [
        FileEntry(path: "/Users/test/notes/xx.txt", name: "xx.txt", parentPath: "/Users/test/notes", isDirectory: false, size: 120, modifiedAt: 1000),
        FileEntry(path: "/Users/test/notes/my_xx.txt", name: "my_xx.txt", parentPath: "/Users/test/notes", isDirectory: false, size: 220, modifiedAt: 1001),
        FileEntry(path: "/Users/test/notes/xx_report_1.txt", name: "xx_report_1.txt", parentPath: "/Users/test/notes", isDirectory: false, size: 320, modifiedAt: 1002),
        FileEntry(path: "/Users/test/Projects/QuickFind/README.md", name: "README.md", parentPath: "/Users/test/Projects/QuickFind", isDirectory: false, size: 500, modifiedAt: 1003),
        FileEntry(path: "/Users/test/Projects/QuickFind/Package.swift", name: "Package.swift", parentPath: "/Users/test/Projects/QuickFind", isDirectory: false, size: 600, modifiedAt: 1004),
        FileEntry(path: "/Users/test/Projects/QuickFind", name: "QuickFind", parentPath: "/Users/test/Projects", isDirectory: true, size: 0, modifiedAt: 1005),
        FileEntry(path: "/Users/test/Pictures/sanji_01.png", name: "sanji_01.png", parentPath: "/Users/test/Pictures", isDirectory: false, size: 4096, modifiedAt: 1006),
        FileEntry(path: "/Users/test/Pictures/SANJI_backup.jpg", name: "SANJI_backup.jpg", parentPath: "/Users/test/Pictures", isDirectory: false, size: 4096, modifiedAt: 1007)
    ]

    private func matchedNames(_ query: String, options: SearchOptions = SearchOptions()) throws -> [String] {
        let compiled = try CompiledQuery.compile(rawQuery: query, options: options)
        return sampleEntries
            .compactMap { entry -> (String, Int)? in
                guard let (score, _) = compiled.match(entry: entry, options: options) else { return nil }
                return (entry.name, score)
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    func testPlainSubstringAndExactRanking() throws {
        let names = try matchedNames("xx.txt")
        XCTAssertEqual(names, ["xx.txt", "my_xx.txt"])
    }

    func testWildcardGlob() throws {
        let txtFiles = try matchedNames("*.txt")
        XCTAssertEqual(Set(txtFiles), ["xx.txt", "my_xx.txt", "xx_report_1.txt"])

        let singleChar = try matchedNames("xx_report_?.txt")
        XCTAssertEqual(singleChar, ["xx_report_1.txt"])

        let apkEntry = FileEntry(
            path: "/Users/demo/Projects/DemoApp/android/build/DemoApp-test-1.1.16-arm64.apk",
            name: "DemoApp-test-1.1.16-arm64.apk",
            parentPath: "/Users/demo/Projects/DemoApp/android/build",
            isDirectory: false,
            size: 95_859_178,
            modifiedAt: 2000
        )
        let q1 = try CompiledQuery.compile(rawQuery: "demoapp*.apk", options: SearchOptions())
        XCTAssertNotNil(q1.match(entry: apkEntry, options: SearchOptions()))
        let q2 = try CompiledQuery.compile(rawQuery: "test*.apk", options: SearchOptions())
        XCTAssertNotNil(q2.match(entry: apkEntry, options: SearchOptions()))
    }

    func testAutoRegexCaretAndDollar() throws {
        let startsWithXX = try matchedNames("^xx")
        XCTAssertEqual(Set(startsWithXX), ["xx.txt", "xx_report_1.txt"])
        XCTAssertFalse(startsWithXX.contains("my_xx.txt"))

        let endsWithSwift = try matchedNames("\\.swift$")
        XCTAssertEqual(endsWithSwift, ["Package.swift"])

        let digits = try matchedNames("^sanji_\\d+\\.png$")
        XCTAssertEqual(digits, ["sanji_01.png"])
    }

    func testMultiTokenAndNegation() throws {
        let results = try matchedNames("sanji !backup")
        XCTAssertEqual(results, ["sanji_01.png"])
    }

    func testPathMatching() throws {
        let results = try matchedNames("Projects/QuickFind/ .swift")
        XCTAssertEqual(results, ["Package.swift"])
    }

    func testTypeAndExtensionFilters() throws {
        let dirs = try matchedNames("dir: quick")
        XCTAssertEqual(dirs, ["QuickFind"])

        let exts = try matchedNames("ext:md,swift")
        XCTAssertEqual(Set(exts), ["README.md", "Package.swift"])
    }

    func testCaseSensitiveToggle() throws {
        var opts = SearchOptions()
        opts.caseSensitive = true
        let results = try matchedNames("SANJI", options: opts)
        XCTAssertEqual(results, ["SANJI_backup.jpg"])
    }

    func testChineseFilenameAndRegex() throws {
        let cnEntries = [
            FileEntry(path: "/Users/test/山治壁纸.png", name: "山治壁纸.png", parentPath: "/Users/test", isDirectory: false, size: 100, modifiedAt: 1000),
            FileEntry(path: "/Users/test/海贼王_山治.txt", name: "海贼王_山治.txt", parentPath: "/Users/test", isDirectory: false, size: 100, modifiedAt: 1001)
        ]
        let compiled = try CompiledQuery.compile(rawQuery: "^山治", options: SearchOptions())
        let names = cnEntries.compactMap { compiled.match(entry: $0, options: SearchOptions()) != nil ? $0.name : nil }
        XCTAssertEqual(names, ["山治壁纸.png"])

        let glob = try CompiledQuery.compile(rawQuery: "*山治*.txt", options: SearchOptions())
        let globNames = cnEntries.compactMap { glob.match(entry: $0, options: SearchOptions()) != nil ? $0.name : nil }
        XCTAssertEqual(globNames, ["海贼王_山治.txt"])
    }
}
