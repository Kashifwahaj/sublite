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
    }

    // Bottom status bar controls
    private let pathLabel = NSTextField(labelWithString: "Untitled")
    private let cursorLabel = NSTextField(labelWithString: "Ln 1, Col 1")
    private let langPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let encodingLabel = NSTextField(labelWithString: "|  UTF-8")
    private let previewBtn = NSButton(title: "Preview", target: nil, action: nil)
    private let terminalBtn = NSButton(title: "Terminal", target: nil, action: nil)
    private let editorBtn = NSButton(title: "Editor", target: nil, action: nil)
    private let editorCloseBtn = NSButton(title: "×", target: nil, action: nil)
    private let terminalDockBtn = NSButton(title: "Term: Bottom", target: nil, action: nil)
    private let sidebarSideBtn = NSButton(title: "Sidebar: Left", target: nil, action: nil)
    private let openInBrowserBtn = NSButton(title: "  Open in Browser  ", target: nil, action: nil)
    private var isSidebarOnRight = false
    private var terminalDockPosition: TerminalDockPosition = .bottom

    private var currentFileURL: URL?
    private var currentFolderURL: URL?
    private var currentLanguage: CodeLanguage = .plainText
    private var isDirty = false
    private var fontSize: CGFloat = 13
    private var editorFont: NSFont {
        NSFont(name: "SF Mono", size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    private var highlightWorkItem: DispatchWorkItem?
    private var searchMatches: [NSRange] = []
    private var currentMatchIndex = -1
    private var findBarHeightConstraint: NSLayoutConstraint!

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "SubLite"
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = Theme.background
        win.minSize = NSSize(width: 600, height: 400)
        win.center()
        super.init(window: win)
        setupUI()
        wireFindBar()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func setupUI() {
        guard let window = window else { return }
        let root = DropContainerView(frame: window.contentView!.bounds)
        root.onDropURLs = { [weak self] urls in self?.handleIncomingURLs(urls) }
        window.contentView = root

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

        // Right pane (Gutter + Editor + Find Bar)
        let rightPane = NSView()
        editorScrollView.translatesAutoresizingMaskIntoConstraints = false
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findBar.isHidden = true
        rightPane.addSubview(lineNumberView)
        rightPane.addSubview(editorScrollView)
        rightPane.addSubview(findBar)

        openInBrowserBtn.isBordered = false
        openInBrowserBtn.wantsLayer = true
        openInBrowserBtn.layer?.backgroundColor = Theme.statusBg.withAlphaComponent(0.92).cgColor
        openInBrowserBtn.layer?.cornerRadius = 6
        openInBrowserBtn.layer?.borderWidth = 1
        openInBrowserBtn.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        openInBrowserBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        openInBrowserBtn.contentTintColor = NSColor(white: 0.92, alpha: 1.0)
        openInBrowserBtn.target = self
        openInBrowserBtn.action = #selector(openInBrowserButtonClicked)
        openInBrowserBtn.translatesAutoresizingMaskIntoConstraints = false
        openInBrowserBtn.isHidden = true
        rightPane.addSubview(openInBrowserBtn)

        editorCloseBtn.isBordered = false
        editorCloseBtn.wantsLayer = true
        editorCloseBtn.layer?.backgroundColor = Theme.statusBg.withAlphaComponent(0.92).cgColor
        editorCloseBtn.layer?.cornerRadius = 4
        editorCloseBtn.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        editorCloseBtn.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
        editorCloseBtn.toolTip = "Close Editor"
        editorCloseBtn.target = self
        editorCloseBtn.action = #selector(editorButtonClicked)
        editorCloseBtn.translatesAutoresizingMaskIntoConstraints = false
        rightPane.addSubview(editorCloseBtn)

        findBarHeightConstraint = findBar.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            editorCloseBtn.topAnchor.constraint(equalTo: rightPane.topAnchor, constant: 6),
            editorCloseBtn.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -14),
            editorCloseBtn.widthAnchor.constraint(equalToConstant: 22),
            editorCloseBtn.heightAnchor.constraint(equalToConstant: 22),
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

            openInBrowserBtn.topAnchor.constraint(equalTo: rightPane.topAnchor, constant: 10),
            openInBrowserBtn.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -14),
            openInBrowserBtn.heightAnchor.constraint(equalToConstant: 24)
        ])

        // Editor + Markdown Preview split
        markdownPreviewView.isHidden = true
        editorPreviewSplitView.isVertical = true
        editorPreviewSplitView.dividerStyle = .thin
        editorPreviewSplitView.delegate = self
        editorPreviewSplitView.addArrangedSubview(rightPane)
        editorPreviewSplitView.addArrangedSubview(markdownPreviewView)
        editorPreviewSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        editorPreviewSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        // Right split: Editor/Preview Area + Integrated Terminal (Bottom, Right, or Left)
        terminalView.onClose = { [weak self] in self?.toggleTerminal() }
        terminalView.onToggleDock = { [weak self] in self?.toggleTerminalDock() }
        terminalView.isHidden = true

        rightSplitView.isVertical = false
        rightSplitView.dividerStyle = .thin
        rightSplitView.delegate = self
        rightSplitView.addArrangedSubview(editorPreviewSplitView)
        rightSplitView.addArrangedSubview(terminalView)
        rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        // Sidebar + SplitView
        fileTree.onSelectFile = { [weak self] url in self?.openFile(url) }
        fileTree.onOpenFolderRequested = { [weak self] in self?.openFolderDialog() }
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addArrangedSubview(fileTree.containerView)
        splitView.addArrangedSubview(rightSplitView)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.setPosition(220, ofDividerAt: 0)

        // Bottom Status Bar
        let statusBar = NSView()
        statusBar.wantsLayer = true
        statusBar.layer?.backgroundColor = Theme.statusBg.cgColor
        statusBar.translatesAutoresizingMaskIntoConstraints = false

        for lbl in [pathLabel, cursorLabel, encodingLabel] {
            lbl.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            lbl.textColor = NSColor(white: 0.78, alpha: 1.0)
            lbl.translatesAutoresizingMaskIntoConstraints = false
            statusBar.addSubview(lbl)
        }
        pathLabel.lineBreakMode = .byTruncatingHead

        for btn in [previewBtn, sidebarSideBtn, editorBtn, terminalBtn, terminalDockBtn] {
            btn.isBordered = false
            btn.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            btn.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
            btn.target = self
            btn.translatesAutoresizingMaskIntoConstraints = false
            statusBar.addSubview(btn)
        }
        previewBtn.action = #selector(previewButtonClicked)
        sidebarSideBtn.action = #selector(sidebarSideButtonClicked)
        editorBtn.action = #selector(editorButtonClicked)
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

        NSLayoutConstraint.activate([
            pathLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            pathLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: previewBtn.leadingAnchor, constant: -12),

            encodingLabel.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -12),
            encodingLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            langPopup.trailingAnchor.constraint(equalTo: encodingLabel.leadingAnchor, constant: -4),
            langPopup.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            cursorLabel.trailingAnchor.constraint(equalTo: langPopup.leadingAnchor, constant: -16),
            cursorLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            terminalDockBtn.trailingAnchor.constraint(equalTo: cursorLabel.leadingAnchor, constant: -12),
            terminalDockBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            terminalBtn.trailingAnchor.constraint(equalTo: terminalDockBtn.leadingAnchor, constant: -10),
            terminalBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            editorBtn.trailingAnchor.constraint(equalTo: terminalBtn.leadingAnchor, constant: -10),
            editorBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            sidebarSideBtn.trailingAnchor.constraint(equalTo: editorBtn.leadingAnchor, constant: -12),
            sidebarSideBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            previewBtn.trailingAnchor.constraint(equalTo: sidebarSideBtn.leadingAnchor, constant: -12),
            previewBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
        ])

        root.addSubview(splitView)
        root.addSubview(statusBar)

        NSLayoutConstraint.activate([
            splitView.topAnchor.constraint(equalTo: root.topAnchor),
            splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 24)
        ])

        // Collapse sidebar initially until a folder is opened
        fileTree.containerView.isHidden = true
    }

    // MARK: - File & Folder Operations
    func handleIncomingURLs(_ urls: [URL]) {
        for url in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    openFolder(url)
                } else {
                    openFile(url)
                }
            }
        }
    }

    func newFile() {
        currentFileURL = nil
        currentLanguage = .plainText
        isDirty = false
        textView.string = ""
        lineNumberView.invalidateLineCache()
        updateChrome()
    }

    func openFile(_ url: URL) {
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
            textView.string = content
            lineNumberView.invalidateLineCache()
            applyHighlighting()
            if let tc = textView.textContainer {
                textView.layoutManager?.ensureLayout(for: tc)
            }
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            textView.scrollToBeginningOfDocument(nil)
            textView.needsDisplay = true
            updateChrome()
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    func openFolder(_ url: URL) {
        currentFolderURL = url
        fileTree.containerView.isHidden = false
        fileTree.loadFolder(url)
        splitView.setPosition(220, ofDividerAt: 0)
        if !terminalView.isHidden {
            terminalView.setWorkingDirectory(url)
        }
    }

    @objc private func openFolderDialog() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            openFolder(url)
        }
    }

    func toggleSidebar() {
        fileTree.containerView.isHidden.toggle()
        if !fileTree.containerView.isHidden {
            positionSidebar()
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
        markdownPreviewView.isHidden.toggle()
        previewBtn.contentTintColor = markdownPreviewView.isHidden
            ? NSColor(white: 0.78, alpha: 1.0)
            : NSColor(hex: 0x61AFEF)
        if !markdownPreviewView.isHidden {
            updateMarkdownPreview()
            editorPreviewSplitView.adjustSubviews()
            let total = editorPreviewSplitView.bounds.width
            if total > 0 {
                editorPreviewSplitView.setPosition(floor(total * 0.5), ofDividerAt: 0)
            }
        }
    }

    private func updateMarkdownPreview() {
        guard !markdownPreviewView.isHidden else { return }
        markdownPreviewView.update(
            markdown: textView.string,
            baseURL: currentFileURL?.deletingLastPathComponent()
        )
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
            rightSplitView.adjustSubviews()
            terminalView.focusTerminal()
        } else {
            rightSplitView.adjustSubviews()
            if !terminalView.isHidden {
                positionTerminalHalf()
            }
            window?.makeFirstResponder(textView)
        }
    }

    @objc private func terminalButtonClicked() {
        toggleTerminal()
    }

    @objc private func terminalDockButtonClicked() {
        toggleTerminalDock()
    }

    func toggleTerminal() {
        terminalView.isHidden.toggle()
        if !terminalView.isHidden {
            if !editorPreviewSplitView.isHidden {
                positionTerminalHalf()
            } else {
                rightSplitView.adjustSubviews()
            }
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
            terminalView.focusTerminal()
        } else {
            if editorPreviewSplitView.isHidden {
                editorPreviewSplitView.isHidden = false
                rightSplitView.adjustSubviews()
            }
            window?.makeFirstResponder(textView)
        }
    }

    func toggleTerminalDock() {
        switch terminalDockPosition {
        case .bottom: terminalDockPosition = .right
        case .right: terminalDockPosition = .left
        case .left: terminalDockPosition = .bottom
        }

        let isVertical = terminalDockPosition != .bottom
        rightSplitView.isVertical = isVertical

        let firstView: NSView = (terminalDockPosition == .left) ? terminalView : editorPreviewSplitView
        let secondView: NSView = (terminalDockPosition == .left) ? editorPreviewSplitView : terminalView
        if rightSplitView.arrangedSubviews.first !== firstView {
            rightSplitView.removeArrangedSubview(firstView)
            rightSplitView.removeArrangedSubview(secondView)
            rightSplitView.addArrangedSubview(firstView)
            rightSplitView.addArrangedSubview(secondView)
        }

        terminalView.updateDockTitle(isDockedRight: isVertical)
        terminalDockBtn.title = "Term: \(terminalDockPosition.rawValue)"
        if !terminalView.isHidden {
            positionTerminalHalf()
            terminalView.focusTerminal()
        }
    }

    private func positionTerminalHalf() {
        rightSplitView.adjustSubviews()
        let total = rightSplitView.isVertical ? rightSplitView.bounds.width : rightSplitView.bounds.height
        if total > 0 {
            rightSplitView.setPosition(floor(total * 0.5), ofDividerAt: 0)
        }
    }

    // MARK: - NSSplitViewDelegate
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === self.splitView {
            return isSidebarOnRight ? 240 : 140
        }
        return rightSplitView.isVertical ? 200 : 100
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === self.splitView {
            return isSidebarOnRight
                ? max(240, splitView.bounds.width - 140)
                : max(160, splitView.bounds.width - 240)
        }
        let total = rightSplitView.isVertical ? rightSplitView.bounds.width : rightSplitView.bounds.height
        let minSecond: CGFloat = rightSplitView.isVertical ? 200 : 100
        return max(minSecond, total - minSecond)
    }

    func zoomIn() {
        setFontSize(fontSize + 1)
    }

    func zoomOut() {
        setFontSize(fontSize - 1)
    }

    func resetZoom() {
        setFontSize(13)
    }

    private func setFontSize(_ newSize: CGFloat) {
        let clamped = min(36, max(9, newSize))
        guard clamped != fontSize else { return }
        fontSize = clamped
        let font = editorFont
        textView.font = font
        applyHighlighting()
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
            applyHighlighting()
        }
    }

    // MARK: - Syntax Highlighting & Status
    func textDidChange(_ notification: Notification) {
        isDirty = true
        updateChrome()
        scheduleHighlighting()
        if !findBar.isHidden {
            performSearch(query: findBar.findField.stringValue, caseSensitive: findBar.isCaseSensitive)
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        updateCursorPosition()
    }

    private func scheduleHighlighting() {
        highlightWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.applyHighlighting() }
        highlightWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        guard let title = sender.selectedItem?.title,
              let lang = CodeLanguage(rawValue: title) else { return }
        currentLanguage = lang
        applyHighlighting()
    }

    private func applyHighlighting() {
        guard let storage = textView.textStorage else { return }
        let length = storage.length
        if length > 100_000,
           let lm = textView.layoutManager,
           let tc = textView.textContainer {
            let visibleRect = editorScrollView.contentView.bounds
            let glyphRange = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
            let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let start = max(0, charRange.location - 2000)
            let end = min(length, NSMaxRange(charRange) + 2000)
            SyntaxHighlighter.highlight(
                textStorage: storage,
                language: currentLanguage,
                font: editorFont,
                range: NSRange(location: start, length: end - start)
            )
        } else {
            SyntaxHighlighter.highlight(textStorage: storage, language: currentLanguage, font: editorFont)
        }
    }

    @objc private func openInBrowserButtonClicked() {
        guard let url = currentFileURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func updateChrome() {
        let name = currentFileURL?.lastPathComponent ?? "Untitled"
        let dot = isDirty ? " ●" : ""
        window?.title = "\(name)\(dot) — SubLite"
        pathLabel.stringValue = (currentFileURL?.path ?? "Untitled") + dot
        langPopup.selectItem(withTitle: currentLanguage.rawValue)
        let ext = currentFileURL?.pathExtension.lowercased()
        let isHTMLFile = (ext == "html" || ext == "htm")
        openInBrowserBtn.isHidden = !(isHTMLFile && currentFileURL != nil)
        updateCursorPosition()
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
