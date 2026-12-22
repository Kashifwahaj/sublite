import AppKit
import XCTest
@testable import SubLiteCore

final class StoresAndUpdaterTests: XCTestCase {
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
        let dir = try TestSupport.makeTemporaryDirectory(prefix: "SubLiteStoreTests")
        tempDirs.append(dir)
        return dir
    }

    private func makeDefaults() -> UserDefaults {
        let (defaults, suite) = TestSupport.makeIsolatedUserDefaults()
        isolatedSuites.append(suite)
        return defaults
    }

    // MARK: - ProjectTint & ProjectTintStore

    func testProjectTintClampsComponentsAndIntensityAndRoundTripsCodable() throws {
        let clamped = ProjectTint(red: 1.5, green: -0.2, blue: 0.5, intensity: 0.99)
        XCTAssertEqual(clamped.red, 1.0, accuracy: 0.0001)
        XCTAssertEqual(clamped.green, 0.0, accuracy: 0.0001)
        XCTAssertEqual(clamped.blue, 0.5, accuracy: 0.0001)
        XCTAssertEqual(clamped.intensity, ProjectTint.maxIntensity, accuracy: 0.0001)

        let low = ProjectTint(red: 0.2, green: 0.4, blue: 0.6, intensity: 0.001)
        XCTAssertEqual(low.intensity, ProjectTint.minIntensity, accuracy: 0.0001)
        XCTAssertEqual(low.blendedColor.alphaComponent, CGFloat(ProjectTint.minIntensity), accuracy: 0.001)
        XCTAssertEqual(low.baseColor.alphaComponent, 1.0, accuracy: 0.001)

        let encoded = try JSONEncoder().encode(low)
        let decoded = try JSONDecoder().decode(ProjectTint.self, from: encoded)
        XCTAssertEqual(decoded, low)
    }

    func testProjectTintConvertsGrayscaleColorToSRGBAndMatchesTolerance() {
        let tint = ProjectTint(color: .white, intensity: 0.2)
        XCTAssertNotNil(tint)
        XCTAssertEqual(tint?.red ?? -1, 1.0, accuracy: 0.01)
        XCTAssertEqual(tint?.green ?? -1, 1.0, accuracy: 0.01)
        XCTAssertEqual(tint?.blue ?? -1, 1.0, accuracy: 0.01)

        let slightlyDifferent = ProjectTint(red: 0.99, green: 0.99, blue: 0.99, intensity: 0.30)
        XCTAssertTrue(tint!.matchesColor(slightlyDifferent, tolerance: 0.02))
        XCTAssertFalse(tint!.matchesColor(ProjectTintPreset.all[0].tint, tolerance: 0.02))
        XCTAssertEqual(ProjectTintPreset.all.count, 8)
    }

    func testProjectTintStorePersistsStandardizesAndPostsNotifications() {
        let defaults = makeDefaults()
        let center = NotificationCenter()
        let store = ProjectTintStore(defaults: defaults, notificationCenter: center)

        let folder = URL(fileURLWithPath: "/tmp/sublite-project")
        let unstandardized = URL(fileURLWithPath: "/tmp/nested/../sublite-project/")

        var receivedPaths: [String] = []
        let token = center.addObserver(forName: ProjectTintStore.didChangeNotification, object: nil, queue: nil) { note in
            if let path = note.userInfo?["path"] as? String {
                receivedPaths.append(path)
            }
        }
        defer { center.removeObserver(token) }

        XCTAssertNil(store.tint(for: nil))
        XCTAssertNil(store.tint(for: folder))

        let ocean = ProjectTintPreset.all[0].tint
        store.setTint(ocean, for: unstandardized)
        XCTAssertEqual(store.tint(for: folder), ocean)
        XCTAssertEqual(receivedPaths, [folder.standardizedFileURL.path])

        store.clearTint(for: folder)
        XCTAssertNil(store.tint(for: folder))
        XCTAssertNil(defaults.data(forKey: "SubLite.ProjectTints"))
        XCTAssertEqual(receivedPaths.count, 2)
    }

    // MARK: - RecentProjectsStore & FolderSessionStore

    func testRecentProjectsStoreRecordsDeduplicatesCapsAndSyncs() throws {
        let root = try makeTempDir()
        let dirA = root.appendingPathComponent("Alpha", isDirectory: true)
        let dirB = root.appendingPathComponent("Beta", isDirectory: true)
        let filePath = root.appendingPathComponent("note.txt")
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try "hi".write(to: filePath, atomically: true, encoding: .utf8)

        let defaults = makeDefaults()
        let center = NotificationCenter()
        var notedURLs: [URL] = []
        var clearCount = 0
        var changeEvents = 0
        let token = center.addObserver(forName: RecentProjectsStore.didChangeNotification, object: nil, queue: nil) { _ in
            changeEvents += 1
        }
        defer { center.removeObserver(token) }

        let store = RecentProjectsStore(
            defaults: defaults,
            notificationCenter: center,
            noteRecentDocument: { notedURLs.append($0) },
            clearRecentDocuments: { clearCount += 1 }
        )

        // Regular files and missing paths are ignored
        store.record(filePath)
        store.record(root.appendingPathComponent("DoesNotExist", isDirectory: true))
        XCTAssertTrue(store.allProjects().isEmpty)

        store.record(dirA)
        store.record(dirB)
        store.record(dirA) // moves Alpha back to front without duplicate

        let projects = store.allProjects()
        XCTAssertEqual(projects.map(\.url), [dirA.standardizedFileURL, dirB.standardizedFileURL])
        XCTAssertEqual(projects.map(\.name), ["Alpha", "Beta"])
        XCTAssertTrue(projects.allSatisfy(\.exists))
        XCTAssertEqual(changeEvents, 3)

        // Remove dirB from disk and verify syncSystemRecentDocuments only notes existing ones
        try FileManager.default.removeItem(at: dirB)
        notedURLs.removeAll()
        store.syncSystemRecentDocuments()
        XCTAssertEqual(clearCount, 1)
        XCTAssertEqual(notedURLs, [dirA.standardizedFileURL])

        store.remove(dirA)
        XCTAssertEqual(store.allProjects().map(\.url), [dirB.standardizedFileURL])

        store.clear()
        XCTAssertTrue(store.allProjects().isEmpty)
        XCTAssertEqual(clearCount, 3)
    }

    func testRecentProjectsStoreCapsAt25Entries() throws {
        let root = try makeTempDir()
        let defaults = makeDefaults()
        let store = RecentProjectsStore(
            defaults: defaults,
            notificationCenter: NotificationCenter(),
            noteRecentDocument: { _ in },
            clearRecentDocuments: {}
        )

        for i in 1...30 {
            let dir = root.appendingPathComponent("Proj\(i)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            store.record(dir)
        }

        let all = store.allProjects()
        XCTAssertEqual(all.count, 25)
        XCTAssertEqual(all.first?.name, "Proj30")
        XCTAssertEqual(all.last?.name, "Proj6")
    }

    func testFolderSessionStoreRoundTripAndPruningPreservesRecentProjects() {
        let defaults = makeDefaults()
        let preserved = URL(fileURLWithPath: "/tmp/keep-me").standardizedFileURL
        let store = FolderSessionStore(
            defaults: defaults,
            recentPathsProvider: { [preserved.path] }
        )

        XCTAssertNil(store.state(for: nil))
        store.setState(FolderSessionState(lastFilePath: "/tmp/keep-me/main.swift", isEditorHidden: false), for: preserved)

        for i in 0..<105 {
            let url = URL(fileURLWithPath: "/tmp/ephemeral-\(i)")
            store.setState(FolderSessionState(lastFilePath: nil, isEditorHidden: true), for: url)
        }

        XCTAssertEqual(
            store.state(for: preserved),
            FolderSessionState(lastFilePath: "/tmp/keep-me/main.swift", isEditorHidden: false)
        )
        XCTAssertNotNil(store.state(for: URL(fileURLWithPath: "/tmp/ephemeral-104")))
    }

    // MARK: - ProjectBrowserTargetStore

    func testProjectBrowserTargetStorePerFolderAndGlobalFallback() {
        let defaults = makeDefaults()
        let store = ProjectBrowserTargetStore(defaults: defaults)
        let projectA = URL(fileURLWithPath: "/tmp/proj-a")
        let projectB = URL(fileURLWithPath: "/tmp/proj-b")

        XCTAssertEqual(store.target(for: nil), .external)
        XCTAssertEqual(store.target(for: projectA), .external)

        store.setTarget(.internalWebView, for: nil)
        XCTAssertEqual(store.target(for: nil), .internalWebView)
        XCTAssertEqual(store.target(for: projectB), .internalWebView)

        store.setTarget(.external, for: projectA)
        XCTAssertEqual(store.target(for: projectA), .external)
        XCTAssertEqual(store.target(for: projectB), .internalWebView)
    }

    // MARK: - SemanticVersion, GitHubRelease, and AppUpdater

    func testSemanticVersionParsingAndComparison() {
        XCTAssertNil(SemanticVersion(""))
        XCTAssertNil(SemanticVersion("   "))
        XCTAssertNil(SemanticVersion("v"))
        XCTAssertNil(SemanticVersion("1.2.3.4"))
        XCTAssertNil(SemanticVersion("1.a.0"))

        let v1 = SemanticVersion("1.0.0")
        let v1Prefix = SemanticVersion("  v1.0.0+build99 ")
        let v1Alpha = SemanticVersion("V1.0.0-alpha.2")
        let v1Alpha10 = SemanticVersion("1.0.0-alpha.10")
        let v2Short = SemanticVersion("2")

        XCTAssertEqual(v1, v1Prefix)
        XCTAssertEqual(v1Alpha?.normalizedString, "1.0.0-alpha.2")
        XCTAssertEqual(v2Short?.normalizedString, "2.0.0")

        XCTAssertLessThan(v1Alpha!, v1Alpha10!)
        XCTAssertLessThan(v1Alpha10!, v1!)
        XCTAssertLessThan(v1!, v2Short!)
    }

    func testGitHubReleaseDecodingAndAssetSelection() throws {
        let json = """
        {
          "tag_name": "v1.2.0",
          "name": "v1.2.0",
          "body": "Release notes",
          "html_url": "https://github.com/Kashifwahaj/sublite/releases/tag/v1.2.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            { "name": "checksums.txt", "browser_download_url": "https://example.com/checksums.txt", "size": 100 },
            { "name": "SubLite.dmg", "browser_download_url": "https://example.com/SubLite.dmg", "size": 2000 },
            { "name": "other.zip", "browser_download_url": "https://example.com/other.zip", "size": 1500 },
            { "name": "SubLite-macOS.zip", "browser_download_url": "https://example.com/SubLite-macOS.zip", "size": 1800 }
          ]
        }
        """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertEqual(release.tagName, "v1.2.0")
        XCTAssertFalse(release.draft)
        XCTAssertEqual(AppUpdater.selectPreferredAsset(from: release.assets)?.name, "SubLite-macOS.zip")

        let dmgOnly = release.assets.filter { !$0.name.hasSuffix(".zip") }
        XCTAssertEqual(AppUpdater.selectPreferredAsset(from: dmgOnly)?.name, "SubLite.dmg")

        let noArchives = [release.assets[0]]
        XCTAssertNil(AppUpdater.selectPreferredAsset(from: noArchives))
    }

    func testUpdaterErrorDescriptionsAndBundleVerification() throws {
        XCTAssertEqual(UpdaterError.network("Timed out").errorDescription, "Timed out")
        XCTAssertEqual(UpdaterError.invalidArchive("Bad zip").errorDescription, "Bad zip")
        XCTAssertEqual(UpdaterError.commandFailed("").errorDescription, "A system helper command failed.")
        XCTAssertEqual(UpdaterError.commandFailed("ditto failed").errorDescription, "ditto failed")

        let staging = try makeTempDir()
        let nestedDir = staging.appendingPathComponent("nested", isDirectory: true)
        let appURL = nestedDir.appendingPathComponent("SubLite.app", isDirectory: true)
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        XCTAssertEqual(AppUpdater.findAppBundle(in: staging), appURL)

        // Missing Info.plist fails
        XCTAssertThrowsError(try AppUpdater.verifyAppBundle(at: appURL, expectedBundleID: "com.local.sublite"))

        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.local.sublite",
            "CFBundleExecutable": "SubLite"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: plistURL)

        // Bundle ID mismatch fails
        XCTAssertThrowsError(try AppUpdater.verifyAppBundle(at: appURL, expectedBundleID: "com.other.app"))

        // Missing executable fails
        XCTAssertThrowsError(try AppUpdater.verifyAppBundle(at: appURL, expectedBundleID: "com.local.sublite"))

        // Executable present & chmod +x passes
        let execURL = macOSDir.appendingPathComponent("SubLite")
        try "#!/bin/sh\nexit 0\n".write(to: execURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)
        XCTAssertNoThrow(try AppUpdater.verifyAppBundle(at: appURL, expectedBundleID: "com.local.sublite"))
    }
}
