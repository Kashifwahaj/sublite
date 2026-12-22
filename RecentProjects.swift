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
    private let defaults: UserDefaults
    private let notificationCenter: NotificationCenter
    private let noteRecentDocument: (URL) -> Void
    private let clearRecentDocuments: () -> Void

    init(
        defaults: UserDefaults = .standard,
        notificationCenter: NotificationCenter = .default,
        noteRecentDocument: @escaping (URL) -> Void = { NSDocumentController.shared.noteNewRecentDocumentURL($0) },
        clearRecentDocuments: @escaping () -> Void = { NSDocumentController.shared.clearRecentDocuments(nil) }
    ) {
        self.defaults = defaults
        self.notificationCenter = notificationCenter
        self.noteRecentDocument = noteRecentDocument
        self.clearRecentDocuments = clearRecentDocuments
    }

    func allProjects() -> [RecentProject] {
        guard let data = defaults.data(forKey: defaultsKey),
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
        noteRecentDocument(standardized)
    }

    func remove(_ folderURL: URL) {
        let standardized = folderURL.standardizedFileURL
        let updated = loadRaw().filter { URL(fileURLWithPath: $0.path).standardizedFileURL != standardized }
        saveRaw(updated)
        syncSystemRecentDocuments()
    }

    func clear() {
        defaults.removeObject(forKey: defaultsKey)
        clearRecentDocuments()
        notificationCenter.post(name: Self.didChangeNotification, object: nil)
    }

    func syncSystemRecentDocuments() {
        let existing = allProjects().filter { $0.exists }
        clearRecentDocuments()
        for project in existing.reversed() {
            noteRecentDocument(project.url)
        }
    }

    private func loadRaw() -> [StoredEntry] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([StoredEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveRaw(_ entries: [StoredEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: defaultsKey)
        }
        notificationCenter.post(name: Self.didChangeNotification, object: nil)
    }
}

struct FolderSessionState: Codable, Equatable {
    var lastFilePath: String?
    var isEditorHidden: Bool
}

/// Persists per-folder last opened file and editor visibility across app launches.
final class FolderSessionStore {
    static let shared = FolderSessionStore()

    private let defaultsKey = "SubLite.FolderSessions"
    private let maxEntries = 100
    private let defaults: UserDefaults
    private let recentPathsProvider: () -> Set<String>

    init(
        defaults: UserDefaults = .standard,
        recentPathsProvider: @escaping () -> Set<String> = {
            Set(RecentProjectsStore.shared.allProjects().map { $0.url.standardizedFileURL.path })
        }
    ) {
        self.defaults = defaults
        self.recentPathsProvider = recentPathsProvider
    }

    func state(for folderURL: URL?) -> FolderSessionState? {
        guard let path = folderURL?.standardizedFileURL.path else { return nil }
        return loadAll()[path]
    }

    func setState(_ state: FolderSessionState, for folderURL: URL) {
        let path = folderURL.standardizedFileURL.path
        var map = loadAll()
        map[path] = state
        if map.count > maxEntries {
            let recentPaths = recentPathsProvider()
            for key in map.keys where key != path && !recentPaths.contains(key) {
                map.removeValue(forKey: key)
                if map.count <= maxEntries { break }
            }
        }
        saveAll(map)
    }

    private func loadAll() -> [String: FolderSessionState] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: FolderSessionState].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveAll(_ map: [String: FolderSessionState]) {
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: defaultsKey)
        }
    }
}

