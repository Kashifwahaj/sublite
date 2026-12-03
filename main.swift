import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var editorController: EditorWindowController?
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()
        let controller = EditorWindowController()
        controller.showWindow(nil)
        self.editorController = controller

        let cliURLs = CommandLine.arguments.dropFirst()
            .filter { !$0.hasPrefix("-") }
            .map { URL(fileURLWithPath: $0) }
        let allURLs = pendingURLs + cliURLs
        if !allURLs.isEmpty {
            controller.handleIncomingURLs(allURLs)
            pendingURLs.removeAll()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // Handles dragging files or folders onto the Dock / App icon
    func application(_ application: NSApplication, open urls: [URL]) {
        if let controller = editorController {
            controller.handleIncomingURLs(urls)
            controller.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    private func setupMenus() {
        let mainMenu = NSMenu()

        // App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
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
        fileMenu.addItem(withTitle: "Open File...", action: #selector(openFileDialog), keyEquivalent: "o")
        let openFolderItem = NSMenuItem(title: "Open Folder...", action: #selector(openFolderDialog), keyEquivalent: "O")
        openFolderItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(openFolderItem)
        fileMenu.addItem(.separator())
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
        viewMenu.addItem(withTitle: "Toggle Terminal", action: #selector(toggleTerminal), keyEquivalent: "j")
        let wrapItem = NSMenuItem(title: "Toggle Word Wrap", action: #selector(toggleWordWrap), keyEquivalent: "z")
        wrapItem.keyEquivalentModifierMask = [.option]
        viewMenu.addItem(wrapItem)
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

    @objc private func reloadApp() {
        let bundlePath = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", bundlePath]
        try? task.run()
        NSApplication.shared.terminate(nil)
    }

    @objc private func newFile() { editorController?.newFile() }
    @objc private func saveFile() { editorController?.saveFile() }
    @objc private func saveFileAs() { editorController?.saveFileAs() }
    @objc private func showFind() { editorController?.showFindBar(focusReplace: false) }
    @objc private func showReplace() { editorController?.showFindBar(focusReplace: true) }
    @objc private func findNext() { editorController?.stepMatch(delta: 1) }
    @objc private func findPrevious() { editorController?.stepMatch(delta: -1) }
    @objc private func toggleSidebar() { editorController?.toggleSidebar() }
    @objc private func toggleTerminal() { editorController?.toggleTerminal() }
    @objc private func toggleWordWrap() { editorController?.toggleWordWrap() }
    @objc private func zoomIn() { editorController?.zoomIn() }
    @objc private func zoomOut() { editorController?.zoomOut() }
    @objc private func resetZoom() { editorController?.resetZoom() }

    @objc private func openFileDialog() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            editorController?.openFile(url)
        }
    }

    @objc private func openFolderDialog() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            editorController?.openFolder(url)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
