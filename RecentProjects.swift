import AppKit

struct RecentProject {
    let url: URL
    let name: String
    let displayPath: String
    let lastOpened: Date

    var exists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}

final class RecentProjectsStore {
    static let shared = RecentProjectsStore()
    static let didChangeNotification = Notification.Name("SubLite.RecentProjectsDidChange")

    private struct StoredEntry: Codable {
        let path: String
        let lastOpened: TimeInterval
    }

    private let defaultsKey = "SubLite.RecentProjects"
    private let maxEntries = 25

    private init() {}

    func allProjects() -> [RecentProject] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([StoredEntry].self, from: data) else {
            return []
        }
        let home = NSHomeDirectory()
        return decoded.map { item in
            let url = URL(fileURLWithPath: item.path).standardizedFileURL
            let display: String
            if item.path == home {
                display = "~"
            } else if item.path.hasPrefix(home + "/") {
                display = "~" + item.path.dropFirst(home.count)
            } else {
                display = item.path
            }
            return RecentProject(
                url: url,
                name: url.lastPathComponent.isEmpty ? item.path : url.lastPathComponent,
                displayPath: display,
                lastOpened: Date(timeIntervalSince1970: item.lastOpened)
            )
        }
    }

    func record(_ folderURL: URL) {
        let standardized = folderURL.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir),
              isDir.boolValue else { return }

        var list = loadRaw().filter { URL(fileURLWithPath: $0.path).standardizedFileURL != standardized }
        list.insert(StoredEntry(path: standardized.path, lastOpened: Date().timeIntervalSince1970), at: 0)
        if list.count > maxEntries {
            list.removeLast(list.count - maxEntries)
        }
        saveRaw(list)
        NSDocumentController.shared.noteNewRecentDocumentURL(standardized)
    }

    func remove(_ folderURL: URL) {
        let standardized = folderURL.standardizedFileURL
        let updated = loadRaw().filter { URL(fileURLWithPath: $0.path).standardizedFileURL != standardized }
        saveRaw(updated)
        syncSystemRecentDocuments()
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        NSDocumentController.shared.clearRecentDocuments(nil)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func syncSystemRecentDocuments() {
        let existing = allProjects().filter { $0.exists }
        NSDocumentController.shared.clearRecentDocuments(nil)
        for project in existing.reversed() {
            NSDocumentController.shared.noteNewRecentDocumentURL(project.url)
        }
    }

    private func loadRaw() -> [StoredEntry] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([StoredEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveRaw(_ entries: [StoredEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }
}

/// Shared row view displaying a recent project's folder icon, name, path, optional "Current" tag,
/// plus quick actions to open in a new window or remove from recents.
final class ProjectRowView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let currentBadge = NSTextField(labelWithString: "Current")
    private let newWindowBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "macwindow.badge.plus", accessibilityDescription: "Open in New Window")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let removeBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Remove from Recent")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)) ?? NSImage(),
        target: nil,
        action: nil
    )

    private var projectURL: URL?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { updateHoverAppearance() }
    }

    var onOpenInNewWindow: ((URL) -> Void)?
    var onRemove: ((URL) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func setupUI() {
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        nameLabel.textColor = .white
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = NSColor(white: 0.62, alpha: 1.0)
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        currentBadge.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        currentBadge.textColor = NSColor(hex: 0x61AFEF)
        currentBadge.wantsLayer = true
        currentBadge.layer?.backgroundColor = NSColor(hex: 0x61AFEF, alpha: 0.16).cgColor
        currentBadge.layer?.cornerRadius = 4
        currentBadge.alignment = .center
        currentBadge.setContentHuggingPriority(.required, for: .horizontal)
        currentBadge.translatesAutoresizingMaskIntoConstraints = false

        for btn in [newWindowBtn, removeBtn] {
            btn.isBordered = false
            btn.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
            btn.target = self
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.isHidden = true
        }
        newWindowBtn.toolTip = "Open in New Window"
        newWindowBtn.action = #selector(newWindowClicked)
        removeBtn.toolTip = "Remove from Recent Projects"
        removeBtn.action = #selector(removeClicked)

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(pathLabel)
        addSubview(currentBadge)
        addSubview(newWindowBtn)
        addSubview(removeBtn)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: currentBadge.leadingAnchor, constant: -8),

            pathLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            pathLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: newWindowBtn.leadingAnchor, constant: -8),

            removeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            removeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeBtn.widthAnchor.constraint(equalToConstant: 22),
            removeBtn.heightAnchor.constraint(equalToConstant: 22),

            newWindowBtn.trailingAnchor.constraint(equalTo: removeBtn.leadingAnchor, constant: -4),
            newWindowBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            newWindowBtn.widthAnchor.constraint(equalToConstant: 22),
            newWindowBtn.heightAnchor.constraint(equalToConstant: 22),

            currentBadge.trailingAnchor.constraint(equalTo: newWindowBtn.leadingAnchor, constant: -8),
            currentBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            currentBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 50)
        ])
    }

    func configure(with project: RecentProject, isCurrent: Bool) {
        self.projectURL = project.url
        let available = project.exists
        let symbolName = available ? "folder.fill" : "questionmark.folder"
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Folder")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        iconView.contentTintColor = available ? NSColor(hex: 0x61AFEF) : Theme.comment
        nameLabel.stringValue = project.name
        nameLabel.textColor = available ? .white : Theme.comment
        pathLabel.stringValue = available ? project.displayPath : "\(project.displayPath) (Missing)"
        currentBadge.isHidden = !isCurrent
        updateHoverAppearance()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    private func updateHoverAppearance() {
        layer?.backgroundColor = isHovered ? NSColor(white: 1.0, alpha: 0.08).cgColor : NSColor.clear.cgColor
        newWindowBtn.isHidden = !isHovered
        removeBtn.isHidden = !isHovered
    }

    @objc private func newWindowClicked() {
        guard let url = projectURL else { return }
        onOpenInNewWindow?(url)
    }

    @objc private func removeClicked() {
        guard let url = projectURL else { return }
        onRemove?(url)
    }
}

