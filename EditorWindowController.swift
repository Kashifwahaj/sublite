import AppKit

final class DropContainerView: NSView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
              !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }
}

final class EditorTextView: NSTextView {
    var onDropURLs: (([URL]) -> Void)?

    private func fileURLs(from sender: NSDraggingInfo) -> [URL]? {
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else { return nil }
        return urls
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if fileURLs(from: sender) != nil { return .copy }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if fileURLs(from: sender) != nil { return .copy }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = fileURLs(from: sender) {
            onDropURLs?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    private func isEventOverSelf(_ event: NSEvent) -> Bool {
        guard let hit = window?.contentView?.hitTest(event.locationInWindow) else { return true }
        return hit === self || hit.isDescendant(of: self)
    }

    private func linkURL(at event: NSEvent) -> URL? {
        guard let layoutManager = layoutManager, let textContainer = textContainer else { return nil }
        let localPoint = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: localPoint.x - origin.x, y: localPoint.y - origin.y)
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: textContainer)
        guard glyphRect.contains(containerPoint) else { return nil }
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        return LinkDetector.link(atUTF16Index: charIndex, in: string)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if let url = linkURL(at: event) {
            LinkDetector.prependLinkMenuItems(for: url, to: menu)
        }
        return menu
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let url = linkURL(at: event) {
            NSWorkspace.shared.open(url)
            return
        }
        super.mouseDown(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if isEventOverSelf(event) {
            if event.modifierFlags.contains(.command), linkURL(at: event) != nil {
                NSCursor.pointingHand.set()
            } else {
                super.cursorUpdate(with: event)
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if isEventOverSelf(event) {
            if event.modifierFlags.contains(.command), linkURL(at: event) != nil {
                NSCursor.pointingHand.set()
            } else {
                super.mouseMoved(with: event)
            }
        }
    }
}

final class EditorWindowController: NSWindowController, NSTextViewDelegate, NSSplitViewDelegate {
    private let splitView = NSSplitView()
    private let rightSplitView = NSSplitView()
    private let editorPreviewSplitView = NSSplitView()
    private let fileTree = FileTreeController()
    private let editorScrollView = NSScrollView()
    private let textView = EditorTextView(usingTextLayoutManager: false)
    private let findBar = FindReplaceBar()
    private let markdownPreviewView = MarkdownPreviewView()
    private let terminalView = TerminalView()
    private var lineNumberView: LineNumberRulerView!

    private enum TerminalDockPosition: String {
        case bottom = "Bottom"
        case right = "Right"
        case left = "Left"
        case top = "Top"
    }

    // Bottom status bar controls
    private let statusBar = NSView()
    private var statusBarHeightConstraint: NSLayoutConstraint!
    private var pathLabelTrailingToPreviewConstraint: NSLayoutConstraint!
    private var pathLabelTrailingToSidebarConstraint: NSLayoutConstraint!
    private var encodingTrailingToTintConstraint: NSLayoutConstraint!
    private var encodingTrailingToHideBtnConstraint: NSLayoutConstraint!
    private let leftStatusStack = NSStackView()
    private let gitBranchView = NSStackView()
    private let gitBranchIcon = NSImageView()
    private let gitBranchLabel = NSTextField(labelWithString: "")
    private let hideBottomBarBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Hide Bottom Bar")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let pathLabel = NSTextField(labelWithString: "Untitled")
    private let cursorLabel = NSTextField(labelWithString: "Ln 1, Col 1")
    private let langPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let encodingLabel = NSTextField(labelWithString: "|  UTF-8")
    private let previewBtn = HandCursorButton(title: "Preview", target: nil, action: nil)
    private let webViewBtn = HandCursorButton(title: "WebView", target: nil, action: nil)
    private let terminalBtn = HandCursorButton(title: "Terminal", target: nil, action: nil)
    private let editorBtn = HandCursorButton(title: "Editor", target: nil, action: nil)
    private let editorCloseBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Editor")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let terminalDockBtn = HandCursorButton(title: "Term: Right", target: nil, action: nil)
    private let sidebarSideBtn = HandCursorButton(title: "Sidebar: Left", target: nil, action: nil)
    private let wrapBtn = HandCursorButton(title: "Wrap: Off", target: nil, action: nil)
    private let openInBrowserBtn = HandCursorButton(title: "Open in Browser", target: nil, action: nil)
    private let topOpenFolderBtn = HandCursorButton(title: "Open Folder", target: nil, action: nil)
    private let topOpenFileBtn = HandCursorButton(title: "Open File", target: nil, action: nil)
    private let editorDragHandle = DragGripView(tooltip: "Drag Editor to Reposition")
    private let dropPreviewView = NSView()
    private let quickOpenPanel = QuickOpenPanel()
    private let globalSearchPanel = GlobalSearchPanel()
    private let projectManagerPanel = ProjectManagerPanel()
    private let recentProjectsView = RecentProjectsView()
    private let titlebarTintView = NSView()
    private let projectTintBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Project Tint Color")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let projectTintDot = TintIndicatorDotView()
    private var tintPopover: NSPopover?
    private var tintObserver: NSObjectProtocol?
    private var extraTerminals: [TerminalView] = []
    private var webViewPanes: [WebViewPane] = []
    private weak var draggedPane: NSView?
    private var pendingHoveredRegion: TerminalDockPosition?
    private static let wordWrapKey = "SubLite.WordWrapEnabled"
    private var isSidebarOnRight = false
    private(set) var isWordWrapEnabled: Bool = UserDefaults.standard.bool(forKey: EditorWindowController.wordWrapKey)
    private var terminalDockPosition: TerminalDockPosition = .right

    var isAutoSaveEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: "SubLite.AutoSaveEnabled") == nil { return true }
            return UserDefaults.standard.bool(forKey: "SubLite.AutoSaveEnabled")
        }
        set { UserDefaults.standard.set(newValue, forKey: "SubLite.AutoSaveEnabled") }
    }
    var isBottomBarHidden: Bool {
        get { UserDefaults.standard.bool(forKey: "SubLite.BottomBarHidden") }
        set { UserDefaults.standard.set(newValue, forKey: "SubLite.BottomBarHidden") }
    }
    private var autoSaveWorkItem: DispatchWorkItem?
    private var overlayEventMonitor: Any?

    // MARK: - Multi-Window State & Callbacks
    var onOpenFoldersInNewWindows: (([URL]) -> Void)?
    var onRestartWithProject: ((URL) -> Void)?

    var hasOpenFolder: Bool {
        return currentFolderURL != nil
    }

    private var hasOpenOrModifiedContent: Bool {
        return currentFileURL != nil || !textView.string.isEmpty
    }

    private var hasMarkdownFileOpen: Bool {
        guard recentProjectsView.isHidden else { return false }
        if currentLanguage == .markdown { return true }
        guard let url = currentFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "md" || ext == "markdown" || ext == "mdown"
    }

    private var hasMermaidFileOpen: Bool {
        guard recentProjectsView.isHidden else { return false }
        if currentLanguage == .mermaid { return true }
        guard let url = currentFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "mmd" || ext == "mermaid"
    }

    private var hasPreviewableFileOpen: Bool {
        return hasMarkdownFileOpen || hasMermaidFileOpen
    }

    private var canShowPreview: Bool {
        return hasPreviewableFileOpen && !editorPreviewSplitView.isHidden
    }

    private static let editorFontSizeKey = "SubLite.EditorFontSize"
    private static let defaultEditorFontSize: CGFloat = 13