/// Shared row view displaying a recent project's folder icon, name, path, optional "Current" tag,
/// plus quick actions to open in a new window or remove from recents.
final class ProjectRowView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let tintDot = NSView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let currentBadgePill = NSView()
    private let currentBadge = NSTextField(labelWithString: "Current")
    private let trailingStack = NSStackView()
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

    private var nameTrailingConstraint: NSLayoutConstraint!
    private var projectURL: URL?
    private var isProjectAvailable = true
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
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        tintDot.wantsLayer = true
        tintDot.layer?.cornerRadius = 4
        tintDot.layer?.borderWidth = 0.75
        tintDot.layer?.borderColor = NSColor(white: 1.0, alpha: 0.35).cgColor
        tintDot.isHidden = true
        tintDot.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        currentBadgePill.wantsLayer = true
        currentBadgePill.layer?.backgroundColor = NSColor(hex: 0x61AFEF, alpha: 0.20).cgColor
        currentBadgePill.layer?.cornerRadius = 9
        currentBadgePill.layer?.borderWidth = 0.5
        currentBadgePill.layer?.borderColor = NSColor(hex: 0x61AFEF, alpha: 0.40).cgColor
        currentBadgePill.setContentHuggingPriority(.required, for: .horizontal)
        currentBadgePill.setContentCompressionResistancePriority(.required, for: .horizontal)
        currentBadgePill.translatesAutoresizingMaskIntoConstraints = false

        currentBadge.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        currentBadge.textColor = NSColor(hex: 0x61AFEF)
        currentBadge.alignment = .center
        currentBadge.setContentHuggingPriority(.required, for: .horizontal)
        currentBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        currentBadge.translatesAutoresizingMaskIntoConstraints = false
        currentBadgePill.addSubview(currentBadge)

        for btn in [newWindowBtn, removeBtn] {
            btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 22, circular: true)
            btn.target = self
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.isHidden = true
        }
        newWindowBtn.toolTip = "Open in New Window"
        newWindowBtn.action = #selector(newWindowClicked)
        removeBtn.toolTip = "Remove from Recent Projects"
        removeBtn.action = #selector(removeClicked)

        trailingStack.orientation = .horizontal
        trailingStack.alignment = .centerY
        trailingStack.spacing = 6
        trailingStack.detachesHiddenViews = true
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        trailingStack.addArrangedSubview(currentBadgePill)
        trailingStack.addArrangedSubview(newWindowBtn)
        trailingStack.addArrangedSubview(removeBtn)

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(tintDot)
        addSubview(pathLabel)
        addSubview(trailingStack)

        nameTrailingConstraint = nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -8)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            nameTrailingConstraint,

            tintDot.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 6),
            tintDot.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            tintDot.widthAnchor.constraint(equalToConstant: 8),
            tintDot.heightAnchor.constraint(equalToConstant: 8),

            pathLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            pathLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -8),

            currentBadgePill.heightAnchor.constraint(equalToConstant: 18),
            currentBadge.leadingAnchor.constraint(equalTo: currentBadgePill.leadingAnchor, constant: 8),
            currentBadge.trailingAnchor.constraint(equalTo: currentBadgePill.trailingAnchor, constant: -8),
            currentBadge.centerYAnchor.constraint(equalTo: currentBadgePill.centerYAnchor),

            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        projectURL = nil
        isProjectAvailable = true
        onOpenInNewWindow = nil
        onRemove = nil
        isHovered = false
    }

    func configure(with project: RecentProject, isCurrent: Bool) {
        self.projectURL = project.url
        let available = project.exists
        self.isProjectAvailable = available
        let symbolName = available ? "folder.fill" : "questionmark.folder"
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Folder")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        iconView.contentTintColor = available ? NSColor(hex: 0x61AFEF) : Theme.comment
        nameLabel.stringValue = project.name
        nameLabel.textColor = available ? .white : Theme.comment
        pathLabel.stringValue = available ? project.displayPath : "\(project.displayPath) (Missing)"
        if let tint = ProjectTintStore.shared.tint(for: project.url) {
            tintDot.layer?.backgroundColor = tint.baseColor.cgColor
            tintDot.isHidden = false
            nameTrailingConstraint.constant = -22
        } else {
            tintDot.isHidden = true
            nameTrailingConstraint.constant = -8
        }
        currentBadgePill.isHidden = !isCurrent
        refreshHoverState()
        updateHoverAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshHoverState()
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
        refreshHoverState()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    private func refreshHoverState() {
        guard let window = window, window.isKeyWindow, !isHiddenOrHasHiddenAncestor else {
            if isHovered { isHovered = false }
            return
        }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let inside = visibleRect.contains(point)
        if isHovered != inside {
            isHovered = inside
        }
    }

    private func updateHoverAppearance() {
        layer?.backgroundColor = isHovered ? NSColor(white: 1.0, alpha: 0.08).cgColor : NSColor.clear.cgColor
        newWindowBtn.isHidden = !isHovered || !isProjectAvailable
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
    private static let hasCompletedOnboardingKey = "SubLite.HasCompletedCommandOnboarding"

    private let welcomeCard = NSView()
    private let onboardingCard = NSView()
    private let playCommandField = NSTextField()
    private let aiCommandField = NSTextField()
    private let liveCommandField = NSTextField()
    private let micCommandField = NSTextField()
    private let voiceMuteCommandField = NSTextField()
    private let voiceStopCommandField = NSTextField()

    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "No recent projects yet. Open or drag a folder anywhere to start.")
    private let clearBtn = HandCursorButton(title: "Clear", target: nil, action: nil)
    private var projects: [RecentProject] = []
    private var observer: NSObjectProtocol?
    private var tintObserver: NSObjectProtocol?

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
        setupOnboardingUI()
        updateOnboardingVisibility()
        reloadProjects()
        observer = NotificationCenter.default.addObserver(
            forName: RecentProjectsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadProjects()
        }
        tintObserver = NotificationCenter.default.addObserver(
            forName: ProjectTintStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.tableView.reloadData()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit {
        if let obs = observer { NotificationCenter.default.removeObserver(obs) }
        if let tintObs = tintObserver { NotificationCenter.default.removeObserver(tintObs) }
    }

    private func setupUI() {
        let card = welcomeCard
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
        let commandsBtn = makeActionButton("Commands…", symbol: "terminal", action: #selector(showCommandSetupClicked))

        let actionsStack = NSStackView(views: [openFolderBtn, openFileBtn, newFileBtn, commandsBtn])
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
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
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
        listContainer.translatesAutoresizingMaskIntoConstraints = false
        let listContent = LiquidGlassChrome.embedInGlassSurface(listContainer, cornerRadius: 16)
        listContent.addSubview(scrollView)

        emptyLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        listContent.addSubview(emptyLabel)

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

            scrollView.topAnchor.constraint(equalTo: listContent.topAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: listContent.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: listContent.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: listContent.bottomAnchor, constant: -6),

            emptyLabel.centerXAnchor.constraint(equalTo: listContent.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: listContent.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: listContent.leadingAnchor, constant: 20),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: listContent.trailingAnchor, constant: -20)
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

    private func setupOnboardingUI() {
        onboardingCard.translatesAutoresizingMaskIntoConstraints = false
        addSubview(onboardingCard)

        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage ?? NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "SubLite")
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: "Welcome to SubLite")
        titleLabel.font = NSFont.systemFont(ofSize: 24, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let subtitleLabel = NSTextField(labelWithString: "Set up your terminal shortcut commands (right-click any toolbar icon later to edit)")
        subtitleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.65, alpha: 1.0)
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let formContainer = NSView()
        formContainer.translatesAutoresizingMaskIntoConstraints = false
        let formContent = LiquidGlassChrome.embedInGlassSurface(formContainer, cornerRadius: 16)

        let playSection = makeCommandSection(
            title: "Run Command (▶)",
            field: playCommandField,
            placeholder: "e.g. npm run dev",
            suggestionRows: [
                [
                    ("npm run dev", "npm run dev"),
                    ("mvn spring-boot:run", "mvn spring-boot:run"),
                    ("python3 main.py", "python3 main.py"),
                    ("swift run", "swift run")
                ],
                [
                    ("javac Main.java && java Main", "javac Main.java && java Main"),
                    ("cargo run", "cargo run"),
                    ("go run .", "go run .")
                ]
            ],
            suggestionAction: #selector(applyPlaySuggestion(_:))
        )

        let aiSection = makeCommandSection(
            title: "AI Command (✨)",
            field: aiCommandField,
            placeholder: "e.g. claude or agy --remote-control",
            suggestionRows: [
                [
                    ("Claude: claude", "claude"),
                    ("Antigravity: agy --remote-control", "agy --remote-control")
                ]
            ],
            suggestionAction: #selector(applyAISuggestion(_:))
        )

        let liveSection = makeCommandSection(
            title: "Live Voice Command (🎙️)",
            field: liveCommandField,
            placeholder: "e.g. /voice live",
            suggestionRows: [
                [
                    ("Antigravity: /voice live", "/voice live")
                ]
            ],
            suggestionAction: #selector(applyLiveSuggestion(_:))
        )

        let micSection = makeCommandSection(
            title: "Mic Command (🎤 — ⌘⇧V)",
            field: micCommandField,
            placeholder: "e.g. /voice or /voice dictate",
            suggestionRows: [
                [
                    ("Claude: /voice", "/voice"),
                    ("Antigravity: /voice dictate", "/voice dictate")
                ]
            ],
            suggestionAction: #selector(applyMicSuggestion(_:))
        )

        let voiceMuteSection = makeCommandSection(
            title: "Mute Voice Command (🔇)",
            field: voiceMuteCommandField,
            placeholder: "e.g. /voice mute",
            suggestionRows: [
                [
                    ("Antigravity: /voice mute", "/voice mute")
                ]
            ],
            suggestionAction: #selector(applyVoiceMuteSuggestion(_:))
        )

        let voiceStopSection = makeCommandSection(
            title: "Stop Voice Command (⏹)",
            field: voiceStopCommandField,
            placeholder: "e.g. /voice stop",
            suggestionRows: [
                [
                    ("Antigravity: /voice stop", "/voice stop")
                ]
            ],
            suggestionAction: #selector(applyVoiceStopSuggestion(_:))
        )

        let sectionsStack = NSStackView(views: [playSection, aiSection, liveSection, micSection, voiceMuteSection, voiceStopSection])
        sectionsStack.orientation = .vertical
        sectionsStack.alignment = .leading
        sectionsStack.spacing = 14
        sectionsStack.translatesAutoresizingMaskIntoConstraints = false
        formContent.addSubview(sectionsStack)

        let skipBtn = HandCursorButton(title: "Skip for now", target: self, action: #selector(skipOnboardingClicked))
        skipBtn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 12, fixedHeight: 28)
        skipBtn.translatesAutoresizingMaskIntoConstraints = false

        let saveBtn = HandCursorButton(title: "Save & Continue", target: self, action: #selector(saveOnboardingClicked))
        saveBtn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 12, fixedHeight: 28)
        saveBtn.keyEquivalent = "\r"
        saveBtn.translatesAutoresizingMaskIntoConstraints = false

        let footerStack = NSStackView(views: [skipBtn, saveBtn])
        footerStack.orientation = .horizontal
        footerStack.spacing = 10
        footerStack.translatesAutoresizingMaskIntoConstraints = false

        onboardingCard.addSubview(iconView)
        onboardingCard.addSubview(titleLabel)
        onboardingCard.addSubview(subtitleLabel)
        onboardingCard.addSubview(formContainer)
        onboardingCard.addSubview(footerStack)

        let cardWidth = onboardingCard.widthAnchor.constraint(equalToConstant: 560)
        cardWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            onboardingCard.centerXAnchor.constraint(equalTo: centerXAnchor),
            onboardingCard.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardWidth,
            onboardingCard.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -60),
            onboardingCard.widthAnchor.constraint(greaterThanOrEqualToConstant: 360),
            onboardingCard.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, constant: -40),

            iconView.topAnchor.constraint(equalTo: onboardingCard.topAnchor),
            iconView.leadingAnchor.constraint(equalTo: onboardingCard.leadingAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 44),
            iconView.heightAnchor.constraint(equalToConstant: 44),

            titleLabel.topAnchor.constraint(equalTo: iconView.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 14),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: onboardingCard.trailingAnchor),

            formContainer.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 18),
            formContainer.leadingAnchor.constraint(equalTo: onboardingCard.leadingAnchor),
            formContainer.trailingAnchor.constraint(equalTo: onboardingCard.trailingAnchor),

            sectionsStack.topAnchor.constraint(equalTo: formContent.topAnchor, constant: 16),
            sectionsStack.leadingAnchor.constraint(equalTo: formContent.leadingAnchor, constant: 16),
            sectionsStack.trailingAnchor.constraint(equalTo: formContent.trailingAnchor, constant: -16),
            sectionsStack.bottomAnchor.constraint(equalTo: formContent.bottomAnchor, constant: -16),

            playSection.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor),
            aiSection.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor),
            liveSection.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor),
            micSection.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor),
            voiceMuteSection.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor),
            voiceStopSection.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor),

            footerStack.topAnchor.constraint(equalTo: formContainer.bottomAnchor, constant: 14),
            footerStack.trailingAnchor.constraint(equalTo: onboardingCard.trailingAnchor),
            footerStack.bottomAnchor.constraint(equalTo: onboardingCard.bottomAnchor)
        ])
    }

    private func makeCommandSection(
        title: String,
        field: NSTextField,
        placeholder: String,
        suggestionRows: [[(label: String, command: String)]],
        suggestionAction: Selector
    ) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false

        field.placeholderString = placeholder
        field.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.focusRingType = .exterior
        field.translatesAutoresizingMaskIntoConstraints = false

        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 6
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        for row in suggestionRows {
            let rowStack = NSStackView()
            rowStack.orientation = .horizontal
            rowStack.spacing = 6
            for item in row {
                let btn = HandCursorButton(title: item.label, target: self, action: suggestionAction)
                btn.identifier = NSUserInterfaceItemIdentifier(item.command)
                btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 22)
                rowStack.addArrangedSubview(btn)
            }
            rowsStack.addArrangedSubview(rowStack)
        }

        container.addSubview(label)
        container.addSubview(field)
        container.addSubview(rowsStack)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),

            field.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 5),
            field.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            rowsStack.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 6),
            rowsStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            rowsStack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    private func updateOnboardingVisibility() {
        let completed = UserDefaults.standard.bool(forKey: Self.hasCompletedOnboardingKey)
        showOnboarding(!completed)
    }

    private func showOnboarding(_ show: Bool) {
        if show {
            playCommandField.stringValue = TerminalView.terminalPlayCommand
            aiCommandField.stringValue = TerminalView.terminalShortcutCommand
            liveCommandField.stringValue = TerminalView.terminalLiveCommand
            micCommandField.stringValue = TerminalView.terminalMicCommand
            voiceMuteCommandField.stringValue = TerminalView.terminalVoiceMuteCommand
            voiceStopCommandField.stringValue = TerminalView.terminalVoiceStopCommand
        }
        onboardingCard.isHidden = !show
        welcomeCard.isHidden = show
    }

    @objc private func showCommandSetupClicked() {
        showOnboarding(true)
    }

    @objc private func applyPlaySuggestion(_ sender: NSButton) {
        if let cmd = sender.identifier?.rawValue {
            playCommandField.stringValue = cmd
        }
    }

    @objc private func applyAISuggestion(_ sender: NSButton) {
        if let cmd = sender.identifier?.rawValue {
            aiCommandField.stringValue = cmd
        }
    }

    @objc private func applyLiveSuggestion(_ sender: NSButton) {
        if let cmd = sender.identifier?.rawValue {
            liveCommandField.stringValue = cmd
        }
    }

    @objc private func applyMicSuggestion(_ sender: NSButton) {
        if let cmd = sender.identifier?.rawValue {
            micCommandField.stringValue = cmd
        }
    }

    @objc private func applyVoiceMuteSuggestion(_ sender: NSButton) {
        if let cmd = sender.identifier?.rawValue {
            voiceMuteCommandField.stringValue = cmd
        }
    }

    @objc private func applyVoiceStopSuggestion(_ sender: NSButton) {
        if let cmd = sender.identifier?.rawValue {
            voiceStopCommandField.stringValue = cmd
        }
    }

    @objc private func skipOnboardingClicked() {
        UserDefaults.standard.set(true, forKey: Self.hasCompletedOnboardingKey)
        showOnboarding(false)
    }

    @objc private func saveOnboardingClicked() {
        TerminalView.terminalPlayCommand = playCommandField.stringValue
        TerminalView.terminalShortcutCommand = aiCommandField.stringValue
        TerminalView.terminalLiveCommand = liveCommandField.stringValue
        TerminalView.terminalMicCommand = micCommandField.stringValue
        TerminalView.terminalVoiceMuteCommand = voiceMuteCommandField.stringValue
        TerminalView.terminalVoiceStopCommand = voiceStopCommandField.stringValue
        UserDefaults.standard.set(true, forKey: Self.hasCompletedOnboardingKey)
        showOnboarding(false)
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

private final class ProjectManagerTableRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let path = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        NSColor(hex: 0x61AFEF, alpha: 0.20).setFill()
        path.fill()
        NSColor(hex: 0x61AFEF, alpha: 0.42).setStroke()
        path.lineWidth = 1
        path.stroke()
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
    private var tintObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        if #unavailable(macOS 26.0) {
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.5
            layer?.shadowRadius = 18
            layer?.shadowOffset = NSSize(width: 0, height: -6)
        }
        setupUI()
        observer = NotificationCenter.default.addObserver(
            forName: RecentProjectsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, !self.isHidden else { return }
            self.reloadAndFilter(preserveSelection: true)
        }
        tintObserver = NotificationCenter.default.addObserver(
            forName: ProjectTintStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, !self.isHidden else { return }
            self.tableView.reloadData()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit {
        if let obs = observer { NotificationCenter.default.removeObserver(obs) }
        if let tintObs = tintObserver { NotificationCenter.default.removeObserver(tintObs) }
    }

    private func setupUI() {
        let content = LiquidGlassChrome.embedInGlassSurface(self, cornerRadius: 16)

        let searchIcon = LiquidGlassChrome.makeSearchIcon()

        searchField.placeholderString = "Switch recent project (⌥⌘P)..."
        searchField.font = NSFont.systemFont(ofSize: 13)
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.backgroundColor = .clear
        searchField.textColor = .labelColor
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let searchBox = LiquidGlassChrome.makeGlassSearchContainer(cornerRadius: 10)
        searchBox.addSubview(searchIcon)
        searchBox.addSubview(searchField)

        let openFolderBtn = HandCursorButton(title: "Open Folder…", target: self, action: #selector(openFolderClicked))
        openFolderBtn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 11.5, fixedHeight: 28)
        openFolderBtn.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "Open Folder")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        openFolderBtn.imagePosition = .imageLeading
        openFolderBtn.setContentHuggingPriority(.required, for: .horizontal)
        openFolderBtn.translatesAutoresizingMaskIntoConstraints = false

        let separator = LiquidGlassChrome.makeSeparator()

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ProjectManagerCol"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.headerView = nil
        tableView.backgroundColor = .clear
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
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(searchBox)
        content.addSubview(openFolderBtn)
        content.addSubview(separator)
        content.addSubview(scrollView)
        content.addSubview(emptyLabel)

        heightConstraint = scrollView.heightAnchor.constraint(equalToConstant: 48)

        NSLayoutConstraint.activate([
            searchBox.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            searchBox.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            searchBox.trailingAnchor.constraint(equalTo: openFolderBtn.leadingAnchor, constant: -8),
            searchBox.heightAnchor.constraint(equalToConstant: 32),

            searchIcon.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: 10),
            searchIcon.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 7),
            searchField.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -10),
            searchField.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            openFolderBtn.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            openFolderBtn.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            separator.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: 8),
            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),

            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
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
        tableView.enumerateAvailableRowViews { rowView, _ in
            if let cell = rowView.view(atColumn: 0) as? ProjectRowView {
                cell.prepareForReuse()
            }
        }
        onClose?()
    }

    private func reloadAndFilter(preserveSelection: Bool = false) {
        let previousSelectedRow = tableView.selectedRow
        allProjects = RecentProjectsStore.shared.allProjects()
        updateFilter(searchField.stringValue, preferredRow: preserveSelection ? previousSelectedRow : nil)
    }

    private func updateFilter(_ query: String, preferredRow: Int? = nil) {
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
        let rowStep = rowHeight + tableView.intercellSpacing.height
        heightConstraint.constant = CGFloat(visibleCount) * rowStep
        if !filtered.isEmpty {
            let targetRow: Int
            if let preferredRow = preferredRow, preferredRow >= 0 {
                targetRow = min(preferredRow, filtered.count - 1)
            } else {
                targetRow = (filtered.count > 1 && filtered[0].url == currentProjectURL) ? 1 : 0
            }
            tableView.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
            if preferredRow == nil {
                tableView.scrollRowToVisible(targetRow)
            }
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
            window?.makeFirstResponder(searchField)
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

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("ProjectManagerTableRow")
        let rowView = (tableView.makeView(withIdentifier: id, owner: self) as? ProjectManagerTableRowView) ?? {
            let v = ProjectManagerTableRowView()
            v.identifier = id
            return v
        }()
        return rowView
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
