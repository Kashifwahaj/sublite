import AppKit
import Foundation

/// Represents a parsed Semantic Version (major.minor.patch) with optional prerelease tag.
struct SemanticVersion: Comparable, Equatable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: String?

    init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        if let plusIdx = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plusIdx])
        }
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = String(parts[0])
        let prereleasePart = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil

        let numbers = core.split(separator: ".").map { Int($0) }
        guard !numbers.isEmpty, numbers.count <= 3, numbers.allSatisfy({ $0 != nil }) else {
            return nil
        }

        self.major = numbers[0] ?? 0
        self.minor = numbers.count > 1 ? (numbers[1] ?? 0) : 0
        self.patch = numbers.count > 2 ? (numbers[2] ?? 0) : 0
        self.prerelease = prereleasePart
    }

    var normalizedString: String {
        if let prerelease = prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (_?, nil):
            // Prerelease has lower precedence than normal release (1.0.0-alpha < 1.0.0)
            return true
        case (nil, _?):
            return false
        case let (l?, r?):
            return l.compare(r, options: .numeric) == .orderedAscending
        }
    }
}

struct GitHubReleaseAsset: Decodable {
    let name: String
    let browserDownloadURL: URL
    let size: Int64

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

struct GitHubRelease: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }
}

/// Checks GitHub Releases for newer SubLite versions, prompts the user,
/// downloads the release archive (.dmg or .zip), replaces the app bundle,
/// and relaunches SubLite cleanly.
final class AppUpdater: NSObject, URLSessionDownloadDelegate {
    static let shared = AppUpdater()

    private static let repoOwner = "Kashifwahaj"
    private static let repoName = "sublite"
    private static let skippedVersionKey = "SubLite.SkippedUpdateVersion"
    private static let lastAutoCheckKey = "SubLite.LastAutoUpdateCheck"
    private static let autoCheckCooldown: TimeInterval = 4 * 60 * 60 // 4 hours

    /// Hook provided by AppDelegate to persist open windows/files before termination.
    var prepareSessionForRestart: (() -> Void)?

    private var isChecking = false
    private var isUpdating = false
    private var activeDownloadTask: URLSessionDownloadTask?
    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private var progressWindowController: UpdateProgressWindowController?
    private var currentRelease: GitHubRelease?
    private var currentRemoteVersion: SemanticVersion?

    private lazy var downloadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    var currentVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var currentSemanticVersion: SemanticVersion {
        SemanticVersion(currentVersionString) ?? SemanticVersion("1.0.0")!
    }

    /// Runs a quiet background check shortly after launch if enabled and cooldown has elapsed.
    func scheduleLaunchCheck() {
        guard EditorSettingsStore.shared.isAutoUpdateCheckEnabled else { return }
        let lastCheck = UserDefaults.standard.double(forKey: Self.lastAutoCheckKey)
        let now = Date().timeIntervalSince1970
        if lastCheck > 0 && (now - lastCheck) < Self.autoCheckCooldown {
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.checkForUpdates(interactive: false)
        }
    }