    private(set) var currentFileURL: URL?
    private(set) var currentFolderURL: URL?
    private var currentLanguage: CodeLanguage = .plainText
    private var isDirty = false
    private var fontSize: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "SubLite.EditorFontSize")
        return saved > 0 ? min(36, max(9, CGFloat(saved))) : 13
    }()
    private var editorFont: NSFont {
        NSFont(name: "SF Mono", size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    private var highlightWorkItem: DispatchWorkItem?
    private var scrollHighlightWorkItem: DispatchWorkItem?
    private var highlightedLargeFileRange: NSRange?
    private var previewUpdateWorkItem: DispatchWorkItem?
    private var gitBranchRefreshWorkItem: DispatchWorkItem?
    private var watchedGitDirURL: URL?
    private var gitDirWatcher: DispatchSourceFileSystemObject?
    private var windowActiveObserver: NSObjectProtocol?
    private var searchMatches: [NSRange] = []
    private var currentMatchIndex = -1
    private var findBarHeightConstraint: NSLayoutConstraint!

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "SubLite"
        win.appearance = NSAppearance(named: .darkAqua)
        win.titlebarAppearsTransparent = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.minSize = NSSize(width: 600, height: 400)
        win.center()
        super.init(window: win)
        setupUI()
        wireFindBar()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.layoutIfNeeded()
        if fileTree.containerView.isHidden {
            splitView.adjustSubviews()
        } else {
            positionSidebar()
        }
        if recentProjectsView.isHidden && !terminalView.isHidden {
            redistributeRightSplit()
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
        }
        if isWordWrapEnabled {
            applyWordWrap()
        }
    }

    private func setupUI() {
        guard let window = window else { return }
        let root = DropContainerView(frame: window.contentView!.bounds)
        root.onDropURLs = { [weak self] urls in self?.handleIncomingURLs(urls) }
        window.contentView = root

        let titlebarVibrancy = NSVisualEffectView()
        titlebarVibrancy.material = .sidebar
        titlebarVibrancy.blendingMode = .behindWindow
        titlebarVibrancy.state = .active
        titlebarVibrancy.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titlebarVibrancy)

        titlebarTintView.wantsLayer = true
        titlebarTintView.layer?.backgroundColor = NSColor.clear.cgColor
        titlebarTintView.isHidden = true
        titlebarTintView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titlebarTintView)

        // Configure TextView
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.allowsUndo = true
        textView.font = editorFont
        textView.backgroundColor = Theme.background
        textView.textColor = Theme.text
        textView.insertionPointColor = .white
        textView.selectedTextAttributes = [.backgroundColor: Theme.selection]
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width, .height]
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        textView.delegate = self
        textView.onDropURLs = { [weak self] urls in self?.handleIncomingURLs(urls) }

        editorScrollView.documentView = textView
        editorScrollView.hasVerticalScroller = true
        editorScrollView.hasHorizontalScroller = true
        editorScrollView.drawsBackground = true
        editorScrollView.backgroundColor = Theme.background
        editorScrollView.borderType = .noBorder

        // Gutter line numbers (placed beside scrollView so NSScrollView ruler insets don't clip TextView)
        lineNumberView = LineNumberRulerView(textView: textView, scrollView: editorScrollView)
        lineNumberView.translatesAutoresizingMaskIntoConstraints = false

        editorScrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(editorDidScroll),
            name: NSView.boundsDidChangeNotification,
            object: editorScrollView.contentView
        )

        // Right pane (Gutter + Editor + Find Bar)
        let rightPane = NSView()
        rightPane.wantsLayer = true
        rightPane.layer?.backgroundColor = Theme.background.cgColor
        editorScrollView.translatesAutoresizingMaskIntoConstraints = false
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findBar.isHidden = true
        rightPane.addSubview(lineNumberView)
        rightPane.addSubview(editorScrollView)
        rightPane.addSubview(findBar)

        let configureNativeTopBtn: (HandCursorButton, String, Selector) -> Void = { btn, symbol, action in
            btn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 11.5, fixedHeight: 24)
            btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: btn.title)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
            btn.imagePosition = .imageLeading
            btn.target = self
            btn.action = action
            btn.translatesAutoresizingMaskIntoConstraints = false
            rightPane.addSubview(btn)
        }

        configureNativeTopBtn(openInBrowserBtn, "safari", #selector(openInBrowserButtonClicked))
        openInBrowserBtn.isHidden = true

        configureNativeTopBtn(topOpenFolderBtn, "folder", #selector(openFolderDialog))
        configureNativeTopBtn(topOpenFileBtn, "doc", #selector(openFileDialog))

        editorCloseBtn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 11.5, fixedHeight: 24, circular: true)
        editorCloseBtn.imagePosition = .imageOnly
        editorCloseBtn.toolTip = "Close Editor"
        editorCloseBtn.target = self
        editorCloseBtn.action = #selector(editorButtonClicked)
        editorCloseBtn.translatesAutoresizingMaskIntoConstraints = false
        rightPane.addSubview(editorCloseBtn)

        editorDragHandle.onDragMoved = { [weak self] event in
            guard let self = self else { return }
            self.updateDropPreview(for: event, pane: self.editorPreviewSplitView)
        }
        editorDragHandle.onDragEnded = { [weak self] _ in
            self?.commitDropPreview()
        }
        let editorDragPill = LiquidGlassChrome.wrapInGlassCapsule(editorDragHandle, width: 24, height: 24)
        rightPane.addSubview(editorDragPill)

        findBarHeightConstraint = findBar.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            editorCloseBtn.topAnchor.constraint(equalTo: rightPane.topAnchor, constant: 8),
            editorCloseBtn.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -14),

            editorDragPill.centerYAnchor.constraint(equalTo: editorCloseBtn.centerYAnchor),
            editorDragPill.trailingAnchor.constraint(equalTo: editorCloseBtn.leadingAnchor, constant: -6),

            lineNumberView.topAnchor.constraint(equalTo: rightPane.topAnchor),
            lineNumberView.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            lineNumberView.bottomAnchor.constraint(equalTo: findBar.topAnchor),
            lineNumberView.widthAnchor.constraint(equalToConstant: lineNumberView.ruleThickness),

            editorScrollView.topAnchor.constraint(equalTo: rightPane.topAnchor),
            editorScrollView.leadingAnchor.constraint(equalTo: lineNumberView.trailingAnchor),
            editorScrollView.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            editorScrollView.bottomAnchor.constraint(equalTo: findBar.topAnchor),

            findBar.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            findBar.bottomAnchor.constraint(equalTo: rightPane.bottomAnchor),
            findBarHeightConstraint,

            openInBrowserBtn.centerYAnchor.constraint(equalTo: editorCloseBtn.centerYAnchor),
            openInBrowserBtn.trailingAnchor.constraint(equalTo: editorDragPill.leadingAnchor, constant: -6),

            topOpenFolderBtn.centerYAnchor.constraint(equalTo: editorCloseBtn.centerYAnchor),
            topOpenFolderBtn.trailingAnchor.constraint(equalTo: editorDragPill.leadingAnchor, constant: -6),

            topOpenFileBtn.centerYAnchor.constraint(equalTo: editorCloseBtn.centerYAnchor),
            topOpenFileBtn.trailingAnchor.constraint(equalTo: topOpenFolderBtn.leadingAnchor, constant: -6)
        ])

        // Editor + Markdown Preview split
        markdownPreviewView.isHidden = true
        editorPreviewSplitView.wantsLayer = true
        editorPreviewSplitView.layer?.backgroundColor = Theme.background.cgColor
        editorPreviewSplitView.isVertical = true
        editorPreviewSplitView.dividerStyle = .thin
        editorPreviewSplitView.delegate = self
        editorPreviewSplitView.addArrangedSubview(rightPane)
        editorPreviewSplitView.addArrangedSubview(markdownPreviewView)
        editorPreviewSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        editorPreviewSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        // Right split: Editor/Preview Area + Integrated Terminal(s) (Bottom, Right, Left, or Top)
        terminalView.onClose = { [weak self] in self?.toggleTerminal() }
        terminalView.onSplitPane = { [weak self] in self?.addSplitTerminalPane() }
        terminalView.onDragMoved = { [weak self] event in
            guard let self = self else { return }
            self.updateDropPreview(for: event, pane: self.terminalView)
        }
        terminalView.onDragEnded = { [weak self] _ in
            self?.commitDropPreview()
        }
        terminalView.isHidden = false

        rightSplitView.wantsLayer = true
        rightSplitView.layer?.backgroundColor = Theme.background.cgColor
        rightSplitView.isVertical = true
        rightSplitView.dividerStyle = .thin
        rightSplitView.delegate = self
        rightSplitView.addArrangedSubview(editorPreviewSplitView)
        rightSplitView.addArrangedSubview(terminalView)
        rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        // Sidebar + SplitView
        fileTree.onSelectFile = { [weak self] url in self?.openFile(url) }
        fileTree.onOpenFolderRequested = { [weak self] in self?.openFolderDialog() }
        fileTree.onShowGlobalSearch = { [weak self] in self?.showGlobalSearch() }
        fileTree.onShowProjectManager = { [weak self] in self?.showProjectManager() }
        fileTree.onConfigureTint = { [weak self] in self?.showProjectTintPicker() }
        fileTree.onDidCreateItem = { [weak self] in
            guard let self = self, let folderURL = self.currentFolderURL else { return }
            self.quickOpenPanel.indexFolder(folderURL)
        }
        fileTree.onDropURLs = { [weak self] urls in self?.handleIncomingURLs(urls) }
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addArrangedSubview(fileTree.containerView)
        splitView.addArrangedSubview(rightSplitView)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        splitView.translatesAutoresizingMaskIntoConstraints = false

        // Bottom Status Bar
        statusBar.wantsLayer = true
        statusBar.layer?.backgroundColor = Theme.statusBg.cgColor
        statusBar.translatesAutoresizingMaskIntoConstraints = false

        for lbl in [cursorLabel, encodingLabel] {
            lbl.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            lbl.textColor = NSColor(white: 0.78, alpha: 1.0)
            lbl.translatesAutoresizingMaskIntoConstraints = false
            statusBar.addSubview(lbl)
        }
        pathLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = NSColor(white: 0.78, alpha: 1.0)
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        gitBranchIcon.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Git Branch")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
        gitBranchIcon.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
        gitBranchIcon.setContentHuggingPriority(.required, for: .horizontal)
        gitBranchIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        gitBranchLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        gitBranchLabel.textColor = NSColor(white: 0.78, alpha: 1.0)
        gitBranchLabel.lineBreakMode = .byTruncatingTail
        gitBranchLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        gitBranchView.orientation = .horizontal
        gitBranchView.alignment = .centerY
        gitBranchView.spacing = 4
        gitBranchView.addArrangedSubview(gitBranchIcon)
        gitBranchView.addArrangedSubview(gitBranchLabel)
        gitBranchView.isHidden = true

        leftStatusStack.orientation = .horizontal
        leftStatusStack.alignment = .centerY
        leftStatusStack.spacing = 10
        leftStatusStack.translatesAutoresizingMaskIntoConstraints = false
        leftStatusStack.addArrangedSubview(pathLabel)
        leftStatusStack.addArrangedSubview(gitBranchView)
        statusBar.addSubview(leftStatusStack)

        for btn in [previewBtn, sidebarSideBtn, wrapBtn, editorBtn, webViewBtn, terminalBtn, terminalDockBtn] {
            btn.isBordered = false
            btn.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            btn.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
            btn.target = self
            btn.translatesAutoresizingMaskIntoConstraints = false
            statusBar.addSubview(btn)
        }
        previewBtn.action = #selector(previewButtonClicked)
        sidebarSideBtn.action = #selector(sidebarSideButtonClicked)
        wrapBtn.action = #selector(wordWrapButtonClicked)
        editorBtn.action = #selector(editorButtonClicked)
        webViewBtn.action = #selector(webViewButtonClicked)
        webViewBtn.onRightClick = { [weak self] in self?.addWebViewPane() }
        webViewBtn.toolTip = "Toggle WebView (Right-click to launch another)"
        terminalBtn.action = #selector(terminalButtonClicked)
        terminalDockBtn.action = #selector(terminalDockButtonClicked)

        langPopup.isBordered = false
        langPopup.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        langPopup.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
        langPopup.translatesAutoresizingMaskIntoConstraints = false
        for lang in CodeLanguage.allCases {
            langPopup.addItem(withTitle: lang.rawValue)
        }
        langPopup.selectItem(withTitle: currentLanguage.rawValue)
        langPopup.target = self
        langPopup.action = #selector(languageChanged(_:))
        statusBar.addSubview(langPopup)

        hideBottomBarBtn.isBordered = false
        hideBottomBarBtn.imagePosition = .imageOnly
        hideBottomBarBtn.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
        hideBottomBarBtn.toolTip = "Hide Bottom Bar (⌥⌘B)"
        hideBottomBarBtn.target = self
        hideBottomBarBtn.action = #selector(hideBottomBarButtonClicked)
        hideBottomBarBtn.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(hideBottomBarBtn)

        projectTintBtn.isBordered = false
        projectTintBtn.imagePosition = .imageOnly
        projectTintBtn.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
        projectTintBtn.toolTip = "Project Tint Color"
        projectTintBtn.target = self
        projectTintBtn.action = #selector(projectTintButtonClicked)
        projectTintBtn.isHidden = true
        projectTintBtn.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(projectTintBtn)

        projectTintDot.wantsLayer = true
        projectTintDot.layer?.cornerRadius = 3.0
        projectTintDot.layer?.borderWidth = 0.75
        projectTintDot.layer?.borderColor = NSColor(white: 1.0, alpha: 0.75).cgColor
        projectTintDot.isHidden = true
        projectTintDot.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(projectTintDot)

        pathLabelTrailingToPreviewConstraint = leftStatusStack.trailingAnchor.constraint(lessThanOrEqualTo: previewBtn.leadingAnchor, constant: -12)
        pathLabelTrailingToSidebarConstraint = leftStatusStack.trailingAnchor.constraint(lessThanOrEqualTo: sidebarSideBtn.leadingAnchor, constant: -12)
        encodingTrailingToTintConstraint = encodingLabel.trailingAnchor.constraint(equalTo: projectTintBtn.leadingAnchor, constant: -8)
        encodingTrailingToHideBtnConstraint = encodingLabel.trailingAnchor.constraint(equalTo: hideBottomBarBtn.leadingAnchor, constant: -8)

        NSLayoutConstraint.activate([
            leftStatusStack.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            leftStatusStack.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            pathLabelTrailingToSidebarConstraint,
            gitBranchLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 180),

            hideBottomBarBtn.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -8),
            hideBottomBarBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            hideBottomBarBtn.widthAnchor.constraint(equalToConstant: 18),
            hideBottomBarBtn.heightAnchor.constraint(equalToConstant: 18),

            projectTintBtn.trailingAnchor.constraint(equalTo: hideBottomBarBtn.leadingAnchor, constant: -6),
            projectTintBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            projectTintBtn.widthAnchor.constraint(equalToConstant: 18),
            projectTintBtn.heightAnchor.constraint(equalToConstant: 18),

            projectTintDot.widthAnchor.constraint(equalToConstant: 6),
            projectTintDot.heightAnchor.constraint(equalToConstant: 6),
            projectTintDot.trailingAnchor.constraint(equalTo: projectTintBtn.trailingAnchor),
            projectTintDot.bottomAnchor.constraint(equalTo: projectTintBtn.bottomAnchor),

            encodingTrailingToHideBtnConstraint,
            encodingLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            langPopup.trailingAnchor.constraint(equalTo: encodingLabel.leadingAnchor, constant: -4),
            langPopup.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            cursorLabel.trailingAnchor.constraint(equalTo: langPopup.leadingAnchor, constant: -16),
            cursorLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            terminalDockBtn.trailingAnchor.constraint(equalTo: cursorLabel.leadingAnchor, constant: -12),
            terminalDockBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            terminalBtn.trailingAnchor.constraint(equalTo: terminalDockBtn.leadingAnchor, constant: -10),
            terminalBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            webViewBtn.trailingAnchor.constraint(equalTo: terminalBtn.leadingAnchor, constant: -10),
            webViewBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            editorBtn.trailingAnchor.constraint(equalTo: webViewBtn.leadingAnchor, constant: -10),
            editorBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            sidebarSideBtn.trailingAnchor.constraint(equalTo: wrapBtn.leadingAnchor, constant: -12),
            sidebarSideBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            wrapBtn.trailingAnchor.constraint(equalTo: editorBtn.leadingAnchor, constant: -12),
            wrapBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            previewBtn.trailingAnchor.constraint(equalTo: sidebarSideBtn.leadingAnchor, constant: -12),
            previewBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
        ])

        root.addSubview(splitView)

        recentProjectsView.translatesAutoresizingMaskIntoConstraints = false
        recentProjectsView.onOpenProject = { [weak self] url in self?.openFolder(url) }
        recentProjectsView.onOpenInNewWindow = { [weak self] url in self?.onOpenFoldersInNewWindows?([url]) }
        recentProjectsView.onOpenFolderRequested = { [weak self] in self?.openFolderDialog() }
        recentProjectsView.onOpenFileRequested = { [weak self] in self?.openFileDialog() }
        recentProjectsView.onNewFileRequested = { [weak self] in self?.newFile() }
        root.addSubview(recentProjectsView)

        root.addSubview(statusBar)

        dropPreviewView.wantsLayer = true
        dropPreviewView.layer?.backgroundColor = NSColor(hex: 0x61AFEF, alpha: 0.22).cgColor
        dropPreviewView.layer?.borderColor = NSColor(hex: 0x61AFEF).cgColor
        dropPreviewView.layer?.borderWidth = 2
        dropPreviewView.layer?.cornerRadius = 6
        dropPreviewView.isHidden = true
        root.addSubview(dropPreviewView)

        quickOpenPanel.translatesAutoresizingMaskIntoConstraints = false
        quickOpenPanel.isHidden = true
        quickOpenPanel.onSelectFile = { [weak self] url in self?.openFile(url) }
        quickOpenPanel.onClose = { [weak self] in
            guard let self = self else { return }
            if self.recentProjectsView.isHidden {
                self.window?.makeFirstResponder(self.textView)
            }
        }
        root.addSubview(quickOpenPanel)

        globalSearchPanel.translatesAutoresizingMaskIntoConstraints = false
        globalSearchPanel.isHidden = true
        globalSearchPanel.onSelectResult = { [weak self] result in
            self?.openFile(
                result.url,
                line: result.lineNumber,
                column: result.column,
                matchLength: result.matchLength
            )
        }
        globalSearchPanel.onClose = { [weak self] in
            guard let self = self else { return }
            if self.recentProjectsView.isHidden {
                self.window?.makeFirstResponder(self.textView)
            }
        }
        root.addSubview(globalSearchPanel)

        projectManagerPanel.translatesAutoresizingMaskIntoConstraints = false
        projectManagerPanel.isHidden = true
        projectManagerPanel.onSelectProject = { [weak self] url, inNewWindow in
            guard let self = self else { return }
            if inNewWindow {
                self.onOpenFoldersInNewWindows?([url])
            } else {
                self.promptProjectManagerOpenBehavior(for: url)
            }
        }
        projectManagerPanel.onOpenNewFolderRequested = { [weak self] in self?.openFolderDialog() }
        projectManagerPanel.onClose = { [weak self] in
            guard let self = self else { return }
            if self.recentProjectsView.isHidden {
                self.window?.makeFirstResponder(self.textView)
            }
        }
        root.addSubview(projectManagerPanel)

        let quickOpenWidth = quickOpenPanel.widthAnchor.constraint(equalToConstant: 560)
        quickOpenWidth.priority = .defaultHigh
        let globalSearchWidth = globalSearchPanel.widthAnchor.constraint(equalToConstant: 640)
        globalSearchWidth.priority = .defaultHigh
        let projectManagerWidth = projectManagerPanel.widthAnchor.constraint(equalToConstant: 560)
        projectManagerWidth.priority = .defaultHigh

        let topContentAnchor = (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor
        statusBarHeightConstraint = statusBar.heightAnchor.constraint(equalToConstant: 24)
        NSLayoutConstraint.activate([
            titlebarVibrancy.topAnchor.constraint(equalTo: root.topAnchor),
            titlebarVibrancy.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            titlebarVibrancy.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            titlebarVibrancy.bottomAnchor.constraint(equalTo: topContentAnchor),

            titlebarTintView.topAnchor.constraint(equalTo: titlebarVibrancy.topAnchor),
            titlebarTintView.leadingAnchor.constraint(equalTo: titlebarVibrancy.leadingAnchor),
            titlebarTintView.trailingAnchor.constraint(equalTo: titlebarVibrancy.trailingAnchor),
            titlebarTintView.bottomAnchor.constraint(equalTo: titlebarVibrancy.bottomAnchor),

            quickOpenPanel.topAnchor.constraint(equalTo: topContentAnchor, constant: 12),
            quickOpenPanel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            quickOpenWidth,
            quickOpenPanel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -40),
            quickOpenPanel.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),

            globalSearchPanel.topAnchor.constraint(equalTo: topContentAnchor, constant: 12),
            globalSearchPanel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            globalSearchWidth,
            globalSearchPanel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -40),
            globalSearchPanel.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),

            projectManagerPanel.topAnchor.constraint(equalTo: topContentAnchor, constant: 12),
            projectManagerPanel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            projectManagerWidth,
            projectManagerPanel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -40),
            projectManagerPanel.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),

            splitView.topAnchor.constraint(equalTo: topContentAnchor),
            splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            recentProjectsView.topAnchor.constraint(equalTo: topContentAnchor),
            recentProjectsView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            recentProjectsView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            recentProjectsView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBarHeightConstraint
        ])

        // Collapse sidebar initially until a folder is opened (before layout so splitView starts full-width)
        fileTree.containerView.isHidden = true
        applyBottomBarVisibility()
        applyWordWrap()
        splitView.adjustSubviews()
        redistributeRightSplit()
        applyProjectTint()
        updateChrome()
        setupOverlayEventMonitor()
        tintObserver = NotificationCenter.default.addObserver(
            forName: ProjectTintStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self, let folder = self.currentFolderURL else { return }
            if let path = note.userInfo?["path"] as? String,
               path != folder.standardizedFileURL.path {
                return
            }
            self.applyProjectTint()
        }
        windowActiveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeMainNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.updateGitBranch()
        }
    }

    deinit {
        stopWatchingGitDir()
        NotificationCenter.default.removeObserver(self)
        if let tintObserver = tintObserver {
            NotificationCenter.default.removeObserver(tintObserver)
        }
        if let windowActiveObserver = windowActiveObserver {
            NotificationCenter.default.removeObserver(windowActiveObserver)
        }
        ProjectTintColorPanelCoordinator.shared.detach(owner: self)
        if let monitor = overlayEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func setupOverlayEventMonitor() {
        overlayEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self = self, let win = self.window, event.window === win else { return event }
            let quickOpenVisible = !self.quickOpenPanel.isHidden
            let globalSearchVisible = !self.globalSearchPanel.isHidden
            let projectManagerVisible = !self.projectManagerPanel.isHidden
            guard quickOpenVisible || globalSearchVisible || projectManagerVisible else { return event }

            if event.type == .keyDown {
                if event.keyCode == 53 { // Escape closes active overlay regardless of focus
                    if projectManagerVisible {
                        self.projectManagerPanel.closeManager()
                    }
                    if globalSearchVisible {
                        self.globalSearchPanel.closePanel()
                    }
                    if quickOpenVisible {
                        self.quickOpenPanel.closePalette()
                    }
                    return nil
                }
                return event
            }

            let point = event.locationInWindow
            if projectManagerVisible {
                let panelRect = self.projectManagerPanel.convert(self.projectManagerPanel.bounds, to: nil)
                if !panelRect.contains(point) {
                    let hitSidebarProjects = !self.fileTree.containerView.isHidden &&
                        self.fileTree.isPointInProjectsButton(point)
                    // Let left-click on a toggle button close via its own action instead of closing and re-opening.
                    if !(event.type == .leftMouseDown && hitSidebarProjects) {
                        self.projectManagerPanel.closeManager()
                    }
                }
            }
            if globalSearchVisible {
                let panelRect = self.globalSearchPanel.convert(self.globalSearchPanel.bounds, to: nil)
                if !panelRect.contains(point) {
                    let hitSidebarSearch = !self.fileTree.containerView.isHidden &&
                        self.fileTree.isPointInSearchButton(point)
                    if !(event.type == .leftMouseDown && hitSidebarSearch) {
                        self.globalSearchPanel.closePanel()
                    }
                }
            }
            if quickOpenVisible {
                let panelRect = self.quickOpenPanel.convert(self.quickOpenPanel.bounds, to: nil)
                if !panelRect.contains(point) {
                    self.quickOpenPanel.closePalette()
                }
            }
            return event
        }
    }

    // MARK: - Lifecycle Cleanup
    func prepareForClose() {
        tintPopover?.close()
        tintPopover = nil
        ProjectTintColorPanelCoordinator.shared.detach(owner: self)
        if let monitor = overlayEventMonitor {
            NSEvent.removeMonitor(monitor)
            overlayEventMonitor = nil
        }
        autoSaveWorkItem?.cancel()
        performAutoSave()
        terminalView.stopAllSessions()
        for t in extraTerminals {
            t.stopAllSessions()
        }
        for pane in webViewPanes {
            pane.cleanup()
        }
    }

    func showQuickOpen() {
        if !projectManagerPanel.isHidden {
            projectManagerPanel.closeManager()
        }
        if !globalSearchPanel.isHidden {
            globalSearchPanel.closePanel()
        }
        if !quickOpenPanel.isHidden {
            quickOpenPanel.closePalette()
            return
        }
        if currentFolderURL == nil, let dir = currentFileURL?.deletingLastPathComponent() {
            quickOpenPanel.indexFolder(dir)
        }
        quickOpenPanel.openPalette()
    }

    func showGlobalSearch() {
        if !projectManagerPanel.isHidden {
            projectManagerPanel.closeManager()
        }
        if !quickOpenPanel.isHidden {
            quickOpenPanel.closePalette()
        }
        if !globalSearchPanel.isHidden {
            globalSearchPanel.closePanel()
            return
        }
        let targetFolder = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
        let selected = (textView.string as NSString).substring(with: textView.selectedRange())
        let initialQuery = (!selected.isEmpty && !selected.contains("\n")) ? selected : nil
        globalSearchPanel.openPanel(folderURL: targetFolder, initialQuery: initialQuery)
    }

    func showProjectManager() {
        if !quickOpenPanel.isHidden {
            quickOpenPanel.closePalette()
        }
        if !globalSearchPanel.isHidden {
            globalSearchPanel.closePanel()
        }
        if !projectManagerPanel.isHidden {
            projectManagerPanel.closeManager()
            return
        }
        projectManagerPanel.openManager(currentFolder: currentFolderURL)
    }

    @objc private func projectTintButtonClicked() {
        showProjectTintPicker()
    }

    func showProjectTintPicker() {
        guard let folderURL = currentFolderURL else { return }
        if !quickOpenPanel.isHidden { quickOpenPanel.closePalette() }
        if !globalSearchPanel.isHidden { globalSearchPanel.closePanel() }
        if !projectManagerPanel.isHidden { projectManagerPanel.closeManager() }

        if let popover = tintPopover, popover.isShown {
            popover.close()
            return
        }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = ProjectTintPopoverController(
            folderURL: folderURL,
            colorPanelOwner: self
        )
        tintPopover = popover

        if !statusBar.isHidden, !projectTintBtn.isHidden, projectTintBtn.window != nil {
            popover.show(relativeTo: projectTintBtn.bounds, of: projectTintBtn, preferredEdge: .maxY)
        } else if !fileTree.containerView.isHidden {
            popover.show(relativeTo: fileTree.containerView.bounds, of: fileTree.containerView, preferredEdge: .maxX)
        } else if let contentView = window?.contentView {
            let anchor = NSRect(x: contentView.bounds.midX - 1, y: contentView.bounds.maxY - 2, width: 2, height: 2)
            popover.show(relativeTo: anchor, of: contentView, preferredEdge: .minY)
        }
    }

    private func applyProjectTint() {
        let hasFolder = (currentFolderURL != nil)
        projectTintBtn.isHidden = !hasFolder
        if hasFolder {
            encodingTrailingToHideBtnConstraint.isActive = false
            encodingTrailingToTintConstraint.isActive = true
        } else {
            encodingTrailingToTintConstraint.isActive = false
            encodingTrailingToHideBtnConstraint.isActive = true
        }

        let tint = ProjectTintStore.shared.tint(for: currentFolderURL)
        if let tint = tint {
            titlebarTintView.layer?.backgroundColor = tint.blendedColor.cgColor
            titlebarTintView.isHidden = false
            projectTintDot.layer?.backgroundColor = tint.baseColor.cgColor
            projectTintDot.isHidden = !hasFolder
            projectTintBtn.contentTintColor = tint.baseColor
        } else {
            titlebarTintView.layer?.backgroundColor = NSColor.clear.cgColor
            titlebarTintView.isHidden = true
            projectTintDot.isHidden = true
            projectTintBtn.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
        }
        fileTree.setTint(tint)
    }

    private func enterWorkspaceIfNeeded() {
        guard !recentProjectsView.isHidden else { return }
        recentProjectsView.isHidden = true
        if !terminalView.isHidden {
            redistributeRightSplit()
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
        }
    }

    func toggleAutoSave() {
        isAutoSaveEnabled.toggle()
        if isAutoSaveEnabled {
            performAutoSave()
        } else {
            autoSaveWorkItem?.cancel()
        }
    }

    private func scheduleAutoSave() {
        guard isAutoSaveEnabled, currentFileURL != nil else { return }
        autoSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.performAutoSave()
        }
        autoSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    private func performAutoSave() {
        guard isAutoSaveEnabled, isDirty, let url = currentFileURL else { return }
        do {
            try textView.string.write(to: url, atomically: true, encoding: .utf8)
            isDirty = false
            updateChrome()
        } catch {
            // Ignore transient auto-save errors; user can still save manually
        }
    }

    // MARK: - File & Folder Operations
    func handleIncomingURLs(_ urls: [URL]) {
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

        for fileURL in files {
            openFile(fileURL)
        }

        if !folders.isEmpty {
            handleIncomingFolders(folders)
        }
    }

    func handleIncomingFolders(_ folders: [URL]) {
        guard !folders.isEmpty else { return }

        // Single folder dropped onto an empty window loads directly
        if !hasOpenFolder && folders.count == 1 {
            openFolder(folders[0])
            return
        }

        promptForFolderOpenBehavior(folders)
    }

    private func promptForFolderOpenBehavior(_ folders: [URL]) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "Open Folder")

        if folders.count == 1 {
            let folderName = folders[0].lastPathComponent
            alert.messageText = "Open \"\(folderName)\"?"
            alert.informativeText = "This window already has a folder open. Choose whether to open it in a new window or replace the current workspace."
        } else {
            alert.messageText = "Open \(folders.count) Folders?"
            alert.informativeText = "Open each folder in its own new window, or open \"\(folders[0].lastPathComponent)\" in the current window and the remaining \(folders.count - 1) in new windows."
        }

        alert.addButton(withTitle: "Open in New Window")      // .alertFirstButtonReturn
        alert.addButton(withTitle: "Open in Current Window")  // .alertSecondButtonReturn
        alert.addButton(withTitle: "Cancel")                  // .alertThirdButtonReturn

        let applyChoice: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self else { return }
            switch response {
            case .alertFirstButtonReturn:
                if !self.hasOpenFolder && !self.hasOpenOrModifiedContent {
                    self.openFolder(folders[0])
                    if folders.count > 1 {
                        self.onOpenFoldersInNewWindows?(Array(folders.dropFirst()))
                    }
                } else {
                    self.onOpenFoldersInNewWindows?(folders)
                }
            case .alertSecondButtonReturn:
                self.openFolder(folders[0])
                if folders.count > 1 {
                    self.onOpenFoldersInNewWindows?(Array(folders.dropFirst()))
                }
            default:
                break
            }
        }

        if let window = self.window {
            alert.beginSheetModal(for: window, completionHandler: applyChoice)
        } else {
            applyChoice(alert.runModal())
        }
    }

    private func promptProjectManagerOpenBehavior(for url: URL) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "Open Project")
        alert.messageText = "Open \"\(url.lastPathComponent)\"?"
        alert.informativeText = "Choose whether to open this project in the existing window (restarts SubLite to this project) or in a new window."

        alert.addButton(withTitle: "Open in Existing Window") // .alertFirstButtonReturn (default)
        alert.addButton(withTitle: "Open in New Window")      // .alertSecondButtonReturn
        alert.addButton(withTitle: "Cancel")                  // .alertThirdButtonReturn

        let applyChoice: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self else { return }
            switch response {
            case .alertFirstButtonReturn:
                self.onRestartWithProject?(url)
            case .alertSecondButtonReturn:
                self.onOpenFoldersInNewWindows?([url])
            default:
                break
            }
        }

        if let window = self.window {
            alert.beginSheetModal(for: window, completionHandler: applyChoice)
        } else {
            applyChoice(alert.runModal())
        }
    }

    func newFile() {
        enterWorkspaceIfNeeded()
        currentFileURL = nil
        currentLanguage = .plainText
        isDirty = false
        highlightWorkItem?.cancel()
        scrollHighlightWorkItem?.cancel()
        highlightedLargeFileRange = nil
        textView.string = ""
        lineNumberView.invalidateLineCache()
        updateChrome()
        window?.makeFirstResponder(textView)
    }

    func openFile(_ url: URL, line: Int? = nil, column: Int? = nil, matchLength: Int? = nil) {
        enterWorkspaceIfNeeded()
        if editorPreviewSplitView.isHidden {
            editorPreviewSplitView.isHidden = false
            rightSplitView.adjustSubviews()
            if !terminalView.isHidden {
                positionTerminalHalf()
            }
        }
        do {
            let content: String
            if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
                content = utf8
            } else {
                var enc = String.Encoding.utf8
                content = try String(contentsOf: url, usedEncoding: &enc)
            }
            currentFileURL = url
            currentLanguage = CodeLanguage.detect(from: url)
            isDirty = false
            autoSaveWorkItem?.cancel()
            quickOpenPanel.recordRecentFile(url)
            scrollHighlightWorkItem?.cancel()
            highlightedLargeFileRange = nil
            textView.typingAttributes = [
                .foregroundColor: Theme.text,
                .font: editorFont
            ]
            textView.string = content
            lineNumberView.invalidateLineCache()
            if let tc = textView.textContainer {
                textView.layoutManager?.ensureLayout(for: tc)
            }
            if let line = line {
                selectLocation(line: line, column: column ?? 0, length: matchLength ?? 0)
            } else {
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scrollToBeginningOfDocument(nil)
            }
            applyHighlighting(resetFullBaseAttributes: true)
            textView.needsDisplay = true
            updateChrome()
            if hasPreviewableFileOpen && !markdownPreviewView.isHidden {
                updatePreview(resetScroll: true)
            }
            window?.makeFirstResponder(textView)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    private func selectLocation(line: Int, column: Int, length: Int) {
        let nsString = textView.string as NSString
        let totalLength = nsString.length
        var currentLine = 1
        var lineStart = 0

        while currentLine < line && lineStart < totalLength {
            let lineRange = nsString.lineRange(for: NSRange(location: lineStart, length: 0))
            lineStart = NSMaxRange(lineRange)
            currentLine += 1
        }

        let targetLineRange = nsString.lineRange(for: NSRange(location: min(lineStart, totalLength), length: 0))
        let clampedCol = min(max(0, column), targetLineRange.length)
        let loc = min(targetLineRange.location + clampedCol, totalLength)
        let len = min(max(0, length), totalLength - loc)
        let selection = NSRange(location: loc, length: len)

        textView.setSelectedRange(selection)
        textView.scrollRangeToVisible(selection)
        if len > 0 {
            textView.showFindIndicator(for: selection)
        }
    }

    func openFolder(_ url: URL) {
        let standardized = url.standardizedFileURL
        let isSwitchingFolder = (currentFolderURL != nil && currentFolderURL != standardized)
        if isSwitchingFolder {
            tintPopover?.close()
            ProjectTintColorPanelCoordinator.shared.detach(owner: self)
            autoSaveWorkItem?.cancel()
            performAutoSave()
            currentFileURL = nil
            currentLanguage = .plainText
            isDirty = false
            highlightWorkItem?.cancel()
            scrollHighlightWorkItem?.cancel()
            highlightedLargeFileRange = nil
            textView.string = ""
            lineNumberView.invalidateLineCache()
            if !findBar.isHidden {
                hideFindBar()
            }
        }
        currentFolderURL = standardized
        RecentProjectsStore.shared.record(standardized)
        let startedFromWelcome = !recentProjectsView.isHidden
        enterWorkspaceIfNeeded()
        fileTree.containerView.isHidden = false
        fileTree.loadFolder(standardized)
        quickOpenPanel.indexFolder(standardized)
        positionSidebar()
        if !terminalView.isHidden && !startedFromWelcome {
            terminalView.setWorkingDirectory(standardized)
        }
        applyProjectTint()
        updateChrome()
    }

    @objc func openFileDialog() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                openFile(url)
            }
        }
    }

    @objc func openFolderDialog() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let urls = panel.urls
            if hasOpenFolder || hasOpenOrModifiedContent {
                onOpenFoldersInNewWindows?(urls)
            } else {
                openFolder(urls[0])
                if urls.count > 1 {
                    onOpenFoldersInNewWindows?(Array(urls.dropFirst()))
                }
            }
        }
    }

    func toggleSidebar() {
        fileTree.containerView.isHidden.toggle()
        if !fileTree.containerView.isHidden {
            positionSidebar()
        } else {
            splitView.adjustSubviews()
            splitView.needsLayout = true
            splitView.layoutSubtreeIfNeeded()
            splitView.needsDisplay = true
        }
    }

    @objc private func sidebarSideButtonClicked() {
        toggleSidebarSide()
    }

    func toggleSidebarSide() {
        isSidebarOnRight.toggle()
        sidebarSideBtn.title = isSidebarOnRight ? "Sidebar: Right" : "Sidebar: Left"
        splitView.removeArrangedSubview(fileTree.containerView)
        splitView.removeArrangedSubview(rightSplitView)
        if isSidebarOnRight {
            splitView.addArrangedSubview(rightSplitView)
            splitView.addArrangedSubview(fileTree.containerView)
        } else {
            splitView.addArrangedSubview(fileTree.containerView)
            splitView.addArrangedSubview(rightSplitView)
        }
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        if !fileTree.containerView.isHidden {
            positionSidebar()
        } else {
            splitView.adjustSubviews()
        }
    }

    private func positionSidebar() {
        splitView.adjustSubviews()
        if isSidebarOnRight {
            let pos = max(240, splitView.bounds.width - 220)
            splitView.setPosition(pos, ofDividerAt: 0)
        } else {
            splitView.setPosition(220, ofDividerAt: 0)
        }
    }

    @objc private func previewButtonClicked() {
        toggleMarkdownPreview()
    }

    func toggleMarkdownPreview() {
        if markdownPreviewView.isHidden {
            guard canShowPreview else { return }
            markdownPreviewView.isHidden = false
            refreshEditorPreviewSplitLayout()
            let total = editorPreviewSplitView.bounds.width
            if total > 0 {
                editorPreviewSplitView.setPosition(floor(total * 0.5), ofDividerAt: 0)
            }
            editorPreviewSplitView.layoutSubtreeIfNeeded()
            updatePreview(resetScroll: true)
        } else {
            closeMarkdownPreview()
        }
        updatePreviewButtonAppearance()
    }

    private func closeMarkdownPreview() {
        previewUpdateWorkItem?.cancel()
        guard !markdownPreviewView.isHidden else { return }
        markdownPreviewView.isHidden = true
        refreshEditorPreviewSplitLayout()
        if isWordWrapEnabled, let tc = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: tc)
        }
        lineNumberView.refresh()
    }

    private func refreshEditorPreviewSplitLayout() {
        editorPreviewSplitView.adjustSubviews()
        editorPreviewSplitView.needsLayout = true
        editorPreviewSplitView.layoutSubtreeIfNeeded()
        editorPreviewSplitView.needsDisplay = true
        if !markdownPreviewView.isHidden {
            markdownPreviewView.needsLayout = true
            markdownPreviewView.layoutSubtreeIfNeeded()
        }
    }

    private func updatePreviewButtonAppearance() {
        previewBtn.contentTintColor = markdownPreviewView.isHidden
            ? NSColor(white: 0.78, alpha: 1.0)
            : NSColor(hex: 0x61AFEF)
    }

    private func updatePreview(resetScroll: Bool = false) {
        guard !markdownPreviewView.isHidden, hasPreviewableFileOpen else { return }
        let baseURL = currentFileURL?.deletingLastPathComponent()
        if hasMermaidFileOpen {
            markdownPreviewView.update(
                mermaid: textView.string,
                baseURL: baseURL,
                resetScroll: resetScroll
            )
        } else {
            markdownPreviewView.update(
                markdown: textView.string,
                baseURL: baseURL,
                resetScroll: resetScroll
            )
        }
    }

    private func schedulePreviewUpdate() {
        guard !markdownPreviewView.isHidden, hasPreviewableFileOpen else { return }
        previewUpdateWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.updatePreview(resetScroll: false)
        }
        previewUpdateWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    @objc private func editorButtonClicked() {
        toggleEditor()
    }

    func toggleEditor() {
        editorPreviewSplitView.isHidden.toggle()
        if editorPreviewSplitView.isHidden {
            if terminalView.isHidden {
                terminalView.isHidden = false
                let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
                terminalView.ensureStarted(in: dir)
            }
            refreshRightSplitLayout()
            terminalView.focusTerminal()
        } else {
            refreshRightSplitLayout()
            if !terminalView.isHidden {
                positionTerminalHalf()
            }
            window?.makeFirstResponder(textView)
        }
        updateChrome()
    }

    @objc private func terminalButtonClicked() {
        toggleTerminal()
    }

    @objc private func terminalDockButtonClicked() {
        toggleTerminalDock()
    }

    func toggleTerminal() {
        let wasWelcome = !recentProjectsView.isHidden
        if wasWelcome {
            recentProjectsView.isHidden = true
            terminalView.isHidden = false
            redistributeRightSplit()
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
            terminalView.focusTerminal()
            updateChrome()
            return
        }
        terminalView.isHidden.toggle()
        if !terminalView.isHidden {
            if !editorPreviewSplitView.isHidden {
                positionTerminalHalf()
            } else {
                refreshRightSplitLayout()
            }
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
            terminalView.focusTerminal()
        } else {
            if editorPreviewSplitView.isHidden {
                editorPreviewSplitView.isHidden = false
            }
            refreshRightSplitLayout()
            updateChrome()
            window?.makeFirstResponder(textView)
        }
    }

    func openTerminal(in directory: URL) {
        if !recentProjectsView.isHidden {
            recentProjectsView.isHidden = true
            terminalView.isHidden = false
            redistributeRightSplit()
        } else if terminalView.isHidden {
            terminalView.isHidden = false
            if !editorPreviewSplitView.isHidden {
                positionTerminalHalf()
            } else {
                refreshRightSplitLayout()
            }
        }
        terminalView.openSession(in: directory)
        terminalView.focusTerminal()
    }

    func triggerVoiceDictate() {
        if terminalView.isHidden {
            toggleTerminal()
        } else {
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
            terminalView.focusTerminal()
        }
        terminalView.triggerMicShortcut()
    }

    func toggleTerminalDock() {
        let next: TerminalDockPosition
        switch terminalDockPosition {
        case .bottom: next = .right
        case .right: next = .left
        case .left: next = .top
        case .top: next = .bottom
        }
        applyTerminalDock(next)
    }

    func addSplitTerminalPane() {
        let pane = TerminalView()
        pane.onClose = { [weak self, weak pane] in
            guard let self = self, let pane = pane else { return }
            pane.stopAllSessions()
            self.rightSplitView.removeArrangedSubview(pane)
            pane.removeFromSuperview()
            self.extraTerminals.removeAll { $0 === pane }
            self.redistributeRightSplit()
        }
        pane.onSplitPane = { [weak self] in self?.addSplitTerminalPane() }
        pane.onDragMoved = { [weak self, weak pane] event in
            guard let self = self, let pane = pane else { return }
            self.updateDropPreview(for: event, pane: pane)
        }
        pane.onDragEnded = { [weak self] _ in
            self?.commitDropPreview()
        }
        extraTerminals.append(pane)
        rightSplitView.addArrangedSubview(pane)
        rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: rightSplitView.arrangedSubviews.count - 1)
        let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
        pane.ensureStarted(in: dir)
        redistributeRightSplit()
        pane.focusTerminal()
    }

    @objc private func webViewButtonClicked() {
        if webViewPanes.isEmpty {
            addWebViewPane()
        } else {
            closeAllWebViewPanes()
        }
    }

    func addWebViewPane(urlString: String? = nil) {
        if !recentProjectsView.isHidden {
            recentProjectsView.isHidden = true
        }
        let pane = WebViewPane()
        pane.onClose = { [weak self, weak pane] in
            guard let self = self, let pane = pane else { return }
            pane.cleanup()
            self.rightSplitView.removeArrangedSubview(pane)
            pane.removeFromSuperview()
            self.webViewPanes.removeAll { $0 === pane }
            if self.editorPreviewSplitView.isHidden && self.terminalView.isHidden && self.extraTerminals.isEmpty && self.webViewPanes.isEmpty {
                self.editorPreviewSplitView.isHidden = false
            }
            self.redistributeRightSplit()
            self.updateChrome()
        }
        pane.onSplitPane = { [weak self] in self?.addWebViewPane() }
        pane.onDragMoved = { [weak self, weak pane] event in
            guard let self = self, let pane = pane else { return }
            self.updateDropPreview(for: event, pane: pane)
        }
        pane.onDragEnded = { [weak self] _ in
            self?.commitDropPreview()
        }
        webViewPanes.append(pane)
        rightSplitView.addArrangedSubview(pane)
        rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: rightSplitView.arrangedSubviews.count - 1)
        redistributeRightSplit()
        updateChrome()
        if let urlString = urlString {
            pane.loadURLString(urlString)
            pane.focusWebView()
        } else {
            pane.focusURLBar()
        }
    }

    private func closeAllWebViewPanes() {
        for pane in webViewPanes {
            pane.cleanup()
            rightSplitView.removeArrangedSubview(pane)
            pane.removeFromSuperview()
        }
        webViewPanes.removeAll()
        if editorPreviewSplitView.isHidden && terminalView.isHidden && extraTerminals.isEmpty {
            editorPreviewSplitView.isHidden = false
        }
        redistributeRightSplit()
        updateChrome()
    }

    private func redistributeRightSplit() {
        refreshRightSplitLayout()
        let visible = rightSplitView.arrangedSubviews.filter { !$0.isHidden }
        guard visible.count > 1 else { return }
        let total = rightSplitView.isVertical ? rightSplitView.bounds.width : rightSplitView.bounds.height
        guard total > 0 else { return }
        let step = floor(total / CGFloat(visible.count))
        for i in 0..<(visible.count - 1) {
            rightSplitView.setPosition(step * CGFloat(i + 1), ofDividerAt: i)
        }
        rightSplitView.layoutSubtreeIfNeeded()
    }

    private func applyTerminalDock(_ position: TerminalDockPosition) {
        terminalDockPosition = position
        let isVertical = (position == .left || position == .right)
        rightSplitView.isVertical = isVertical

        let terminalFirst = (position == .left || position == .top)
        let allTerms: [NSView] = [terminalView] + extraTerminals
        let ordered: [NSView] = terminalFirst
            ? (allTerms + [editorPreviewSplitView] + webViewPanes)
            : ([editorPreviewSplitView] + allTerms + webViewPanes)

        for v in rightSplitView.arrangedSubviews {
            rightSplitView.removeArrangedSubview(v)
        }
        for (idx, v) in ordered.enumerated() {
            rightSplitView.addArrangedSubview(v)
            rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: idx)
        }

        terminalDockBtn.title = "Term: \(position.rawValue)"

        if !terminalView.isHidden || !extraTerminals.isEmpty || !webViewPanes.isEmpty {
            redistributeRightSplit()
            if !terminalView.isHidden {
                terminalView.focusTerminal()
            }
        } else {
            refreshRightSplitLayout()
        }
    }

    private func refreshRightSplitLayout() {
        rightSplitView.adjustSubviews()
        rightSplitView.needsLayout = true
        rightSplitView.layoutSubtreeIfNeeded()
        rightSplitView.needsDisplay = true
        refreshEditorPreviewSplitLayout()
    }

    private func positionTerminalHalf() {
        redistributeRightSplit()
    }

    private func updateDropPreview(for event: NSEvent, pane: NSView) {
        guard let root = window?.contentView else { return }
        let ptInRight = rightSplitView.convert(event.locationInWindow, from: nil)
        let b = rightSplitView.bounds
        guard b.width > 0 && b.height > 0 else { return }

        // rightSplitView is flipped (y = 0 is TOP, y = b.height is BOTTOM)
        let nx = max(0, min(1, ptInRight.x / b.width))
        let ny = max(0, min(1, ptInRight.y / b.height))

        let distLeft = nx
        let distRight = 1 - nx
        let distTop = ny
        let distBottom = 1 - ny
        let minDist = min(distLeft, distRight, distTop, distBottom)

        let hoveredRegion: TerminalDockPosition
        if minDist == distLeft { hoveredRegion = .left }
        else if minDist == distRight { hoveredRegion = .right }
        else if minDist == distTop { hoveredRegion = .top }
        else { hoveredRegion = .bottom }

        let previewRectInRight: NSRect
        switch hoveredRegion {
        case .left:   previewRectInRight = NSRect(x: 0, y: 0, width: b.width * 0.5, height: b.height)
        case .right:  previewRectInRight = NSRect(x: b.width * 0.5, y: 0, width: b.width * 0.5, height: b.height)
        case .top:    previewRectInRight = NSRect(x: 0, y: 0, width: b.width, height: b.height * 0.5)
        case .bottom: previewRectInRight = NSRect(x: 0, y: b.height * 0.5, width: b.width, height: b.height * 0.5)
        }

        draggedPane = pane
        pendingHoveredRegion = hoveredRegion
        dropPreviewView.frame = root.convert(previewRectInRight, from: rightSplitView)
        dropPreviewView.isHidden = false
    }

    private func commitDropPreview() {
        dropPreviewView.isHidden = true
        guard let region = pendingHoveredRegion, let pane = draggedPane else {
            pendingHoveredRegion = nil
            draggedPane = nil
            return
        }
        pendingHoveredRegion = nil
        draggedPane = nil

        if terminalView.isHidden && pane === terminalView {
            terminalView.isHidden = false
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
        }

        let isVertical = (region == .left || region == .right)
        rightSplitView.isVertical = isVertical

        var arranged = rightSplitView.arrangedSubviews
        arranged.removeAll { $0 === pane }
        if region == .left || region == .top {
            arranged.insert(pane, at: 0)
        } else {
            arranged.append(pane)
        }

        for v in rightSplitView.arrangedSubviews {
            rightSplitView.removeArrangedSubview(v)
        }
        for (idx, v) in arranged.enumerated() {
            rightSplitView.addArrangedSubview(v)
            rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: idx)
        }

        // Keep terminalDockPosition label synced when primary terminal moves
        if pane === terminalView {
            terminalDockPosition = region
        } else if pane === editorPreviewSplitView {
            switch region {
            case .left: terminalDockPosition = .right
            case .right: terminalDockPosition = .left
            case .top: terminalDockPosition = .bottom
            case .bottom: terminalDockPosition = .top
            }
        }
        terminalDockBtn.title = "Term: \(terminalDockPosition.rawValue)"

        redistributeRightSplit()
    }

    @objc private func wordWrapButtonClicked() {
        toggleWordWrap()
    }

    @objc private func hideBottomBarButtonClicked() {
        toggleBottomBar()
    }

    func toggleBottomBar() {
        isBottomBarHidden.toggle()
        applyBottomBarVisibility()
    }

    private func applyBottomBarVisibility() {
        let hidden = isBottomBarHidden
        statusBar.isHidden = hidden
        statusBarHeightConstraint.constant = hidden ? 0 : 24
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    func toggleWordWrap() {
        isWordWrapEnabled.toggle()
        UserDefaults.standard.set(isWordWrapEnabled, forKey: Self.wordWrapKey)
        applyWordWrap()
    }

    private func applyWordWrap() {
        wrapBtn.title = isWordWrapEnabled ? "Wrap: On" : "Wrap: Off"
        wrapBtn.contentTintColor = isWordWrapEnabled
            ? NSColor(hex: 0x61AFEF)
            : NSColor(white: 0.78, alpha: 1.0)

        if isWordWrapEnabled {
            let contentWidth = editorScrollView.contentSize.width
            textView.isHorizontallyResizable = false
            textView.textContainer?.widthTracksTextView = true
            if contentWidth > 0 {
                let targetWidth = max(200, contentWidth)
                textView.textContainer?.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
                textView.frame.size.width = contentWidth
            }
            editorScrollView.hasHorizontalScroller = false
        } else {
            textView.isHorizontallyResizable = true
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            editorScrollView.hasHorizontalScroller = true
        }
        if let tc = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: tc)
        }
        lineNumberView.refresh()
    }

    // MARK: - NSSplitViewDelegate
    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        if splitView === self.editorPreviewSplitView {
            return markdownPreviewView.isHidden
        }
        if splitView === self.splitView {
            return fileTree.containerView.isHidden
        }
        return splitView.arrangedSubviews.filter { !$0.isHidden }.count <= 1
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === self.splitView {
            return isSidebarOnRight ? 240 : 140
        }
        if splitView === self.editorPreviewSplitView {
            return min(200, max(120, floor(splitView.bounds.width * 0.35)))
        }
        return rightSplitView.isVertical ? 200 : 100
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === self.splitView {
            return isSidebarOnRight
                ? max(240, splitView.bounds.width - 140)
                : max(160, splitView.bounds.width - 240)
        }
        if splitView === self.editorPreviewSplitView {
            let total = splitView.bounds.width
            let minPane = min(200, max(120, floor(total * 0.35)))
            return max(minPane, total - minPane)
        }
        let total = rightSplitView.isVertical ? rightSplitView.bounds.width : rightSplitView.bounds.height
        let minSecond: CGFloat = rightSplitView.isVertical ? 200 : 100
        return max(minSecond, total - minSecond)
    }

    private enum FocusedArea {
        case terminal(TerminalView)
        case webView(WebViewPane)
        case sidebar
        case editor
    }

    private func focusedArea() -> FocusedArea {
        if let responderView = window?.firstResponder as? NSView {
            for term in [terminalView] + extraTerminals {
                if !term.isHidden, responderView.isDescendant(of: term) {
                    return .terminal(term)
                }
            }
            for pane in webViewPanes {
                if !pane.isHidden, responderView.isDescendant(of: pane) {
                    return .webView(pane)
                }
            }
            if !fileTree.containerView.isHidden, responderView.isDescendant(of: fileTree.containerView) {
                return .sidebar
            }
        }
        return .editor
    }

    func zoomIn() {
        switch focusedArea() {
        case .terminal(let term):
            term.zoomIn()
        case .webView(let pane):
            pane.zoomIn()
        case .sidebar:
            fileTree.zoomIn()
        case .editor:
            setFontSize(fontSize + 1)
        }
    }

    func zoomOut() {
        switch focusedArea() {
        case .terminal(let term):
            term.zoomOut()
        case .webView(let pane):
            pane.zoomOut()
        case .sidebar:
            fileTree.zoomOut()
        case .editor:
            setFontSize(fontSize - 1)
        }
    }

    func resetZoom() {
        switch focusedArea() {
        case .terminal(let term):
            term.resetZoom()
        case .webView(let pane):
            pane.resetZoom()
        case .sidebar:
            fileTree.resetZoom()
        case .editor:
            setFontSize(Self.defaultEditorFontSize)
        }
    }

    private func setFontSize(_ newSize: CGFloat) {
        let clamped = min(36, max(9, newSize))
        guard clamped != fontSize else { return }
        fontSize = clamped
        UserDefaults.standard.set(Double(clamped), forKey: Self.editorFontSizeKey)
        let font = editorFont
        textView.font = font
        applyHighlighting(resetFullBaseAttributes: true)
        lineNumberView.refresh()
    }

    func saveFile() {
        guard let url = currentFileURL else {
            saveFileAs()
            return
        }
        do {
            try textView.string.write(to: url, atomically: true, encoding: .utf8)
            isDirty = false
            updateChrome()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func saveFileAs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = currentFileURL?.lastPathComponent ?? "untitled.txt"
        if panel.runModal() == .OK, let url = panel.url {
            currentFileURL = url
            currentLanguage = CodeLanguage.detect(from: url)
            saveFile()
            applyHighlighting(resetFullBaseAttributes: true)
        }
    }

    // MARK: - Syntax Highlighting & Status
    func textDidChange(_ notification: Notification) {
        isDirty = true
        highlightedLargeFileRange = nil
        updateChrome()
        scheduleHighlighting()
        schedulePreviewUpdate()
        scheduleAutoSave()
        if !findBar.isHidden {
            performSearch(query: findBar.findField.stringValue, caseSensitive: findBar.isCaseSensitive)
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        updateCursorPosition()
    }

    private func scheduleHighlighting(delay: TimeInterval = 0.05) {
        highlightWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.applyHighlighting() }
        highlightWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    @objc private func editorDidScroll(_ notification: Notification) {
        guard let storage = textView.textStorage, storage.length > 100_000,
              let lm = textView.layoutManager,
              let tc = textView.textContainer else { return }
        let visibleRect = editorScrollView.contentView.bounds
        let glyphRange = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        if let covered = highlightedLargeFileRange,
           charRange.location >= covered.location,
           NSMaxRange(charRange) <= NSMaxRange(covered) {
            return
        }
        scrollHighlightWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.applyHighlighting() }
        scrollHighlightWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: item)
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        guard let title = sender.selectedItem?.title,
              let lang = CodeLanguage(rawValue: title) else { return }
        currentLanguage = lang
        applyHighlighting(resetFullBaseAttributes: true)
        updateChrome()
        if hasPreviewableFileOpen && !markdownPreviewView.isHidden {
            updatePreview(resetScroll: true)
        }
    }

    private func applyHighlighting(resetFullBaseAttributes: Bool = false) {
        guard let storage = textView.textStorage else { return }
        let length = storage.length
        guard length > 0 else {
            highlightedLargeFileRange = nil
            return
        }
        if length > 100_000,
           let lm = textView.layoutManager,
           let tc = textView.textContainer {
            if resetFullBaseAttributes {
                storage.beginEditing()
                storage.setAttributes([
                    .foregroundColor: Theme.text,
                    .font: editorFont
                ], range: NSRange(location: 0, length: length))
                storage.endEditing()
            }
            let visibleRect = editorScrollView.contentView.bounds
            let glyphRange = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
            let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let start = max(0, charRange.location - 4000)
            let end = min(length, NSMaxRange(charRange) + 4000)
            let highlightRange = NSRange(location: start, length: end - start)
            SyntaxHighlighter.highlight(
                textStorage: storage,
                language: currentLanguage,
                font: editorFont,
                range: highlightRange
            )
            highlightedLargeFileRange = highlightRange
        } else {
            highlightedLargeFileRange = nil
            SyntaxHighlighter.highlight(textStorage: storage, language: currentLanguage, font: editorFont)
        }
    }

    @objc private func openInBrowserButtonClicked() {
        guard let url = currentFileURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func updateChrome() {
        let name = currentFileURL?.lastPathComponent ?? currentFolderURL?.lastPathComponent ?? "Untitled"
        let dot = isDirty ? " ●" : ""
        window?.title = "\(name)\(dot) — SubLite"
        pathLabel.stringValue = name + dot
        pathLabel.toolTip = currentFileURL?.path ?? currentFolderURL?.path
        langPopup.selectItem(withTitle: currentLanguage.rawValue)
        let ext = currentFileURL?.pathExtension.lowercased()
        let isHTMLFile = (ext == "html" || ext == "htm")
        openInBrowserBtn.isHidden = !(isHTMLFile && currentFileURL != nil)

        if !hasPreviewableFileOpen && !markdownPreviewView.isHidden {
            closeMarkdownPreview()
        }
        let showPreviewBtn = canShowPreview
        previewBtn.isHidden = !showPreviewBtn
        pathLabelTrailingToPreviewConstraint.isActive = showPreviewBtn
        pathLabelTrailingToSidebarConstraint.isActive = !showPreviewBtn
        updatePreviewButtonAppearance()

        updateTopOpenButtons()
        updateCursorPosition()
        updateGitBranch()
        webViewBtn.contentTintColor = webViewPanes.isEmpty
            ? NSColor(white: 0.78, alpha: 1.0)
            : NSColor(hex: 0x61AFEF)
    }

    private struct GitRepoInfo {
        let gitDirURL: URL
        let branchName: String
        let isDetached: Bool
    }

    private func resolveGitInfo(for directoryURL: URL) -> GitRepoInfo? {
        let fm = FileManager.default
        var dir = directoryURL.standardizedFileURL
        while true {
            let dotGitURL = dir.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: dotGitURL.path, isDirectory: &isDirectory) {
                let gitDir: URL?
                if isDirectory.boolValue {
                    gitDir = dotGitURL
                } else if let content = try? String(contentsOf: dotGitURL, encoding: .utf8) {
                    let line = content
                        .components(separatedBy: .newlines)
                        .first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("gitdir:") }
                    if let rawPath = line?.split(separator: ":", maxSplits: 1).last?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !rawPath.isEmpty {
                        if rawPath.hasPrefix("/") {
                            gitDir = URL(fileURLWithPath: rawPath).standardizedFileURL
                        } else {
                            gitDir = dir.appendingPathComponent(rawPath).standardizedFileURL
                        }
                    } else {
                        gitDir = nil
                    }
                } else {
                    gitDir = nil
                }

                if let gitDir = gitDir,
                   let headContent = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) {
                    let trimmed = headContent.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix("ref: ") {
                        let ref = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                        let branch = ref.hasPrefix("refs/heads/")
                            ? String(ref.dropFirst("refs/heads/".count))
                            : (ref as NSString).lastPathComponent
                        if !branch.isEmpty {
                            return GitRepoInfo(gitDirURL: gitDir, branchName: branch, isDetached: false)
                        }
                    } else if !trimmed.isEmpty {
                        let shortSHA = String(trimmed.prefix(7))
                        return GitRepoInfo(gitDirURL: gitDir, branchName: shortSHA, isDetached: true)
                    }
                }
                return nil
            }

            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path {
                return nil
            }
            dir = parent
        }
    }

    private func startWatchingGitDir(_ gitDirURL: URL?) {
        if watchedGitDirURL == gitDirURL, gitDirWatcher != nil {
            return
        }
        stopWatchingGitDir()
        guard let gitDirURL = gitDirURL else { return }

        let fd = open(gitDirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        watchedGitDirURL = gitDirURL

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleGitBranchRefresh()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        gitDirWatcher = source
        source.resume()
    }

    private func stopWatchingGitDir() {
        gitBranchRefreshWorkItem?.cancel()
        gitBranchRefreshWorkItem = nil
        gitDirWatcher?.cancel()
        gitDirWatcher = nil
        watchedGitDirURL = nil
    }

    private func scheduleGitBranchRefresh() {
        gitBranchRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.updateGitBranch()
        }
        gitBranchRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    private func updateGitBranch() {
        let targetDir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
        if let targetDir = targetDir, let info = resolveGitInfo(for: targetDir) {
            gitBranchLabel.stringValue = info.branchName
            gitBranchView.toolTip = info.isDetached
                ? "Detached HEAD at \(info.branchName)"
                : "Git Branch: \(info.branchName)"
            gitBranchView.isHidden = false
            startWatchingGitDir(info.gitDirURL)
        } else {
            gitBranchLabel.stringValue = ""
            gitBranchView.toolTip = nil
            gitBranchView.isHidden = true
            stopWatchingGitDir()
        }
    }

    private func updateTopOpenButtons() {
        let noFolder = (currentFolderURL == nil)
        let noFile = (currentFileURL == nil)
        topOpenFolderBtn.isHidden = !noFolder || !openInBrowserBtn.isHidden
        topOpenFileBtn.isHidden = !(noFolder && noFile) || !openInBrowserBtn.isHidden
    }

    private func updateCursorPosition() {
        let sel = textView.selectedRange()
        let pos = lineNumberView.lineAndColumn(for: sel.location)
        cursorLabel.stringValue = "Ln \(pos.line), Col \(pos.column)"
    }

    // MARK: - Find & Replace
    func showFindBar(focusReplace: Bool = false) {
        findBar.isHidden = false
        findBarHeightConstraint.constant = 64
        let selected = (textView.string as NSString).substring(with: textView.selectedRange())
        findBar.focusFind(initialQuery: selected.contains("\n") ? nil : selected)
        if focusReplace { findBar.focusReplace() }
    }

    func hideFindBar() {
        findBar.isHidden = true
        findBarHeightConstraint.constant = 0
        clearSearchHighlights()
        window?.makeFirstResponder(textView)
    }

    private func wireFindBar() {
        findBar.onSearchChanged = { [weak self] q, cs in self?.performSearch(query: q, caseSensitive: cs) }
        findBar.onFindNext = { [weak self] in self?.stepMatch(delta: 1) }
        findBar.onFindPrevious = { [weak self] in self?.stepMatch(delta: -1) }
        findBar.onReplaceOne = { [weak self] replacement in self?.replaceCurrent(with: replacement) }
        findBar.onReplaceAll = { [weak self] q, r, cs in self?.replaceAll(query: q, replacement: r, caseSensitive: cs) }
        findBar.onClose = { [weak self] in self?.hideFindBar() }
    }

    private func clearSearchHighlights() {
        guard let lm = textView.layoutManager else { return }
        let full = NSRange(location: 0, length: (textView.string as NSString).length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        searchMatches = []
        currentMatchIndex = -1
    }

    private func performSearch(query: String, caseSensitive: Bool) {
        clearSearchHighlights()
        guard !query.isEmpty, let lm = textView.layoutManager else {
            findBar.updateCount(current: 0, total: 0)
            return
        }

        let nsText = textView.string as NSString
        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var searchRange = NSRange(location: 0, length: nsText.length)

        while searchRange.location < nsText.length {
            let found = nsText.range(of: query, options: options, range: searchRange)
            if found.location == NSNotFound { break }
            searchMatches.append(found)
            lm.addTemporaryAttribute(.backgroundColor, value: Theme.findMatch, forCharacterRange: found)
            searchRange.location = NSMaxRange(found)
            searchRange.length = nsText.length - searchRange.location
        }

        if !searchMatches.isEmpty {
            currentMatchIndex = 0
            highlightActiveMatch()
        } else {
            findBar.updateCount(current: 0, total: 0)
        }
    }

    func stepMatch(delta: Int) {
        guard !searchMatches.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex + delta + searchMatches.count) % searchMatches.count
        highlightActiveMatch()
    }

    private func highlightActiveMatch() {
        guard let lm = textView.layoutManager, currentMatchIndex >= 0, currentMatchIndex < searchMatches.count else { return }
        for r in searchMatches {
            lm.addTemporaryAttribute(.backgroundColor, value: Theme.findMatch, forCharacterRange: r)
        }
        let active = searchMatches[currentMatchIndex]
        lm.addTemporaryAttribute(.backgroundColor, value: Theme.activeMatch, forCharacterRange: active)
        textView.scrollRangeToVisible(active)
        textView.setSelectedRange(active)
        findBar.updateCount(current: currentMatchIndex + 1, total: searchMatches.count)
    }

    private func replaceCurrent(with replacement: String) {
        guard currentMatchIndex >= 0, currentMatchIndex < searchMatches.count else { return }
        let range = searchMatches[currentMatchIndex]
        if textView.shouldChangeText(in: range, replacementString: replacement) {
            textView.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            performSearch(query: findBar.findField.stringValue, caseSensitive: findBar.isCaseSensitive)
        }
    }

    private func replaceAll(query: String, replacement: String, caseSensitive: Bool) {
        guard !query.isEmpty else { return }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        let updated = textView.string.replacingOccurrences(of: query, with: replacement, options: options)
        let full = NSRange(location: 0, length: (textView.string as NSString).length)
        if textView.shouldChangeText(in: full, replacementString: updated) {
            textView.replaceCharacters(in: full, with: updated)
            textView.didChangeText()
            performSearch(query: query, caseSensitive: caseSensitive)
        }
    }
}
