import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate {
    private var windowControllers: [EditorWindowController] = []
    private var pendingURLs: [URL] = []
    private var hasFinishedLaunching = false
    private var nextCascadePoint: NSPoint = .zero
    private let recentMenu = NSMenu(title: "Open Recent")
    private static let reloadSessionKey = "SubLite.ReloadSession"

    private var activeEditorController: EditorWindowController? {
        if let keyController = NSApp.keyWindow?.windowController as? EditorWindowController {
            return keyController
        }
        if let mainController = NSApp.mainWindow?.windowController as? EditorWindowController {
            return mainController
        }
        return windowControllers.last
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()
        RecentProjectsStore.shared.syncSystemRecentDocuments()
        AppUpdater.shared.prepareSessionForRestart = { [weak self] in
            self?.persistSessionForRestart()
        }
        hasFinishedLaunching = true

        let cliURLs = CommandLine.arguments.dropFirst()
            .filter { !$0.hasPrefix("-") }
            .map { URL(fileURLWithPath: $0) }
        let allURLs = pendingURLs + cliURLs
        pendingURLs.removeAll()

        let reloadSession = UserDefaults.standard.array(forKey: Self.reloadSessionKey) as? [[String: String]]
        UserDefaults.standard.removeObject(forKey: Self.reloadSessionKey)

        if allURLs.isEmpty {
            if let reloadSession = reloadSession, !reloadSession.isEmpty, restoreReloadSession(reloadSession) {
                // Restored previous open projects/files after reload
            } else {
                let controller = createWindowController()
                controller.showWindow(nil)
            }
        } else {
            openInitialURLs(allURLs)
        }

        NSApp.activate(ignoringOtherApps: true)
        AppUpdater.shared.scheduleLaunchCheck()
    }

    // Handles dragging files or folders onto the Dock / App icon or `open -a SubLite.app ...`
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }

        if !hasFinishedLaunching {
            pendingURLs.append(contentsOf: urls)
            return
        }

        let (folders, files) = partitionURLs(urls)

        if windowControllers.isEmpty {
            openInitialURLs(urls)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let target = activeEditorController ?? createWindowController()
        target.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        for fileURL in files {
            target.openFile(fileURL)
        }

        if !folders.isEmpty {
            target.handleIncomingFolders(folders)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: "Dock")
        let projects = RecentProjectsStore.shared.allProjects().filter { $0.exists }
        if !projects.isEmpty {
            let header = NSMenuItem(title: "Recent Projects", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for project in projects.prefix(10) {
                let item = NSMenuItem(
                    title: project.name,
                    action: #selector(openRecentProjectFromMenu(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = project.url
                item.toolTip = project.displayPath
                menu.addItem(item)
            }
        }
        return menu
    }

    // MARK: - Window Management

    @discardableResult
    private func createWindowController() -> EditorWindowController {
        let controller = EditorWindowController()
        controller.window?.delegate = self
        controller.onOpenFoldersInNewWindows = { [weak self] folderURLs in
            self?.openFoldersInNewWindows(folderURLs)
        }
        controller.onRestartWithProject = { [weak self, weak controller] folderURL in
            guard let self = self, let controller = controller else { return }
            self.restartApp(switchingController: controller, toFolder: folderURL)
        }

        if let window = controller.window {
            if windowControllers.isEmpty {
                window.center()
                nextCascadePoint = window.cascadeTopLeft(from: .zero)
            } else {
                nextCascadePoint = window.cascadeTopLeft(from: nextCascadePoint)
            }
        }

        windowControllers.append(controller)
        return controller
    }

    private func openInitialURLs(_ urls: [URL]) {
        let (folders, files) = partitionURLs(urls)

        if folders.isEmpty {
            let controller = createWindowController()
            for fileURL in files {
                controller.openFile(fileURL)
            }
            controller.showWindow(nil)
            return
        }

        // Open the first folder (plus any standalone files) in the primary window
        let firstController = createWindowController()
        firstController.openFolder(folders[0])
        for fileURL in files {
            firstController.openFile(fileURL)
        }
        firstController.showWindow(nil)

        // Open each additional folder in its own dedicated window
        for folderURL in folders.dropFirst() {
            let controller = createWindowController()
            controller.openFolder(folderURL)
            controller.showWindow(nil)
        }
    }

    private func openFoldersInNewWindows(_ folderURLs: [URL]) {
        for folderURL in folderURLs {
            let controller = createWindowController()
            controller.showWindow(nil)
            controller.openFolder(folderURL)
        }
        NSApp.activate(ignoringOtherApps: true)
        AppUpdater.shared.scheduleLaunchCheck()
    }

    private func partitionURLs(_ urls: [URL]) -> (folders: [URL], files: [URL]) {
        var folders: [URL] = []
        var files: [URL] = []

        for url in urls {
            let standardized = url.standardizedFileURL
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    folders.append(standardized)
                } else {
                    files.append(standardized)
                }
            }
        }
        return (folders, files)
    }

    @discardableResult
    private func restoreReloadSession(_ entries: [[String: String]]) -> Bool {
        let fm = FileManager.default
        var openedAny = false

        for entry in entries {
            let folderURL = entry["folder"].map { URL(fileURLWithPath: $0) }
            let fileURL = entry["file"].map { URL(fileURLWithPath: $0) }

            var isDir: ObjCBool = false
            let hasValidFolder = folderURL.map { fm.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue } ?? false

            var fileIsDir: ObjCBool = false
            let hasValidFile = fileURL.map { fm.fileExists(atPath: $0.path, isDirectory: &fileIsDir) && !fileIsDir.boolValue } ?? false

            guard hasValidFolder || hasValidFile else { continue }

            let controller = createWindowController()
            if hasValidFolder, let folderURL = folderURL {
                controller.openFolder(folderURL)
            }
            if hasValidFile, let fileURL = fileURL {
                controller.openFile(fileURL)
            }
            controller.showWindow(nil)
            openedAny = true
        }

        return openedAny
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow else { return }
        if let index = windowControllers.firstIndex(where: { $0.window === closingWindow }) {
            let controller = windowControllers[index]
            controller.prepareForClose()
            windowControllers.remove(at: index)
        }
        if windowControllers.isEmpty {
            nextCascadePoint = .zero
        }
    }

    // MARK: - Menus

    private func setupMenus() {
        let mainMenu = NSMenu()

        // App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About SubLite", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(withTitle: "Check for Updates...", action: #selector(checkForUpdates), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings...", action: #selector(showSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        let reloadItem = NSMenuItem(title: "Reload App", action: #selector(reloadApp), keyEquivalent: "R")
        reloadItem.keyEquivalentModifierMask = [.command, .shift]
        appMenu.addItem(reloadItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SubLite", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // File Menu
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New File", action: #selector(newFile), keyEquivalent: "n")
        let newWindowItem = NSMenuItem(title: "New Window", action: #selector(newWindow), keyEquivalent: "N")
        newWindowItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(newWindowItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Open File...", action: #selector(openFileDialog), keyEquivalent: "o")
        fileMenu.addItem(withTitle: "Quick Open...", action: #selector(quickOpen), keyEquivalent: "p")
        let openFolderItem = NSMenuItem(title: "Open Folder...", action: #selector(openFolderDialog), keyEquivalent: "O")
        openFolderItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(openFolderItem)
        let projectManagerItem = NSMenuItem(title: "Project Manager...", action: #selector(showProjectManager), keyEquivalent: "p")
        projectManagerItem.keyEquivalentModifierMask = [.command, .option]
        fileMenu.addItem(projectManagerItem)
        let openRecentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        recentMenu.delegate = self
        openRecentItem.submenu = recentMenu
        fileMenu.addItem(openRecentItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Auto Save", action: #selector(toggleAutoSave), keyEquivalent: "")
        fileMenu.addItem(withTitle: "Save", action: #selector(saveFile), keyEquivalent: "s")
        let saveAsItem = NSMenuItem(title: "Save As...", action: #selector(saveFileAs), keyEquivalent: "S")
        saveAsItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(saveAsItem)
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // Edit Menu (routes to First Responder)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Find...", action: #selector(showFind), keyEquivalent: "f")
        let replaceItem = NSMenuItem(title: "Find & Replace...", action: #selector(showReplace), keyEquivalent: "f")
        replaceItem.keyEquivalentModifierMask = [.command, .option]
        editMenu.addItem(replaceItem)
        let globalSearchItem = NSMenuItem(title: "Find in Folder...", action: #selector(showGlobalSearch), keyEquivalent: "F")
        globalSearchItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(globalSearchItem)
        editMenu.addItem(withTitle: "Find Next", action: #selector(findNext), keyEquivalent: "g")
        let findPrev = NSMenuItem(title: "Find Previous", action: #selector(findPrevious), keyEquivalent: "G")
        findPrev.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(findPrev)
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // View Menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Toggle Sidebar", action: #selector(toggleSidebar), keyEquivalent: "b")
        let bottomBarItem = NSMenuItem(title: "Hide Bottom Bar", action: #selector(toggleBottomBar), keyEquivalent: "b")
        bottomBarItem.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(bottomBarItem)
        viewMenu.addItem(withTitle: "Toggle Terminal", action: #selector(toggleTerminal), keyEquivalent: "j")
        let newWebViewItem = NSMenuItem(title: "New WebView", action: #selector(newWebView), keyEquivalent: "w")
        newWebViewItem.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(newWebViewItem)
        let voiceDictateItem = NSMenuItem(title: "Voice Dictate in Terminal", action: #selector(voiceDictate), keyEquivalent: "V")
        voiceDictateItem.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(voiceDictateItem)
        let wrapItem = NSMenuItem(title: "Toggle Word Wrap", action: #selector(toggleWordWrap), keyEquivalent: "z")
        wrapItem.keyEquivalentModifierMask = [.option]
        viewMenu.addItem(wrapItem)
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Project Tint Color...", action: #selector(showProjectTintPicker), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Zoom In", action: #selector(zoomIn), keyEquivalent: "+")
        let zoomInEq = NSMenuItem(title: "Zoom In", action: #selector(zoomIn), keyEquivalent: "=")
        zoomInEq.isHidden = true
        viewMenu.addItem(zoomInEq)
        viewMenu.addItem(withTitle: "Zoom Out", action: #selector(zoomOut), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "Actual Size", action: #selector(resetZoom), keyEquivalent: "0")
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func checkForUpdates() {
        AppUpdater.shared.checkForUpdates(interactive: true)
    }

    @objc private func showSettings() {
        SettingsWindowController.shared.showSettings()
    }

    private func collectCurrentSession() -> [[String: String]] {
        var session: [[String: String]] = []
        for controller in windowControllers {
            controller.prepareForClose()
            var entry: [String: String] = [:]
            if let folder = controller.currentFolderURL {
                entry["folder"] = folder.path
            }
            if let file = controller.currentFileURL {
                entry["file"] = file.path
            }
            if !entry.isEmpty {
                session.append(entry)
            }
        }
        return session
    }

    private func persistSessionForRestart() {
        let session = collectCurrentSession()
        if session.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.reloadSessionKey)
        } else {
            UserDefaults.standard.set(session, forKey: Self.reloadSessionKey)
        }
        UserDefaults.standard.synchronize()
    }

    @objc private func reloadApp() {
        relaunchApp(withSession: collectCurrentSession())
    }

    private func restartApp(switchingController target: EditorWindowController, toFolder url: URL) {
        let standardized = url.standardizedFileURL
        RecentProjectsStore.shared.record(standardized)

        var session: [[String: String]] = []
        var replacedTarget = false
        for controller in windowControllers {
            controller.prepareForClose()
            if controller === target {
                session.append(["folder": standardized.path])
                replacedTarget = true
            } else {
                var entry: [String: String] = [:]
                if let folder = controller.currentFolderURL {
                    entry["folder"] = folder.path
                }
                if let file = controller.currentFileURL {
                    entry["file"] = file.path
                }
                if !entry.isEmpty {
                    session.append(entry)
                }
            }
        }
        if !replacedTarget {
            session.append(["folder": standardized.path])
        }

        relaunchApp(withSession: session)
    }

    private func relaunchApp(withSession session: [[String: String]]) {
        if session.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.reloadSessionKey)
        } else {
            UserDefaults.standard.set(session, forKey: Self.reloadSessionKey)
        }
        UserDefaults.standard.synchronize()

        let bundleURL = Bundle.main.bundleURL
        let task = Process()
        if bundleURL.pathExtension == "app" {
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            task.arguments = ["-n", bundleURL.path]
        } else if let execURL = Bundle.main.executableURL {
            task.executableURL = execURL
        }
        try? task.run()
        NSApplication.shared.terminate(nil)
    }

    @objc private func newWindow() {
        let controller = createWindowController()
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        AppUpdater.shared.scheduleLaunchCheck()
    }

    @objc private func newFile() {
        let controller = activeEditorController ?? {
            let c = createWindowController()
            c.showWindow(nil)
            return c
        }()
        controller.newFile()
    }

    @objc private func saveFile() { activeEditorController?.saveFile() }
    @objc private func saveFileAs() { activeEditorController?.saveFileAs() }
    @objc private func showFind() { activeEditorController?.showFindBar(focusReplace: false) }
    @objc private func showReplace() { activeEditorController?.showFindBar(focusReplace: true) }
    @objc private func showGlobalSearch() { activeEditorController?.showGlobalSearch() }
    @objc private func findNext() { activeEditorController?.stepMatch(delta: 1) }
    @objc private func findPrevious() { activeEditorController?.stepMatch(delta: -1) }
    @objc private func toggleSidebar() { activeEditorController?.toggleSidebar() }
    @objc private func toggleBottomBar() { activeEditorController?.toggleBottomBar() }
    @objc private func toggleTerminal() { activeEditorController?.toggleTerminal() }
    @objc private func newWebView() { activeEditorController?.addWebViewPane() }
    @objc private func voiceDictate() { activeEditorController?.triggerVoiceDictate() }
    @objc private func toggleWordWrap() { activeEditorController?.toggleWordWrap() }
    @objc private func showProjectTintPicker() { activeEditorController?.showProjectTintPicker() }
    @objc private func zoomIn() { activeEditorController?.zoomIn() }
    @objc private func zoomOut() { activeEditorController?.zoomOut() }
    @objc private func resetZoom() { activeEditorController?.resetZoom() }
    @objc private func quickOpen() { activeEditorController?.showQuickOpen() }
    @objc private func showProjectManager() {
        let controller = activeEditorController ?? {
            let c = createWindowController()
            c.showWindow(nil)
            return c
        }()
        controller.showProjectManager()
    }
    @objc private func toggleAutoSave() { activeEditorController?.toggleAutoSave() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let projects = RecentProjectsStore.shared.allProjects()
        if projects.isEmpty {
            let empty = NSMenuItem(title: "No Recent Projects", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for project in projects {
            let item = NSMenuItem(
                title: "\(project.name) — \(project.displayPath)",
                action: #selector(openRecentProjectFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = project.url
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let clearItem = NSMenuItem(title: "Clear Recent Projects", action: #selector(clearRecentProjects), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)
    }

    @objc private func openRecentProjectFromMenu(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            let alert = NSAlert()
            alert.messageText = "Folder Not Found"
            alert.informativeText = "“\(url.path)” no longer exists. Remove it from Recent Projects?"
            alert.addButton(withTitle: "Remove")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                RecentProjectsStore.shared.remove(url)
            }
            return
        }
        let target = activeEditorController ?? {
            let c = createWindowController()
            c.showWindow(nil)
            return c
        }()
        target.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        target.handleIncomingFolders([url])
    }

    @objc private func clearRecentProjects() {
        RecentProjectsStore.shared.clear()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleAutoSave) {
            let enabled = activeEditorController?.isAutoSaveEnabled ?? true
            menuItem.state = enabled ? .on : .off
        } else if menuItem.action == #selector(toggleWordWrap) {
            let enabled = activeEditorController?.isWordWrapEnabled ?? false
            menuItem.state = enabled ? .on : .off
        } else if menuItem.action == #selector(toggleBottomBar) {
            let hidden = activeEditorController?.isBottomBarHidden ?? false
            menuItem.title = hidden ? "Show Bottom Bar" : "Hide Bottom Bar"
        } else if menuItem.action == #selector(showProjectTintPicker) {
            return activeEditorController?.hasOpenFolder ?? false
        }
        return true
    }

    @objc private func openFileDialog() {
        let controller = activeEditorController ?? {
            let c = createWindowController()
            c.showWindow(nil)
            return c
        }()
        controller.openFileDialog()
    }

    @objc private func openFolderDialog() {
        if let controller = activeEditorController {
            controller.openFolderDialog()
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = true
            if panel.runModal() == .OK, !panel.urls.isEmpty {
                openFoldersInNewWindows(panel.urls)
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