    /// Checks GitHub Releases for a newer version.
    /// - Parameter interactive: When true (menu action), always notifies the user of status/errors
    ///   and ignores any previously skipped version.
    func checkForUpdates(interactive: Bool) {
        guard !isChecking, !isUpdating else {
            if interactive {
                progressWindowController?.showWindow(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            return
        }

        isChecking = true
        if !interactive {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastAutoCheckKey)
        }

        Task { [weak self] in
            guard let self = self else { return }
            defer {
                Task { @MainActor in
                    self.isChecking = false
                }
            }

            do {
                guard let release = try await self.fetchLatestRelease() else {
                    if interactive {
                        await MainActor.run {
                            self.showUpToDateAlert()
                        }
                    }
                    return
                }

                guard !release.draft, !release.prerelease,
                      let remoteVersion = SemanticVersion(release.tagName) else {
                    if interactive {
                        await MainActor.run {
                            self.showUpToDateAlert()
                        }
                    }
                    return
                }

                let localVersion = self.currentSemanticVersion
                guard remoteVersion > localVersion else {
                    if interactive {
                        await MainActor.run {
                            self.showUpToDateAlert()
                        }
                    }
                    return
                }

                if !interactive {
                    let skipped = UserDefaults.standard.string(forKey: Self.skippedVersionKey)
                    if skipped == remoteVersion.normalizedString {
                        return
                    }
                }

                await MainActor.run {
                    self.promptUserToUpdate(release: release, remoteVersion: remoteVersion, interactive: interactive)
                }
            } catch {
                if interactive {
                    await MainActor.run {
                        self.showErrorAlert(
                            title: "Unable to Check for Updates",
                            message: error.localizedDescription
                        )
                    }
                }
            }
        }
    }

    // MARK: - GitHub API & Asset Selection

    private func fetchLatestRelease() async throws -> GitHubRelease? {
        let urlString = "https://api.github.com/repos/\(Self.repoOwner)/\(Self.repoName)/releases/latest"
        guard let url = URL(string: urlString) else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SubLite/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdaterError.network("Invalid server response.")
        }

        if http.statusCode == 404 {
            // No published releases yet.
            return nil
        }
        guard (200...299).contains(http.statusCode) else {
            throw UpdaterError.network("GitHub returned status code \(http.statusCode).")
        }

        return try JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    static func selectPreferredAsset(from assets: [GitHubReleaseAsset]) -> GitHubReleaseAsset? {
        let zips = assets.filter { $0.name.lowercased().hasSuffix(".zip") }
        let dmgs = assets.filter { $0.name.lowercased().hasSuffix(".dmg") }

        if let preferredZip = zips.first(where: { $0.name.lowercased().contains("sublite") }) ?? zips.first {
            return preferredZip
        }
        if let preferredDmg = dmgs.first(where: { $0.name.lowercased().contains("sublite") }) ?? dmgs.first {
            return preferredDmg
        }
        return nil
    }

    // MARK: - User Prompts

    @MainActor
    private func showUpToDateAlert() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "You’re Up to Date"
        alert.informativeText = "SubLite \(currentVersionString) is currently the newest version available."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @MainActor
    private func showErrorAlert(title: String, message: String, fallbackURL: URL? = nil) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        if fallbackURL != nil {
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Close")
        } else {
            alert.addButton(withTitle: "OK")
        }
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn, let url = fallbackURL {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    private func promptUserToUpdate(release: GitHubRelease, remoteVersion: SemanticVersion, interactive: Bool) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "A New Version of SubLite is Available"

        var info = "SubLite \(remoteVersion.normalizedString) is available (you currently have \(currentVersionString))."
        if let notes = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            let trimmedNotes = notes.count > 600 ? String(notes.prefix(600)) + "…" : notes
            info += "\n\nRelease Notes:\n\(trimmedNotes)"
        }
        alert.informativeText = info

        let asset = Self.selectPreferredAsset(from: release.assets)
        if asset != nil {
            alert.addButton(withTitle: "Update and Restart")
        } else {
            alert.addButton(withTitle: "Download on GitHub")
        }
        alert.addButton(withTitle: "Later")
        if !interactive {
            alert.addButton(withTitle: "Skip This Version")
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            if let asset = asset {
                beginUpdate(release: release, asset: asset, remoteVersion: remoteVersion)
            } else {
                NSWorkspace.shared.open(release.htmlURL)
            }
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(remoteVersion.normalizedString, forKey: Self.skippedVersionKey)
        default:
            break
        }
    }

    // MARK: - Download, Extract, Replace & Relaunch

