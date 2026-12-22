import AppKit
import XCTest
@testable import SubLiteCore

final class WorkspaceAndSearchTests: XCTestCase {
    private var tempDirs: [URL] = []
    private var isolatedSuites: [String] = []

    override func setUp() {
        super.setUp()
        TestSupport.ensureAppInitialized()
    }

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        for suite in isolatedSuites {
            TestSupport.destroyIsolatedUserDefaults(suiteName: suite)
        }
        isolatedSuites.removeAll()
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let dir = try TestSupport.makeTemporaryDirectory(prefix: "SubLiteWorkspaceTests")
        tempDirs.append(dir)
        return dir
    }

    private func makeDefaults() -> UserDefaults {
        let (defaults, suite) = TestSupport.makeIsolatedUserDefaults()
        isolatedSuites.append(suite)
        return defaults
    }

    // MARK: - FileNode & FileTreeController

    func testFileNodeFiltersIgnoredDirsAndSortsDirectoriesFirst() throws {
        let root = try makeTempDir()
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("zebraDir"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("alphaDir"), withIntermediateDirectories: true)
        try "b".write(to: root.appendingPathComponent("b.swift"), atomically: true, encoding: .utf8)
        try "a".write(to: root.appendingPathComponent("a.swift"), atomically: true, encoding: .utf8)

        let rootNode = FileNode(url: root)
        XCTAssertTrue(rootNode.isDirectory)
        XCTAssertEqual(rootNode.children.map(\.name), ["alphaDir", "zebraDir", "a.swift", "b.swift"])

        let fileNode = FileNode(url: root.appendingPathComponent("a.swift"))
        XCTAssertFalse(fileNode.isDirectory)
        XCTAssertTrue(fileNode.children.isEmpty)
    }

    func testFileTreeCreateItemOnDiskValidationAndCreation() throws {
        let root = try makeTempDir()

        XCTAssertEqual(
            FileTreeController.createItemOnDisk(named: "   ", isFolder: false, in: root),
            .failure(.emptyName)
        )
        XCTAssertEqual(
            FileTreeController.createItemOnDisk(named: "/abs/path.swift", isFolder: false, in: root),
            .failure(.leadingSlash)
        )
        XCTAssertEqual(
            FileTreeController.createItemOnDisk(named: "../escape.swift", isFolder: false, in: root),
            .failure(.invalidPathComponent(isFolder: false))
        )
        XCTAssertEqual(
            FileTreeController.createItemOnDisk(named: "a//b", isFolder: true, in: root),
            .failure(.invalidPathComponent(isFolder: true))
        )

        let folderResult = FileTreeController.createItemOnDisk(named: "Sources/UI///", isFolder: true, in: root)
        guard case .success(let createdFolder) = folderResult else {
            return XCTFail("Expected folder creation to succeed: \(folderResult)")
        }
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: createdFolder.path, isDirectory: &isDir) && isDir.boolValue)

        let fileResult = FileTreeController.createItemOnDisk(named: "Sources/UI/View.swift", isFolder: false, in: root)
        guard case .success(let createdFile) = fileResult else {
            return XCTFail("Expected nested file creation to succeed: \(fileResult)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: createdFile.path, isDirectory: &isDir) && !isDir.boolValue)

        XCTAssertEqual(
            FileTreeController.createItemOnDisk(named: "Sources/UI/View.swift", isFolder: false, in: root),
            .failure(.alreadyExists(trimmedName: "Sources/UI/View.swift", parentName: root.lastPathComponent, isFolder: false))
        )
    }

    func testFileTreeControllerDataSourceRefreshAndFontZoom() throws {
        let root = try makeTempDir()
        let sub = root.appendingPathComponent("Sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try "hello".write(to: sub.appendingPathComponent("File.swift"), atomically: true, encoding: .utf8)

        let defaults = makeDefaults()
        let tree = FileTreeController(defaults: defaults)
        XCTAssertEqual(tree.outlineView(tree.outlineView, numberOfChildrenOfItem: nil), 0)

        tree.loadFolder(root)
        XCTAssertEqual(tree.outlineView(tree.outlineView, numberOfChildrenOfItem: nil), 1)
        let rootItem = tree.outlineView(tree.outlineView, child: 0, ofItem: nil)
        XCTAssertTrue(tree.outlineView(tree.outlineView, isItemExpandable: rootItem))
        XCTAssertEqual(tree.outlineView(tree.outlineView, numberOfChildrenOfItem: rootItem), 1)

        let subItem = tree.outlineView(tree.outlineView, child: 0, ofItem: rootItem)
        tree.outlineView.expandItem(subItem)
        XCTAssertTrue(tree.outlineView.isItemExpanded(subItem))

        // Refresh preserves expanded folder state
        tree.refreshFolder()
        let newRoot = tree.outlineView(tree.outlineView, child: 0, ofItem: nil)
        let newSub = tree.outlineView(tree.outlineView, child: 0, ofItem: newRoot)
        XCTAssertTrue(tree.outlineView.isItemExpanded(newSub))

        // Font size clamping & persistence
        tree.setFontSize(50)
        XCTAssertEqual(tree.fontSize, 36)
        tree.setFontSize(2)
        XCTAssertEqual(tree.fontSize, 9)
        tree.resetZoom()
        XCTAssertEqual(tree.fontSize, 12)
        tree.zoomIn()
        XCTAssertEqual(tree.fontSize, 13)
        tree.zoomOut()
        XCTAssertEqual(tree.fontSize, 12)
        XCTAssertEqual(defaults.double(forKey: "SubLite.SidebarFontSize"), 12)
    }

    // MARK: - QuickOpenPanel

    func testQuickOpenEntryRelativePathsAndFuzzyScoring() {
        let base = "/workspace/app"
        let nested = QuickOpenEntry(url: URL(fileURLWithPath: "/workspace/app/Sources/Editor.swift"), basePath: base)
        XCTAssertEqual(nested.fileName, "Editor.swift")
        XCTAssertEqual(nested.relativePath, "Sources/Editor.swift")

        let outside = QuickOpenEntry(url: URL(fileURLWithPath: "/other/README.md"), basePath: base)
        XCTAssertEqual(outside.relativePath, "README.md")

        let exactScore = QuickOpenPanel.fuzzyScore(query: Array("ed".utf8), target: nested.lowerFileNameBytes)
        let scatteredScore = QuickOpenPanel.fuzzyScore(query: Array("er".utf8), target: nested.lowerFileNameBytes)
        XCTAssertNotNil(exactScore)
        XCTAssertNotNil(scatteredScore)
        XCTAssertGreaterThan(exactScore!, scatteredScore!)

        XCTAssertNil(QuickOpenPanel.fuzzyScore(query: Array("xyz".utf8), target: nested.lowerFileNameBytes))
        XCTAssertNil(QuickOpenPanel.fuzzyScore(query: [], target: nested.lowerFileNameBytes))
    }

    func testQuickOpenFilterPrioritizesRecentsAndFilenameMatches() {
        let base = "/proj"
        let a = QuickOpenEntry(url: URL(fileURLWithPath: "/proj/Sources/AlphaBeta.swift"), basePath: base)
        let b = QuickOpenEntry(url: URL(fileURLWithPath: "/proj/AlphaBeta/Notes.txt"), basePath: base)
        let c = QuickOpenEntry(url: URL(fileURLWithPath: "/proj/Alpha.swift"), basePath: base)

        // Empty query puts existing recent URL first
        let emptyResult = QuickOpenPanel.filterEntries(
            [a, b, c],
            recentURLs: [b.url.standardizedFileURL],
            query: "",
            fileExists: { _ in true }
        )
        XCTAssertEqual(emptyResult.map(\.url), [b.url, a.url, c.url])

        // Query "ab" matches fileName in a ("AlphaBeta.swift") and path-only in b ("AlphaBeta/Notes.txt")
        let queryResult = QuickOpenPanel.filterEntries(
            [b, a, c],
            recentURLs: [],
            query: "ab",
            fileExists: { _ in true }
        )
        XCTAssertEqual(queryResult.map(\.url), [a.url, b.url])

        // Query "alpha" matches shorter filename c before a
        let alphaResult = QuickOpenPanel.filterEntries(
            [a, c],
            recentURLs: [],
            query: "alpha",
            fileExists: { _ in true }
        )
        XCTAssertEqual(alphaResult.map(\.url), [c.url, a.url])
    }

    func testQuickOpenPanelRecordRecentFileDeduplicatesAndCapsAt25() {
        let panel = QuickOpenPanel()
        for i in 1...30 {
            panel.recordRecentFile(URL(fileURLWithPath: "/tmp/file\(i).swift"))
        }
        XCTAssertEqual(panel.recentURLs.count, 25)
        XCTAssertEqual(panel.recentURLs.first?.lastPathComponent, "file30.swift")

        panel.recordRecentFile(URL(fileURLWithPath: "/tmp/file10.swift"))
        XCTAssertEqual(panel.recentURLs.count, 25)
        XCTAssertEqual(panel.recentURLs.first?.lastPathComponent, "file10.swift")
    }

    // MARK: - GlobalSearchPanel

    func testGlobalSearchFiltersBinaryAndIgnoredDirsAndRespectsCaseAndCaps() throws {
        let root = try makeTempDir()
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let gitDir = root.appendingPathComponent(".git", isDirectory: true)
        let appDir = root.appendingPathComponent("Helper.app", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)

        try "let token = 1\n// Token again TOKEN\n".write(
            to: srcDir.appendingPathComponent("main.swift"),
            atomically: true,
            encoding: .utf8
        )
        try "TOKEN inside ignored git".write(to: gitDir.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        try "TOKEN inside app bundle".write(to: appDir.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
        try "TOKEN inside png".write(to: root.appendingPathComponent("icon.png"), atomically: true, encoding: .utf8)
        try Data([0x54, 0x4F, 0x4B, 0x45, 0x4E, 0x00, 0x01]).write(to: root.appendingPathComponent("blob.dat"))
        try "oversized TOKEN \(String(repeating: "a", count: 600))".write(to: root.appendingPathComponent("big.txt"), atomically: true, encoding: .utf8)
        try "second file TOKEN".write(to: root.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        let insensitive = GlobalSearchPanel.search(in: root, query: "token", caseSensitive: false, maxFileSizeBytes: 500)
        XCTAssertFalse(insensitive.cancelled)
        XCTAssertEqual(insensitive.matchedFiles, 2)
        XCTAssertEqual(insensitive.results.count, 4)

        let sensitive = GlobalSearchPanel.search(in: root, query: "TOKEN", caseSensitive: true, maxFileSizeBytes: 500)
        XCTAssertEqual(sensitive.matchedFiles, 2)
        XCTAssertEqual(sensitive.results.count, 2)

        let mainMatches = insensitive.results.filter { $0.fileName == "main.swift" }
        XCTAssertEqual(mainMatches.count, 3)
        XCTAssertEqual(mainMatches[0].relativePath, "src/main.swift")
        XCTAssertEqual(mainMatches[0].lineNumber, 1)
        XCTAssertEqual(mainMatches[0].column, 4)
        XCTAssertEqual(mainMatches[1].lineNumber, 2)
        XCTAssertEqual(mainMatches[2].lineNumber, 2)

        let cappedPerFile = GlobalSearchPanel.search(in: root, query: "token", caseSensitive: false, maxMatchesPerFile: 1, maxFileSizeBytes: 500)
        XCTAssertEqual(cappedPerFile.results.filter { $0.fileName == "main.swift" }.count, 1)

        let cappedTotal = GlobalSearchPanel.search(in: root, query: "token", caseSensitive: false, maxResults: 2, maxFileSizeBytes: 500)
        XCTAssertEqual(cappedTotal.results.count, 2)

        let cancelled = GlobalSearchPanel.search(in: root, query: "token", caseSensitive: false, shouldCancel: { true })
        XCTAssertTrue(cancelled.cancelled)
    }

    func testGlobalSearchMakePreviewTrimsIndentAndWindowsLongLines() {
        let short = "    let needle = 1" as NSString
        let shortMatch = short.range(of: "needle")
        let (shortPreview, shortRange) = GlobalSearchPanel.makePreview(from: short, matchRange: shortMatch)
        XCTAssertEqual(shortPreview, "let needle = 1")
        XCTAssertEqual((shortPreview as NSString).substring(with: shortRange), "needle")

        let prefix = String(repeating: "x", count: 80)
        let suffix = String(repeating: "y", count: 100)
        let long = "  \(prefix)TARGET\(suffix)" as NSString
        let longMatch = long.range(of: "TARGET")
        let (longPreview, longRange) = GlobalSearchPanel.makePreview(from: long, matchRange: longMatch)
        XCTAssertTrue(longPreview.hasPrefix("…"))
        XCTAssertTrue(longPreview.hasSuffix("…"))
        XCTAssertEqual((longPreview as NSString).substring(with: longRange), "TARGET")
    }
}