/// Start / Welcome view shown instead of the blank editor screen when launched without a folder or file.
final class RecentProjectsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "No recent projects yet. Open or drag a folder anywhere to start.")
    private let clearBtn = HandCursorButton(title: "Clear", target: nil, action: nil)
    private var projects: [RecentProject] = []
    private var observer: NSObjectProtocol?

    var onOpenProject: ((URL) -> Void)?
    var onOpenInNewWindow: ((URL) -> Void)?
    var onOpenFolderRequested: (() -> Void)?
    var onOpenFileRequested: (() -> Void)?
    var onNewFileRequested: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        setupUI()
        reloadProjects()
        observer = NotificationCenter.default.addObserver(
            forName: RecentProjectsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadProjects()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit {
        if let obs = observer { NotificationCenter.default.removeObserver(obs) }
    }

    private func setupUI() {
        let card = NSView()
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage ?? NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "SubLite")
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: "SubLite")
        titleLabel.font = NSFont.systemFont(ofSize: 26, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let subtitleLabel = NSTextField(labelWithString: "Open a recent project or start a new workspace")
        subtitleLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.65, alpha: 1.0)
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let openFolderBtn = makeActionButton("Open Folder…", symbol: "folder", action: #selector(openFolderClicked))
        let openFileBtn = makeActionButton("Open File…", symbol: "doc", action: #selector(openFileClicked))
        let newFileBtn = makeActionButton("New File", symbol: "doc.badge.plus", action: #selector(newFileClicked))

        let actionsStack = NSStackView(views: [openFolderBtn, openFileBtn, newFileBtn])
        actionsStack.orientation = .horizontal
        actionsStack.spacing = 10
        actionsStack.translatesAutoresizingMaskIntoConstraints = false

        let recentHeader = NSTextField(labelWithString: "RECENT PROJECTS")
        recentHeader.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        recentHeader.textColor = NSColor(white: 0.58, alpha: 1.0)
        recentHeader.translatesAutoresizingMaskIntoConstraints = false

        clearBtn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20)
        clearBtn.target = self
        clearBtn.action = #selector(clearClicked)
        clearBtn.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("RecentWelcomeCol"))
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = 50
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.selectionHighlightStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let listContainer = NSView()
        listContainer.wantsLayer = true
        listContainer.layer?.backgroundColor = NSColor(white: 0.0, alpha: 0.18).cgColor
        listContainer.layer?.cornerRadius = 12
        listContainer.layer?.borderWidth = 1
        listContainer.layer?.borderColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        listContainer.translatesAutoresizingMaskIntoConstraints = false
        listContainer.addSubview(scrollView)

        emptyLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        emptyLabel.textColor = NSColor(white: 0.55, alpha: 1.0)
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        listContainer.addSubview(emptyLabel)

        card.addSubview(iconView)
        card.addSubview(titleLabel)
        card.addSubview(subtitleLabel)
        card.addSubview(actionsStack)
        card.addSubview(recentHeader)
        card.addSubview(clearBtn)
        card.addSubview(listContainer)

        let cardWidth = card.widthAnchor.constraint(equalToConstant: 560)
        cardWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardWidth,
            card.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -60),
            card.widthAnchor.constraint(greaterThanOrEqualToConstant: 360),
            card.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, constant: -40),

            iconView.topAnchor.constraint(equalTo: card.topAnchor),
            iconView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48),

            titleLabel.topAnchor.constraint(equalTo: iconView.topAnchor, constant: 2),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 14),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),

            actionsStack.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 20),
            actionsStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),

            recentHeader.topAnchor.constraint(equalTo: actionsStack.bottomAnchor, constant: 24),
            recentHeader.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 2),

            clearBtn.centerYAnchor.constraint(equalTo: recentHeader.centerYAnchor),
            clearBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor),

            listContainer.topAnchor.constraint(equalTo: recentHeader.bottomAnchor, constant: 8),
            listContainer.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            listContainer.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            listContainer.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            listContainer.heightAnchor.constraint(equalToConstant: 300),

            scrollView.topAnchor.constraint(equalTo: listContainer.topAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor, constant: -6),

            emptyLabel.centerXAnchor.constraint(equalTo: listContainer.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: listContainer.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: listContainer.leadingAnchor, constant: 20),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: listContainer.trailingAnchor, constant: -20)
        ])
    }

    private func makeActionButton(_ title: String, symbol: String, action: Selector) -> HandCursorButton {
        let btn = HandCursorButton(title: title, target: self, action: action)
        btn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 12, fixedHeight: 28)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        btn.imagePosition = .imageLeading
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }

    func reloadProjects() {
        projects = RecentProjectsStore.shared.allProjects()
        emptyLabel.isHidden = !projects.isEmpty
        clearBtn.isHidden = projects.isEmpty
        tableView.reloadData()
    }

    @objc private func openFolderClicked() { onOpenFolderRequested?() }
    @objc private func openFileClicked() { onOpenFileRequested?() }
    @objc private func newFileClicked() { onNewFileRequested?() }
    @objc private func clearClicked() { RecentProjectsStore.shared.clear() }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < projects.count else { return }
        openProjectAtRow(row)
    }

    private func openProjectAtRow(_ row: Int) {
        let project = projects[row]
        if project.exists {
            onOpenProject?(project.url)
        } else {
            let alert = NSAlert()
            alert.messageText = "Folder Not Found"
            alert.informativeText = "“\(project.displayPath)” could not be found. Remove it from Recent Projects?"
            alert.addButton(withTitle: "Remove")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                RecentProjectsStore.shared.remove(project.url)
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return projects.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("WelcomeProjectRow")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? ProjectRowView) ?? {
            let v = ProjectRowView()
            v.identifier = id
            return v
        }()
        cell.configure(with: projects[row], isCurrent: false)
        cell.onOpenInNewWindow = { [weak self] url in self?.onOpenInNewWindow?(url) }
        cell.onRemove = { url in RecentProjectsStore.shared.remove(url) }
        return cell
    }
}