    @MainActor
    private func beginUpdate(release: GitHubRelease, asset: GitHubReleaseAsset, remoteVersion: SemanticVersion) {
        guard !isUpdating else { return }

        let targetAppURL = Bundle.main.bundleURL.standardizedFileURL
        guard targetAppURL.pathExtension == "app" else {
            showErrorAlert(
                title: "Cannot Auto-Update Unbundled Build",
                message: "SubLite is not running from a .app bundle. You can download version \(remoteVersion.normalizedString) from GitHub Releases.",
                fallbackURL: release.htmlURL
            )
            return
        }

        let targetPath = targetAppURL.path
        if targetPath.contains("/AppTranslocation/") || targetPath.hasPrefix("/Volumes/") && !FileManager.default.isWritableFile(atPath: targetAppURL.deletingLastPathComponent().path) {
            showErrorAlert(
                title: "Move SubLite to Applications First",
                message: "SubLite is currently running from a read-only or translocated location (\(targetPath)). Move SubLite.app to /Applications and try again, or download the update directly.",
                fallbackURL: release.htmlURL
            )
            return
        }

        isUpdating = true
        currentRelease = release
        currentRemoteVersion = remoteVersion

        let progressUI = UpdateProgressWindowController(versionString: remoteVersion.normalizedString)
        progressUI.onCancel = { [weak self] in
            self?.cancelActiveDownload()
        }
        progressWindowController = progressUI
        progressUI.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let downloadedURL = try await self.downloadAsset(asset)
                await MainActor.run {
                    progressUI.setStatus("Extracting \(asset.name)…", indeterminate: true)
                }

                let stagingDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("SubLiteUpdate-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

                let stagedAppURL = try await Task.detached(priority: .userInitiated) {
                    try Self.extractAndVerifyApp(from: downloadedURL, assetName: asset.name, into: stagingDir)
                }.value

                await MainActor.run {
                    progressUI.setStatus("Installing update and restarting SubLite…", indeterminate: true)
                    self.installAndRelaunch(stagedAppURL: stagedAppURL, stagingDir: stagingDir, targetAppURL: targetAppURL)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.finishUpdatingUI()
                }
            } catch {
                await MainActor.run {
                    self.finishUpdatingUI()
                    self.showErrorAlert(
                        title: "Update Failed",
                        message: "\(error.localizedDescription)\n\nYou can still download the update manually from GitHub Releases.",
                        fallbackURL: release.htmlURL
                    )
                }
            }
        }
    }

    @MainActor
    private func finishUpdatingUI() {
        isUpdating = false
        activeDownloadTask = nil
        progressWindowController?.close()
        progressWindowController = nil
    }

    private func cancelActiveDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        if let continuation = downloadContinuation {
            downloadContinuation = nil
            continuation.resume(throwing: CancellationError())
        }
    }

    private func downloadAsset(_ asset: GitHubReleaseAsset) async throws -> URL {
        return try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            var request = URLRequest(url: asset.browserDownloadURL)
            request.timeoutInterval = 120
            request.setValue("SubLite/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
            let task = downloadSession.downloadTask(with: request)
            self.activeDownloadTask = task
            task.resume()
        }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (currentRelease.flatMap { Self.selectPreferredAsset(from: $0.assets)?.size } ?? 0)
        progressWindowController?.updateProgress(bytesWritten: totalBytesWritten, totalBytes: expected)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let copyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SubLiteDownload-\(UUID().uuidString)-\(downloadTask.originalRequest?.url?.lastPathComponent ?? "update")")
        do {
            if FileManager.default.fileExists(atPath: copyURL.path) {
                try FileManager.default.removeItem(at: copyURL)
            }
            try FileManager.default.moveItem(at: location, to: copyURL)
            let continuation = downloadContinuation
            downloadContinuation = nil
            activeDownloadTask = nil
            continuation?.resume(returning: copyURL)
        } catch {
            let continuation = downloadContinuation
            downloadContinuation = nil
            activeDownloadTask = nil
            continuation?.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error else { return }
        let nsError = error as NSError
        let continuation = downloadContinuation
        downloadContinuation = nil
        activeDownloadTask = nil
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            continuation?.resume(throwing: CancellationError())
        } else {
            continuation?.resume(throwing: error)
        }
    }

    // MARK: - Extraction & Verification

    private static func extractAndVerifyApp(from archiveURL: URL, assetName: String, into stagingDir: URL) throws -> URL {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: archiveURL) }

        let stagedAppURL = stagingDir.appendingPathComponent("SubLite.app", isDirectory: true)
        let lowerName = assetName.lowercased()

        if lowerName.hasSuffix(".zip") {
            let extractDir = stagingDir.appendingPathComponent("unzipped", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try runCommand("/usr/bin/ditto", arguments: ["-x", "-k", archiveURL.path, extractDir.path])

            guard let foundApp = findAppBundle(in: extractDir) else {
                throw UpdaterError.invalidArchive("No .app bundle was found inside \(assetName).")
            }
            try fm.moveItem(at: foundApp, to: stagedAppURL)
        } else if lowerName.hasSuffix(".dmg") {
            let mountDir = stagingDir.appendingPathComponent("mnt", isDirectory: true)
            try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)

            try runCommand("/usr/bin/hdiutil", arguments: [
                "attach", archiveURL.path,
                "-nobrowse", "-readonly", "-noverify", "-noautoopen",
                "-mountpoint", mountDir.path
            ])
            defer {
                _ = try? runCommand("/usr/bin/hdiutil", arguments: ["detach", mountDir.path, "-force"])
            }

            guard let foundApp = findAppBundle(in: mountDir) else {
                throw UpdaterError.invalidArchive("No .app bundle was found inside \(assetName).")
            }
            try runCommand("/usr/bin/ditto", arguments: [foundApp.path, stagedAppURL.path])
        } else {
            throw UpdaterError.invalidArchive("Unsupported update archive format: \(assetName)")
        }

        try verifyAppBundle(at: stagedAppURL)
        // Clear any quarantine flag inherited from the downloaded archive.
        _ = try? runCommand("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedAppURL.path])
        return stagedAppURL
    }

    static func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return nil
        }
        if let exact = items.first(where: { $0.lastPathComponent == "SubLite.app" }) {
            return exact
        }
        if let anyApp = items.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return anyApp
        }
        for item in items {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue,
               let nested = findAppBundle(in: item) {
                return nested
            }
        }
        return nil
    }

    static func verifyAppBundle(at appURL: URL, expectedBundleID: String? = Bundle.main.bundleIdentifier) throws {
        let fm = FileManager.default
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw UpdaterError.invalidArchive("Downloaded app is missing a valid Info.plist.")
        }

        if let expectedID = expectedBundleID,
           let actualID = plist["CFBundleIdentifier"] as? String,
           expectedID != actualID {
            throw UpdaterError.invalidArchive("Bundle identifier mismatch (\(actualID) != \(expectedID)).")
        }

        let execName = (plist["CFBundleExecutable"] as? String) ?? "SubLite"
        let execURL = appURL.appendingPathComponent("Contents/MacOS/\(execName)")
        guard fm.isExecutableFile(atPath: execURL.path) else {
            throw UpdaterError.invalidArchive("Downloaded app executable is missing or not executable.")
        }
    }

    @discardableResult
    private static func runCommand(_ launchPath: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        try process.run()
        let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let output = String(data: outputData, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 {
            throw UpdaterError.commandFailed(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return output
    }

    // MARK: - Bundle Replacement & Relaunch

    @MainActor
    private func installAndRelaunch(stagedAppURL: URL, stagingDir: URL, targetAppURL: URL) {
        let fm = FileManager.default
        let parentDir = targetAppURL.deletingLastPathComponent()
        let canWriteDirectly = fm.isWritableFile(atPath: parentDir.path) && fm.isWritableFile(atPath: targetAppURL.path)

        if canWriteDirectly {
            prepareSessionForRestart?()
            let pid = ProcessInfo.processInfo.processIdentifier
            let backupURL = parentDir.appendingPathComponent(".\(targetAppURL.lastPathComponent).backup.\(pid)")
            let script = """
            PID=\(pid)
            TARGET=\(shellQuote(targetAppURL.path))
            STAGED=\(shellQuote(stagedAppURL.path))
            BACKUP=\(shellQuote(backupURL.path))
            STAGING=\(shellQuote(stagingDir.path))
            i=0
            while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 100 ]; do
                sleep 0.1
                i=$((i + 1))
            done
            rm -rf "$BACKUP"
            if mv "$TARGET" "$BACKUP"; then
                if mv "$STAGED" "$TARGET"; then
                    rm -rf "$BACKUP" "$STAGING"
                    /usr/bin/open -n "$TARGET"
                    exit 0
                else
                    mv "$BACKUP" "$TARGET"
                    rm -rf "$STAGING"
                    /usr/bin/open -n "$TARGET"
                    exit 1
                fi
            fi
            rm -rf "$STAGING"
            /usr/bin/open -n "$TARGET"
            exit 1
            """

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            do {
                try process.run()
                NSApp.terminate(nil)
            } catch {
                try? fm.removeItem(at: stagingDir)
                finishUpdatingUI()
                showErrorAlert(title: "Update Failed", message: error.localizedDescription)
            }
            return
        }

        // Fallback when SubLite.app resides in a root-owned directory (e.g., /Applications).
        let backupURL = parentDir.appendingPathComponent(".\(targetAppURL.lastPathComponent).backup.\(ProcessInfo.processInfo.processIdentifier)")
        let privilegedShell = "rm -rf \(shellQuote(backupURL.path)) && mv \(shellQuote(targetAppURL.path)) \(shellQuote(backupURL.path)) && ditto \(shellQuote(stagedAppURL.path)) \(shellQuote(targetAppURL.path)) && rm -rf \(shellQuote(backupURL.path)) \(shellQuote(stagingDir.path))"
        let appleScriptSource = "do shell script \(appleScriptQuote(privilegedShell)) with administrator privileges"

        var errorDict: NSDictionary?
        let script = NSAppleScript(source: appleScriptSource)
        script?.executeAndReturnError(&errorDict)

        if let errorDict = errorDict {
            try? fm.removeItem(at: stagingDir)
            finishUpdatingUI()
            let msg = (errorDict[NSAppleScript.errorMessage] as? String) ?? "Administrator authorization was cancelled."
            showErrorAlert(
                title: "Could Not Replace App",
                message: msg,
                fallbackURL: currentRelease?.htmlURL
            )
            return
        }

        prepareSessionForRestart?()
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        relaunch.arguments = ["-n", targetAppURL.path]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private func appleScriptQuote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

enum UpdaterError: LocalizedError {
    case network(String)
    case invalidArchive(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .network(let msg): return msg
        case .invalidArchive(let msg): return msg
        case .commandFailed(let msg): return msg.isEmpty ? "A system helper command failed." : msg
        }
    }
}

/// Small native progress dialog shown while downloading and installing an update.
private final class UpdateProgressWindowController: NSWindowController {
    var onCancel: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "Connecting to GitHub…")
    private let progressBar = NSProgressIndicator()
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)

    init(versionString: String) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 140),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "Software Update"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)

        titleLabel.stringValue = "Updating SubLite to \(versionString)"
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = NSFont.systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        progressBar.style = .bar
        progressBar.isIndeterminate = true
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.startAnimation(nil)
        progressBar.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.bezelStyle = .rounded
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        guard let contentView = window.contentView else { return }
        contentView.addSubview(titleLabel)
        contentView.addSubview(statusLabel)
        contentView.addSubview(progressBar)
        contentView.addSubview(cancelButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            progressBar.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            progressBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            progressBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            statusLabel.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 8),
            statusLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: cancelButton.leadingAnchor, constant: -12),

            cancelButton.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 6),
            cancelButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            cancelButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateProgress(bytesWritten: Int64, totalBytes: Int64) {
        let writtenMB = ByteCountFormatter.string(fromByteCount: bytesWritten, countStyle: .file)
        if totalBytes > 0 {
            let totalMB = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            let fraction = min(max(Double(bytesWritten) / Double(totalBytes), 0), 1)
            if progressBar.isIndeterminate {
                progressBar.stopAnimation(nil)
                progressBar.isIndeterminate = false
            }
            progressBar.doubleValue = fraction
            statusLabel.stringValue = "Downloading… \(writtenMB) of \(totalMB)"
        } else {
            statusLabel.stringValue = "Downloading… \(writtenMB)"
        }
    }

    func setStatus(_ text: String, indeterminate: Bool) {
        statusLabel.stringValue = text
        cancelButton.isEnabled = !indeterminate
        if indeterminate {
            progressBar.isIndeterminate = true
            progressBar.startAnimation(nil)
        }
    }

    @objc private func cancelTapped() {
        onCancel?()
    }
}
