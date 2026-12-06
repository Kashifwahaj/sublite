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

final class FileTreeController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    private let sidebarContainer = SidebarDropContainerView()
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

    private var rootNode: FileNode?
    private(set) var fontSize: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "SubLite.SidebarFontSize")
        return saved > 0 ? min(36, max(9, CGFloat(saved))) : 12
    }()
    var onSelectFile: ((URL) -> Void)?
    var onOpenFolderRequested: (() -> Void)?
    var onShowGlobalSearch: (() -> Void)?
    var onShowProjectManager: (() -> Void)?
    var onDropURLs: (([URL]) -> Void)? {
        didSet {
            sidebarContainer.onDropURLs = onDropURLs
        }
    }

    override init() {
        super.init()
        let vibrancy = NSVisualEffectView()
        vibrancy.material = .sidebar
        vibrancy.blendingMode = .behindWindow
        vibrancy.state = .active
        vibrancy.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(vibrancy)
        NSLayoutConstraint.activate([
            vibrancy.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            vibrancy.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            vibrancy.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            vibrancy.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor)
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
        guard row >= 0, let node = outlineView.item(atRow: row) as? FileNode else { return }

        let finderItem = NSMenuItem(title: "Open in Finder", action: #selector(openInFinderFromMenu(_:)), keyEquivalent: "")
        finderItem.target = self
        finderItem.representedObject = node
        menu.addItem(finderItem)

        let terminalItem = NSMenuItem(title: "Open in Terminal", action: #selector(openInTerminalFromMenu(_:)), keyEquivalent: "")
        terminalItem.target = self
        terminalItem.representedObject = node
        menu.addItem(terminalItem)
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
        UserDefaults.standard.set(Double(clamped), forKey: Self.fontSizeKey)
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