/// Floating Project Manager switcher accessible anytime (`⌥⌘P` or button/menu),
/// letting users filter, open/switch, open in a new window, or remove recent projects.
final class ProjectManagerPanel: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSTextField()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "No matching recent projects")
    private var heightConstraint: NSLayoutConstraint!

    private var allProjects: [RecentProject] = []
    private var filtered: [RecentProject] = []
    private var currentProjectURL: URL?
    private let rowHeight: CGFloat = 48
    private let maxVisibleRows = 8

    var onSelectProject: ((URL, Bool) -> Void)? // (url, inNewWindow)
    var onOpenNewFolderRequested: (() -> Void)?
    var onClose: (() -> Void)?

    private var observer: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.sidebarBg.cgColor
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.5
        layer?.shadowRadius = 18
        layer?.shadowOffset = NSSize(width: 0, height: -6)
        setupUI()
        observer = NotificationCenter.default.addObserver(
            forName: RecentProjectsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, !self.isHidden else { return }
            self.reloadAndFilter()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit {
        if let obs = observer { NotificationCenter.default.removeObserver(obs) }
    }

    private func setupUI() {
        searchField.placeholderString = "Switch recent project (⌥⌘P)..."
        searchField.font = NSFont.systemFont(ofSize: 13)
        searchField.isBordered = false
        searchField.drawsBackground = true
        searchField.backgroundColor = Theme.background
        searchField.textColor = .white
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let searchBox = NSView()
        searchBox.wantsLayer = true
        searchBox.layer?.backgroundColor = Theme.background.cgColor
        searchBox.layer?.cornerRadius = 6
        searchBox.layer?.borderWidth = 1
        searchBox.layer?.borderColor = NSColor(hex: 0x61AFEF, alpha: 0.65).cgColor
        searchBox.translatesAutoresizingMaskIntoConstraints = false
        searchBox.addSubview(searchField)

        let openFolderBtn = HandCursorButton(title: "Open Folder…", target: self, action: #selector(openFolderClicked))
        openFolderBtn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 11.5, fixedHeight: 26)
        openFolderBtn.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "Open Folder")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        openFolderBtn.imagePosition = .imageLeading
        openFolderBtn.setContentHuggingPriority(.required, for: .horizontal)
        openFolderBtn.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ProjectManagerCol"))
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = Theme.sidebarBg
        tableView.rowHeight = rowHeight
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        emptyLabel.textColor = Theme.comment
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(searchBox)
        addSubview(openFolderBtn)
        addSubview(scrollView)
        addSubview(emptyLabel)

        heightConstraint = scrollView.heightAnchor.constraint(equalToConstant: 48)

        NSLayoutConstraint.activate([
            searchBox.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            searchBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            searchBox.trailingAnchor.constraint(equalTo: openFolderBtn.leadingAnchor, constant: -8),
            searchBox.heightAnchor.constraint(equalToConstant: 30),

            searchField.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -8),
            searchField.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            openFolderBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            openFolderBtn.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            scrollView.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            heightConstraint,

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])
    }

    func openManager(currentFolder: URL?) {
        currentProjectURL = currentFolder?.standardizedFileURL
        isHidden = false
        searchField.stringValue = ""
        reloadAndFilter()
        window?.makeFirstResponder(searchField)
    }

    func closeManager() {
        isHidden = true
        onClose?()
    }

    private func reloadAndFilter() {
        allProjects = RecentProjectsStore.shared.allProjects()
        updateFilter(searchField.stringValue)
    }

    private func updateFilter(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty {
            filtered = allProjects
        } else {
            filtered = allProjects.filter {
                $0.name.lowercased().contains(trimmed) || $0.displayPath.lowercased().contains(trimmed)
            }
        }
        emptyLabel.isHidden = !filtered.isEmpty
        tableView.reloadData()
        let visibleCount = max(1, min(maxVisibleRows, filtered.count))
        heightConstraint.constant = CGFloat(visibleCount) * rowHeight
        if !filtered.isEmpty {
            let initialRow = (filtered.count > 1 && filtered[0].url == currentProjectURL) ? 1 : 0
            tableView.selectRowIndexes(IndexSet(integer: initialRow), byExtendingSelection: false)
            tableView.scrollRowToVisible(initialRow)
        }
    }

    @objc private func openFolderClicked() {
        closeManager()
        onOpenNewFolderRequested?()
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < filtered.count else { return }
        let newWindow = NSEvent.modifierFlags.contains(.command)
        activateProject(filtered[row], inNewWindow: newWindow)
    }

    private func activateProject(_ project: RecentProject, inNewWindow: Bool) {
        guard project.exists else {
            RecentProjectsStore.shared.remove(project.url)
            return
        }
        closeManager()
        onSelectProject?(project.url, inNewWindow)
    }

    // MARK: - NSTextFieldDelegate & Keyboard Navigation
    func controlTextDidChange(_ obj: Notification) {
        updateFilter(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            guard !filtered.isEmpty else { return true }
            let next = max(0, tableView.selectedRow - 1)
            tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            tableView.scrollRowToVisible(next)
            return true
        case #selector(NSResponder.moveDown(_:)):
            guard !filtered.isEmpty else { return true }
            let next = min(filtered.count - 1, tableView.selectedRow + 1)
            tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            tableView.scrollRowToVisible(next)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
            if row < filtered.count {
                let newWindow = NSEvent.modifierFlags.contains(.command)
                activateProject(filtered[row], inNewWindow: newWindow)
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            closeManager()
            return true
        default:
            return false
        }
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate
    func numberOfRows(in tableView: NSTableView) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("ProjectManagerRow")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? ProjectRowView) ?? {
            let v = ProjectRowView()
            v.identifier = id
            return v
        }()
        let project = filtered[row]
        let isCurrent = (currentProjectURL != nil && project.url == currentProjectURL)
        cell.configure(with: project, isCurrent: isCurrent)
        cell.onOpenInNewWindow = { [weak self] url in
            guard let self = self else { return }
            self.closeManager()
            self.onSelectProject?(url, true)
        }
        cell.onRemove = { url in
            RecentProjectsStore.shared.remove(url)
        }
        return cell
    }
}
