import AppKit

final class FileNode {
    let url: URL
    let name: String
    let isDirectory: Bool
    private var loadedChildren: [FileNode]?

    init(url: URL) {
        self.url = url
        self.name = url.lastPathComponent
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        self.isDirectory = isDir.boolValue
    }

    var children: [FileNode] {
        if let loaded = loadedChildren { return loaded }
        guard isDirectory else { return [] }
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )) ?? []

        let nodes = items
            .filter { $0.lastPathComponent != "node_modules" && $0.lastPathComponent != ".git" }
            .map { FileNode(url: $0) }
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        loadedChildren = nodes
        return nodes
    }
}

private final class SidebarDropContainerView: NSView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) else {
            return []
        }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }
}

private final class SidebarHeaderView: NSView {
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

private final class AlertInputDelegate: NSObject, NSTextFieldDelegate {
    weak var submitButton: NSButton?

    init(submitButton: NSButton) {
        self.submitButton = submitButton
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        submitButton?.isEnabled = !trimmed.isEmpty
    }
}

final class FileTreeController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    private let sidebarContainer = SidebarDropContainerView()
    private let sidebarTintView = NSView()
    var containerView: NSView { sidebarContainer }
    let scrollView = NSScrollView()
    let outlineView = NSOutlineView()
    private var headerHeightConstraint: NSLayoutConstraint!
    private let headerLabel = NSTextField(labelWithString: "EXPLORER")
    private let searchBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search in Folder")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let refreshBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh Explorer")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let projectsBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Project Manager")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let openBtn = HandCursorButton(title: "Open Folder", target: nil, action: nil)
    private final class FileTreeCellView: NSTableCellView {
        var iconWidthConstraint: NSLayoutConstraint?
        var iconHeightConstraint: NSLayoutConstraint?

        func applyFontSize(_ fontSize: CGFloat) {
            textField?.font = NSFont.systemFont(ofSize: fontSize)
            let iconSize = max(12, min(32, round(fontSize * 16.0 / 12.0)))
            iconWidthConstraint?.constant = iconSize
            iconHeightConstraint?.constant = iconSize
            imageView?.image?.size = NSSize(width: iconSize, height: iconSize)
        }
    }

    private static let fontSizeKey = "SubLite.SidebarFontSize"
    private static let defaultFontSize: CGFloat = 12

    private let defaults: UserDefaults
    private var rootNode: FileNode?
    private(set) var fontSize: CGFloat
    var onSelectFile: ((URL) -> Void)?
    var onOpenFolderRequested: (() -> Void)?
    var onShowGlobalSearch: (() -> Void)?
    var onShowProjectManager: (() -> Void)?
    var onConfigureTint: (() -> Void)?
    var onDidCreateItem: (() -> Void)?
    var onDropURLs: (([URL]) -> Void)? {
        didSet {
            sidebarContainer.onDropURLs = onDropURLs
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.double(forKey: Self.fontSizeKey)
        self.fontSize = saved > 0 ? min(36, max(9, CGFloat(saved))) : Self.defaultFontSize
        super.init()
        LiquidGlassChrome.applyPaneStyle(sidebarContainer, cornerRadius: 10)
        let vibrancy = NSVisualEffectView()
        vibrancy.material = .sidebar
        vibrancy.blendingMode = .behindWindow
        vibrancy.state = .active
        vibrancy.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(vibrancy)

        sidebarTintView.wantsLayer = true
        sidebarTintView.layer?.backgroundColor = NSColor.clear.cgColor
        sidebarTintView.isHidden = true
        sidebarTintView.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(sidebarTintView)

        NSLayoutConstraint.activate([
            vibrancy.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            vibrancy.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            vibrancy.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            vibrancy.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor),

            sidebarTintView.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            sidebarTintView.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            sidebarTintView.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            sidebarTintView.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor)
        ])

        headerLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        searchBtn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20, circular: true)
        searchBtn.imagePosition = .imageOnly
        searchBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        searchBtn.toolTip = "Search in Folder (⇧⌘F)"
        searchBtn.target = self
        searchBtn.action = #selector(searchClicked)
        searchBtn.translatesAutoresizingMaskIntoConstraints = false

        refreshBtn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20, circular: true)
        refreshBtn.imagePosition = .imageOnly
        refreshBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        refreshBtn.toolTip = "Refresh Explorer"
        refreshBtn.target = self
        refreshBtn.action = #selector(refreshClicked)
        refreshBtn.translatesAutoresizingMaskIntoConstraints = false

        projectsBtn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20, circular: true)
        projectsBtn.imagePosition = .imageOnly
        projectsBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        projectsBtn.toolTip = "Project Manager (⌥⌘P)"
        projectsBtn.target = self
        projectsBtn.action = #selector(projectsClicked)
        projectsBtn.translatesAutoresizingMaskIntoConstraints = false

        openBtn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20)
        openBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        openBtn.setContentHuggingPriority(.required, for: .horizontal)
        openBtn.target = self
        openBtn.action = #selector(openFolderClicked)
        openBtn.translatesAutoresizingMaskIntoConstraints = false

        let header = SidebarHeaderView()
        header.onClick = { [weak self] in
            guard let self = self else { return }
            self.outlineView.window?.makeFirstResponder(self.outlineView)
        }
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(headerLabel)
        header.addSubview(searchBtn)
        header.addSubview(refreshBtn)
        header.addSubview(projectsBtn)
        header.addSubview(openBtn)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("FileColumn"))
        column.title = "Folder"
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.backgroundColor = .clear
        outlineView.rowHeight = rowHeight(for: fontSize)
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.indentationPerLevel = 14
        outlineView.target = self
        outlineView.action = #selector(rowClicked)
        outlineView.registerForDraggedTypes([.fileURL])

        let contextMenu = NSMenu()
        contextMenu.delegate = self
        outlineView.menu = contextMenu

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        sidebarContainer.addSubview(header)
        sidebarContainer.addSubview(scrollView)

        headerHeightConstraint = header.heightAnchor.constraint(equalToConstant: 30)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            header.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            headerHeightConstraint,

            headerLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
            headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: searchBtn.leadingAnchor, constant: -6),
            headerLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            openBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            openBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            projectsBtn.trailingAnchor.constraint(equalTo: openBtn.leadingAnchor, constant: -4),
            projectsBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            refreshBtn.trailingAnchor.constraint(equalTo: projectsBtn.leadingAnchor, constant: -4),
            refreshBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            searchBtn.trailingAnchor.constraint(equalTo: refreshBtn.leadingAnchor, constant: -4),
            searchBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor)
        ])
        updateHeaderScale()
    }

    @objc private func openFolderClicked() {
        onOpenFolderRequested?()
    }

    @objc private func searchClicked() {
        onShowGlobalSearch?()
    }

    func isPointInSearchButton(_ windowPoint: NSPoint) -> Bool {
        guard !searchBtn.isHidden, searchBtn.window != nil else { return false }
        return searchBtn.convert(searchBtn.bounds, to: nil).contains(windowPoint)
    }

    @objc private func projectsClicked() {
        onShowProjectManager?()
    }

    func isPointInProjectsButton(_ windowPoint: NSPoint) -> Bool {
        guard !projectsBtn.isHidden, projectsBtn.window != nil else { return false }
        return projectsBtn.convert(projectsBtn.bounds, to: nil).contains(windowPoint)
    }

    @objc private func refreshClicked() {
        outlineView.window?.makeFirstResponder(outlineView)
        refreshFolder()
    }

    func refreshFolder() {
        guard let root = rootNode else { return }
        var expandedURLs = Set<URL>()
        for row in 0..<outlineView.numberOfRows {
            if let node = outlineView.item(atRow: row) as? FileNode,
               node.isDirectory,
               outlineView.isItemExpanded(node) {
                expandedURLs.insert(node.url.standardizedFileURL)
            }
        }

        loadFolder(root.url)
        if let newRoot = rootNode {
            reexpandExpandedNodes(in: newRoot, expandedURLs: expandedURLs)
        }
    }

    private func reexpandExpandedNodes(in node: FileNode, expandedURLs: Set<URL>) {
        for child in node.children where child.isDirectory {
            if expandedURLs.contains(child.url.standardizedFileURL) {
                outlineView.expandItem(child)
                reexpandExpandedNodes(in: child, expandedURLs: expandedURLs)
            }
        }
    }

    func loadFolder(_ url: URL) {
        rootNode = FileNode(url: url)
        headerLabel.stringValue = url.lastPathComponent.uppercased()
        outlineView.reloadData()
        if let root = rootNode {
            outlineView.expandItem(root)
        }
    }

    func setTint(_ tint: ProjectTint?) {
        if let tint = tint {
            sidebarTintView.layer?.backgroundColor = tint.blendedColor.cgColor
            sidebarTintView.isHidden = false
        } else {
            sidebarTintView.layer?.backgroundColor = NSColor.clear.cgColor
            sidebarTintView.isHidden = true
        }
    }

    @objc private func rowClicked() {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? FileNode else { return }
        if node.isDirectory {
            if outlineView.isItemExpanded(node) {
                outlineView.collapseItem(node)
            } else {
                outlineView.expandItem(node)
            }
        } else {
            onSelectFile?(node.url)
        }
    }

    // MARK: - Context Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = outlineView.clickedRow
        let clickedNode = row >= 0 ? (outlineView.item(atRow: row) as? FileNode) : nil
        guard let node = clickedNode ?? rootNode else { return }

        let targetDirectoryURL = node.isDirectory ? node.url : node.url.deletingLastPathComponent()

        let newFileItem = NSMenuItem(title: "New File...", action: #selector(newFileFromMenu(_:)), keyEquivalent: "")
        newFileItem.target = self
        newFileItem.representedObject = targetDirectoryURL
        menu.addItem(newFileItem)

        let newFolderItem = NSMenuItem(title: "New Folder...", action: #selector(newFolderFromMenu(_:)), keyEquivalent: "")
        newFolderItem.target = self
        newFolderItem.representedObject = targetDirectoryURL
        menu.addItem(newFolderItem)

        menu.addItem(.separator())

        let finderItem = NSMenuItem(title: "Open in Finder", action: #selector(openInFinderFromMenu(_:)), keyEquivalent: "")
        finderItem.target = self
        finderItem.representedObject = node
        menu.addItem(finderItem)

        let terminalItem = NSMenuItem(title: "Open in Terminal", action: #selector(openInTerminalFromMenu(_:)), keyEquivalent: "")
        terminalItem.target = self
        terminalItem.representedObject = node
        menu.addItem(terminalItem)

        if rootNode != nil {
            menu.addItem(.separator())
            let tintItem = NSMenuItem(title: "Project Tint Color...", action: #selector(configureTintFromMenu), keyEquivalent: "")
            tintItem.target = self
            menu.addItem(tintItem)
        }
    }

    @objc private func configureTintFromMenu() {
        onConfigureTint?()
    }

    @objc private func newFileFromMenu(_ sender: NSMenuItem) {
        guard let directoryURL = sender.representedObject as? URL else { return }
        promptForNewItem(isFolder: false, in: directoryURL)
    }

    @objc private func newFolderFromMenu(_ sender: NSMenuItem) {
        guard let directoryURL = sender.representedObject as? URL else { return }
        promptForNewItem(isFolder: true, in: directoryURL)
    }

    private func promptForNewItem(isFolder: Bool, in directoryURL: URL) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSImage(
            systemSymbolName: isFolder ? "folder.badge.plus" : "doc.badge.plus",
            accessibilityDescription: isFolder ? "New Folder" : "New File"
        )
        alert.messageText = isFolder ? "New Folder" : "New File"
        alert.informativeText = "Create in \"\(directoryURL.lastPathComponent)\":"

        let inputField = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        inputField.placeholderString = isFolder ? "Folder name" : "File name"
        inputField.usesSingleLineMode = true
        inputField.lineBreakMode = .byTruncatingHead
        alert.accessoryView = inputField

        let createButton = alert.addButton(withTitle: "Create")
        createButton.isEnabled = false
        alert.addButton(withTitle: "Cancel")

        let inputDelegate = AlertInputDelegate(submitButton: createButton)
        inputField.delegate = inputDelegate
        alert.layout()
        alert.window.initialFirstResponder = inputField

        if let window = outlineView.window {
            alert.beginSheetModal(for: window) { [weak self] response in
                withExtendedLifetime(inputDelegate) {
                    guard response == .alertFirstButtonReturn else { return }
                    self?.createItem(named: inputField.stringValue, isFolder: isFolder, in: directoryURL)
                }
            }
            DispatchQueue.main.async {
                alert.window.makeFirstResponder(inputField)
            }
        } else {
            let response = alert.runModal()
            withExtendedLifetime(inputDelegate) {
                if response == .alertFirstButtonReturn {
                    createItem(named: inputField.stringValue, isFolder: isFolder, in: directoryURL)
                }
            }
        }
    }

    enum CreateItemError: Error, Equatable {
        case emptyName
        case leadingSlash
        case invalidPathComponent(isFolder: Bool)
        case alreadyExists(trimmedName: String, parentName: String, isFolder: Bool)
        case filesystemError(String, isFolder: Bool)

        var alertTitle: String {
            switch self {
            case .emptyName, .leadingSlash, .invalidPathComponent:
                return "Invalid Name"
            case .alreadyExists(_, _, let isFolder):
                return isFolder ? "Folder Already Exists" : "File Already Exists"
            case .filesystemError(_, let isFolder):
                return isFolder ? "Could Not Create Folder" : "Could Not Create File"
            }
        }

        var alertMessage: String {
            switch self {
            case .emptyName:
                return "Please enter a name."
            case .leadingSlash:
                return "Please enter a relative name without a leading slash."
            case .invalidPathComponent(let isFolder):
                return "Please enter a valid \(isFolder ? "folder" : "file") name."
            case .alreadyExists(let trimmedName, let parentName, _):
                return "\"\(trimmedName)\" already exists in \"\(parentName)\"."
            case .filesystemError(let message, _):
                return message
            }
        }
    }

    static func createItemOnDisk(named rawName: String, isFolder: Bool, in directoryURL: URL) -> Result<URL, CreateItemError> {
        var trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if isFolder {
            while trimmed.hasSuffix("/") {
                trimmed.removeLast()
            }
        }
        guard !trimmed.isEmpty else { return .failure(.emptyName) }

        if trimmed.hasPrefix("/") {
            return .failure(.leadingSlash)
        }

        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) {
            return .failure(.invalidPathComponent(isFolder: isFolder))
        }

        var destinationURL = directoryURL.standardizedFileURL
        for component in components {
            destinationURL.appendPathComponent(component)
        }
        destinationURL = destinationURL.standardizedFileURL

        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            return .failure(.alreadyExists(
                trimmedName: trimmed,
                parentName: directoryURL.lastPathComponent,
                isFolder: isFolder
            ))
        }

        do {
            if isFolder {
                try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true, attributes: nil)
            } else {
                let parentURL = destinationURL.deletingLastPathComponent()
                try fm.createDirectory(at: parentURL, withIntermediateDirectories: true, attributes: nil)
                if !fm.createFile(atPath: destinationURL.path, contents: Data(), attributes: nil) {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            return .success(destinationURL)
        } catch {
            return .failure(.filesystemError(error.localizedDescription, isFolder: isFolder))
        }
    }

    private func createItem(named rawName: String, isFolder: Bool, in directoryURL: URL) {
        switch Self.createItemOnDisk(named: rawName, isFolder: isFolder, in: directoryURL) {
        case .success(let destinationURL):
            refreshFolder()
            revealNode(at: destinationURL)
            onDidCreateItem?()
            if !isFolder {
                onSelectFile?(destinationURL)
            }
        case .failure(.emptyName):
            return
        case .failure(let error):
            presentErrorAlert(title: error.alertTitle, message: error.alertMessage)
        }
    }

    private func revealNode(at targetURL: URL) {
        guard let root = rootNode else { return }
        let rootComponents = root.url.standardizedFileURL.pathComponents
        let targetComponents = targetURL.standardizedFileURL.pathComponents
        guard targetComponents.count >= rootComponents.count,
              Array(targetComponents.prefix(rootComponents.count)) == rootComponents else { return }

        let relativeComponents = Array(targetComponents.dropFirst(rootComponents.count))
        outlineView.expandItem(root)

        var currentNode = root
        for component in relativeComponents {
            if currentNode.isDirectory {
                outlineView.expandItem(currentNode)
            }
            guard let nextNode = currentNode.children.first(where: { $0.name == component }) else {
                return
            }
            currentNode = nextNode
        }

        let row = outlineView.row(forItem: currentNode)
        if row >= 0 {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            outlineView.scrollRowToVisible(row)
        }
    }

    private func presentErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = outlineView.window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    @objc private func openInFinderFromMenu(_ sender: NSMenuItem) {
        guard let node = sender.representedObject as? FileNode else { return }
        if node.isDirectory {
            NSWorkspace.shared.open(node.url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([node.url])
        }
    }

    @objc private func openInTerminalFromMenu(_ sender: NSMenuItem) {
        guard let node = sender.representedObject as? FileNode else { return }
        let folderURL = node.isDirectory ? node.url : node.url.deletingLastPathComponent()
        let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([folderURL], withApplicationAt: terminalURL, configuration: config, completionHandler: nil)
    }

    // MARK: - NSOutlineViewDataSource Drag & Drop

    func outlineView(
        _ outlineView: NSOutlineView,
        validateDrop info: NSDraggingInfo,
        proposedItem item: Any?,
        proposedChildIndex index: Int
    ) -> NSDragOperation {
        guard info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) else {
            return []
        }
        outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .copy
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        acceptDrop info: NSDraggingInfo,
        item: Any?,
        childIndex index: Int
    ) -> Bool {
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }

    // MARK: - NSOutlineViewDataSource & NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return rootNode == nil ? 0 : 1 }
        return (item as? FileNode)?.children.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil { return rootNode! }
        return (item as! FileNode).children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        return (item as? FileNode)?.isDirectory ?? false
    }

    private func rowHeight(for size: CGFloat) -> CGFloat {
        return max(18, ceil(size + 10))
    }

    func zoomIn() {
        setFontSize(fontSize + 1)
    }

    func zoomOut() {
        setFontSize(fontSize - 1)
    }

    func resetZoom() {
        setFontSize(Self.defaultFontSize)
    }

    private func updateHeaderScale() {
        let scale = min(2.0, max(0.85, fontSize / Self.defaultFontSize))
        let buttonHeight = round(20 * scale)
        let buttonFontSize = (10.5 * scale * 2).rounded() / 2
        let symbolPointSize = (10 * scale * 2).rounded() / 2
        let labelFontSize = (10 * scale * 2).rounded() / 2
        headerHeightConstraint.constant = max(26, buttonHeight + 10)
        headerLabel.font = NSFont.systemFont(ofSize: labelFontSize, weight: .semibold)
        for (btn, symbol) in [
            (searchBtn, "magnifyingglass"),
            (refreshBtn, "arrow.clockwise"),
            (projectsBtn, "square.grid.2x2")
        ] {
            btn.updateLiquidGlassSize(
                fontSize: buttonFontSize,
                fixedHeight: buttonHeight,
                circular: true,
                symbolName: symbol,
                symbolPointSize: symbolPointSize
            )
        }
        openBtn.updateLiquidGlassSize(
            fontSize: buttonFontSize,
            fixedHeight: buttonHeight,
            circular: false
        )
    }

    func setFontSize(_ newSize: CGFloat) {
        let clamped = min(36, max(9, newSize))
        guard clamped != fontSize else { return }
        fontSize = clamped
        defaults.set(Double(clamped), forKey: Self.fontSizeKey)
        outlineView.rowHeight = rowHeight(for: clamped)
        outlineView.enumerateAvailableRowViews { rowView, _ in
            if let cell = rowView.view(atColumn: 0) as? FileTreeCellView {
                cell.applyFontSize(clamped)
            }
        }
        let count = outlineView.numberOfRows
        if count > 0 {
            outlineView.noteHeightOfRows(withIndexesChanged: IndexSet(0..<count))
        }
        updateHeaderScale()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("FileCell")
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? FileTreeCellView) ?? {
            let v = FileTreeCellView()
            v.identifier = id
            let iv = NSImageView()
            iv.imageScaling = .scaleProportionallyDown
            iv.translatesAutoresizingMaskIntoConstraints = false
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingMiddle
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(iv)
            v.addSubview(tf)
            v.imageView = iv
            v.textField = tf
            let wConstraint = iv.widthAnchor.constraint(equalToConstant: 16)
            let hConstraint = iv.heightAnchor.constraint(equalToConstant: 16)
            v.iconWidthConstraint = wConstraint
            v.iconHeightConstraint = hConstraint
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
                iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                wConstraint,
                hConstraint,

                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 5),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()

        let icon = NSWorkspace.shared.icon(forFile: node.url.path)
        cell.imageView?.image = icon
        cell.textField?.stringValue = node.name
        cell.textField?.textColor = node.isDirectory ? Theme.typeOrTag : Theme.text
        cell.applyFontSize(fontSize)
        return cell
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if let item = notification.userInfo?["NSObject"] {
            outlineView.reloadItem(item, reloadChildren: false)
        }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if let item = notification.userInfo?["NSObject"] {
            outlineView.reloadItem(item, reloadChildren: false)
        }
    }
}
