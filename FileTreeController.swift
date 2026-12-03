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
            options: [.skipsHiddenFiles]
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

final class FileTreeController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let containerView = NSView()
    let scrollView = NSScrollView()
    let outlineView = NSOutlineView()
    private let headerLabel = NSTextField(labelWithString: "EXPLORER")
    private let openBtn = HandCursorButton(title: "Open Folder…", target: nil, action: nil)
    private var rootNode: FileNode?
    var onSelectFile: ((URL) -> Void)?
    var onOpenFolderRequested: (() -> Void)?

    override init() {
        super.init()
        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = Theme.sidebarBg.cgColor

        headerLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        headerLabel.textColor = Theme.gutterText
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        openBtn.bezelStyle = .rounded
        openBtn.controlSize = .mini
        openBtn.font = NSFont.systemFont(ofSize: 10)
        openBtn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        openBtn.target = self
        openBtn.action = #selector(openFolderClicked)
        openBtn.translatesAutoresizingMaskIntoConstraints = false

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(headerLabel)
        header.addSubview(openBtn)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("FileColumn"))
        column.title = "Folder"
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.backgroundColor = Theme.sidebarBg
        outlineView.rowHeight = 22
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.indentationPerLevel = 14
        outlineView.target = self
        outlineView.action = #selector(rowClicked)

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Theme.sidebarBg
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        containerView.addSubview(header)
        containerView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: containerView.topAnchor),
            header.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 28),

            headerLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
            headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: openBtn.leadingAnchor, constant: -6),
            headerLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            openBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            openBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
        ])
    }

    @objc private func openFolderClicked() {
        onOpenFolderRequested?()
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

    // MARK: - NSOutlineViewDataSource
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

    // MARK: - NSOutlineViewDelegate
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("FileCell")
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.font = NSFont.systemFont(ofSize: 12)
            tf.lineBreakMode = .byTruncatingMiddle
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(tf)
            v.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()

        let isExpanded = node.isDirectory && outlineView.isItemExpanded(node)
        let prefix = node.isDirectory ? (isExpanded ? "▾ " : "▸ ") : "  "
        cell.textField?.stringValue = prefix + node.name
        cell.textField?.textColor = node.isDirectory ? Theme.typeOrTag : Theme.text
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
