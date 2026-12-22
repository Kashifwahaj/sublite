import AppKit

final class EditorSettingsStore {
    static let shared = EditorSettingsStore()
    static let didChangeNotification = Notification.Name("SubLite.EditorSettingsDidChange")

    // Editing
    static let autoIndentKey = "SubLite.AutoIndentEnabled"
    static let multiLineTabIndentKey = "SubLite.MultiLineTabIndentEnabled"
    static let autoClosePairsKey = "SubLite.AutoClosePairsEnabled"
    static let indentWithSpacesKey = "SubLite.IndentWithSpacesEnabled"
    static let tabSizeKey = "SubLite.TabSize"
    static let highlightCurrentLineKey = "SubLite.HighlightCurrentLineEnabled"

    // Display & View
    static let showLineNumbersKey = "SubLite.ShowLineNumbers"
    static let wordWrapKey = "SubLite.WordWrapEnabled"
    static let bottomBarHiddenKey = "SubLite.BottomBarHidden"
    static let editorFontSizeKey = "SubLite.EditorFontSize"
    static let defaultEditorFontSize: CGFloat = 13

    // Files & Updates
    static let autoSaveKey = "SubLite.AutoSaveEnabled"
    static let trimTrailingWhitespaceKey = "SubLite.TrimTrailingWhitespaceOnSave"
    static let ensureFinalNewlineKey = "SubLite.EnsureFinalNewlineOnSave"
    static let autoUpdateCheckKey = "SubLite.AutoUpdateCheckEnabled"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func boolValue(forKey key: String, default defaultValue: Bool) -> Bool {
        if defaults.object(forKey: key) == nil { return defaultValue }
        return defaults.bool(forKey: key)
    }

    private func setBool(_ value: Bool, forKey key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    // MARK: - Editing

    var isAutoIndentEnabled: Bool {
        get { boolValue(forKey: Self.autoIndentKey, default: true) }
        set { setBool(newValue, forKey: Self.autoIndentKey) }
    }

    var isMultiLineTabIndentEnabled: Bool {
        get { boolValue(forKey: Self.multiLineTabIndentKey, default: true) }
        set { setBool(newValue, forKey: Self.multiLineTabIndentKey) }
    }

    var isAutoClosePairsEnabled: Bool {
        get { boolValue(forKey: Self.autoClosePairsKey, default: true) }
        set { setBool(newValue, forKey: Self.autoClosePairsKey) }
    }

    var isIndentWithSpacesEnabled: Bool {
        get { boolValue(forKey: Self.indentWithSpacesKey, default: false) }
        set { setBool(newValue, forKey: Self.indentWithSpacesKey) }
    }

    var tabSize: Int {
        get {
            let stored = defaults.integer(forKey: Self.tabSizeKey)
            return [2, 4, 8].contains(stored) ? stored : 4
        }
        set {
            let normalized = [2, 4, 8].contains(newValue) ? newValue : 4
            defaults.set(normalized, forKey: Self.tabSizeKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var indentUnit: String {
        isIndentWithSpacesEnabled ? String(repeating: " ", count: tabSize) : "\t"
    }

    var isHighlightCurrentLineEnabled: Bool {
        get { boolValue(forKey: Self.highlightCurrentLineKey, default: true) }
        set { setBool(newValue, forKey: Self.highlightCurrentLineKey) }
    }

    // MARK: - Display & View

    var isLineNumbersVisible: Bool {
        get { boolValue(forKey: Self.showLineNumbersKey, default: true) }
        set { setBool(newValue, forKey: Self.showLineNumbersKey) }
    }

    var isWordWrapEnabled: Bool {
        get { boolValue(forKey: Self.wordWrapKey, default: false) }
        set { setBool(newValue, forKey: Self.wordWrapKey) }
    }

    var isBottomBarVisible: Bool {
        get { !boolValue(forKey: Self.bottomBarHiddenKey, default: false) }
        set { setBool(!newValue, forKey: Self.bottomBarHiddenKey) }
    }

    var editorFontSize: CGFloat {
        get {
            let saved = defaults.double(forKey: Self.editorFontSizeKey)
            return saved > 0 ? min(36, max(9, CGFloat(saved))) : Self.defaultEditorFontSize
        }
        set {
            let clamped = min(36, max(9, newValue))
            defaults.set(Double(clamped), forKey: Self.editorFontSizeKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    // MARK: - Files & Updates

    var isAutoSaveEnabled: Bool {
        get { boolValue(forKey: Self.autoSaveKey, default: true) }
        set { setBool(newValue, forKey: Self.autoSaveKey) }
    }

    var isTrimTrailingWhitespaceOnSaveEnabled: Bool {
        get { boolValue(forKey: Self.trimTrailingWhitespaceKey, default: false) }
        set { setBool(newValue, forKey: Self.trimTrailingWhitespaceKey) }
    }

    var isEnsureFinalNewlineOnSaveEnabled: Bool {
        get { boolValue(forKey: Self.ensureFinalNewlineKey, default: false) }
        set { setBool(newValue, forKey: Self.ensureFinalNewlineKey) }
    }

    var isAutoUpdateCheckEnabled: Bool {
        get { boolValue(forKey: Self.autoUpdateCheckKey, default: true) }
        set { setBool(newValue, forKey: Self.autoUpdateCheckKey) }
    }

    func formattedTextForSave(_ text: String) -> String {
        var result = text
        if isTrimTrailingWhitespaceOnSaveEnabled {
            let lines = result.split(separator: "\n", omittingEmptySubsequences: false)
            result = lines.map { line -> String in
                let hasCR = line.hasSuffix("\r")
                var content = hasCR ? String(line.dropLast()) : String(line)
                while let last = content.last, last == " " || last == "\t" {
                    content.removeLast()
                }
                return hasCR ? content + "\r" : content
            }.joined(separator: "\n")
        }
        if isEnsureFinalNewlineOnSaveEnabled, !result.isEmpty, !result.hasSuffix("\n"), !result.hasSuffix("\r") {
            result.append("\n")
        }
        return result
    }

    func resetToDefaults() {
        defaults.set(true, forKey: Self.autoIndentKey)
        defaults.set(true, forKey: Self.multiLineTabIndentKey)
        defaults.set(true, forKey: Self.autoClosePairsKey)
        defaults.set(false, forKey: Self.indentWithSpacesKey)
        defaults.set(4, forKey: Self.tabSizeKey)
        defaults.set(true, forKey: Self.highlightCurrentLineKey)

        defaults.set(true, forKey: Self.showLineNumbersKey)
        defaults.set(false, forKey: Self.wordWrapKey)
        defaults.set(false, forKey: Self.bottomBarHiddenKey)
        defaults.set(Double(Self.defaultEditorFontSize), forKey: Self.editorFontSizeKey)

        defaults.set(true, forKey: Self.autoSaveKey)
        defaults.set(false, forKey: Self.trimTrailingWhitespaceKey)
        defaults.set(false, forKey: Self.ensureFinalNewlineKey)
        defaults.set(true, forKey: Self.autoUpdateCheckKey)

        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private enum SectionFilter: Int {
        case all = 0
        case editing = 1
        case display = 2
        case files = 3
    }

    private let store: EditorSettingsStore
    private let categorySegment = NSSegmentedControl(labels: ["All", "Editing", "Display", "Files"], trackingMode: .selectOne, target: nil, action: nil)

    private let editingSectionStack = NSStackView()
    private let displaySectionStack = NSStackView()
    private let filesSectionStack = NSStackView()

    // Editing controls
    private let autoIndentSwitch = NSSwitch()
    private let multiLineTabSwitch = NSSwitch()
    private let autoClosePairsSwitch = NSSwitch()
    private let highlightCurrentLineSwitch = NSSwitch()
    private let indentWithSpacesSwitch = NSSwitch()
    private let tabSizeControl = NSSegmentedControl(labels: ["2", "4", "8"], trackingMode: .selectOne, target: nil, action: nil)

    // Display controls
    private let lineNumbersSwitch = NSSwitch()
    private let wordWrapSwitch = NSSwitch()
    private let bottomBarSwitch = NSSwitch()
    private let fontSizeValueLabel = NSTextField(labelWithString: "13 pt")

    // Files & Updates controls
    private let autoSaveSwitch = NSSwitch()
    private let trimTrailingWhitespaceSwitch = NSSwitch()
    private let ensureFinalNewlineSwitch = NSSwitch()
    private let autoUpdateCheckSwitch = NSSwitch()

    private var observer: NSObjectProtocol?

    init(store: EditorSettingsStore = .shared) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.minSize = NSSize(width: 480, height: 400)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.sidebarBg
        window.center()

        super.init(window: window)
        setupUI()
        syncControls()

        observer = NotificationCenter.default.addObserver(
            forName: EditorSettingsStore.didChangeNotification,
            object: store,
            queue: .main
        ) { [weak self] _ in
            self?.syncControls()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func showSettings() {
        syncControls()
        if let window = window {
            if !window.isVisible {
                window.center()
            }
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let headerStack = NSStackView()
        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 10
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(headerStack)

        let titleLabel = NSTextField(labelWithString: "Settings")
        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = NSColor(white: 0.96, alpha: 1.0)

        let subtitleLabel = NSTextField(labelWithString: "Organize editing behavior, workspace display, and file saving preferences.")
        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.62, alpha: 1.0)

        categorySegment.segmentStyle = .rounded
        categorySegment.selectedSegment = 0
        categorySegment.target = self
        categorySegment.action = #selector(categoryChanged(_:))

        headerStack.addArrangedSubview(titleLabel)
        headerStack.addArrangedSubview(subtitleLabel)
        headerStack.addArrangedSubview(categorySegment)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scrollView)

        let documentView = NSView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        let sectionsContainer = NSStackView()
        sectionsContainer.orientation = .vertical
        sectionsContainer.alignment = .leading
        sectionsContainer.spacing = 18
        sectionsContainer.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(sectionsContainer)

        configureControls()

        let editingRows: [NSView] = [
            makeSwitchRow(
                title: "Auto-Indent & Bracket Return",
                subtitle: "Preserve indentation on new lines and place closing brackets on the next line when pressing Return inside {}, (), or [].",
                toggle: autoIndentSwitch
            ),
            makeSwitchRow(
                title: "Multi-Line Tab & Shift+Tab",
                subtitle: "Indent all selected lines with Tab and unindent lines with Shift+Tab.",
                toggle: multiLineTabSwitch
            ),
            makeSwitchRow(
                title: "Auto-Close Brackets & Quotes",
                subtitle: "Automatically insert matching (), [], {}, \"\", and '' in code files and delete empty pairs together.",
                toggle: autoClosePairsSwitch
            ),
            makeSwitchRow(
                title: "Highlight Current Line",
                subtitle: "Subtly highlight the active line where the cursor is positioned.",
                toggle: highlightCurrentLineSwitch
            ),
            makeSwitchRow(
                title: "Use Spaces for Tab",
                subtitle: "Insert spaces instead of tab characters when indenting.",
                toggle: indentWithSpacesSwitch
            ),
            makeControlRow(
                title: "Tab Size",
                subtitle: "Number of spaces used per indentation level when inserting or unindenting spaces.",
                control: tabSizeControl
            )
        ]
        buildSection(into: editingSectionStack, title: "Editing", rows: editingRows)

        let fontSizeControl = makeFontSizeStepper()
        let displayRows: [NSView] = [
            makeSwitchRow(
                title: "Show Line Numbers",
                subtitle: "Display the line number gutter beside the editor.",
                toggle: lineNumbersSwitch
            ),
            makeSwitchRow(
                title: "Word Wrap",
                subtitle: "Wrap long lines to fit within the editor width.",
                toggle: wordWrapSwitch
            ),
            makeSwitchRow(
                title: "Show Bottom Status Bar",
                subtitle: "Show file path, Git branch, cursor position, and quick workspace toggles at the bottom.",
                toggle: bottomBarSwitch
            ),
            makeControlRow(
                title: "Editor Font Size",
                subtitle: "Default monospaced font size for the code editor (9–36 pt).",
                control: fontSizeControl
            )
        ]
        buildSection(into: displaySectionStack, title: "Display & View", rows: displayRows)

        let filesRows: [NSView] = [
            makeSwitchRow(
                title: "Auto Save",
                subtitle: "Automatically save modified files shortly after you stop typing.",
                toggle: autoSaveSwitch
            ),
            makeSwitchRow(
                title: "Trim Trailing Whitespace on Save",
                subtitle: "Remove trailing spaces and tabs from the end of each line when saving.",
                toggle: trimTrailingWhitespaceSwitch
            ),
            makeSwitchRow(
                title: "Ensure Final Newline on Save",
                subtitle: "Ensure non-empty files end with a newline character when saved.",
                toggle: ensureFinalNewlineSwitch
            ),
            makeSwitchRow(
                title: "Check for Updates Automatically",
                subtitle: "Quietly check GitHub Releases for newer versions of SubLite on launch.",
                toggle: autoUpdateCheckSwitch
            )
        ]
        buildSection(into: filesSectionStack, title: "Files & Updates", rows: filesRows)

        for section in [editingSectionStack, displaySectionStack, filesSectionStack] {
            sectionsContainer.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: sectionsContainer.widthAnchor).isActive = true
        }

        let footerDivider = makeDivider()
        contentView.addSubview(footerDivider)

        let footerRow = NSStackView()
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.distribution = .gravityAreas
        footerRow.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(footerRow)

        let resetBtn = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetDefaultsClicked(_:)))
        resetBtn.bezelStyle = .rounded
        resetBtn.controlSize = .regular
        footerRow.addView(resetBtn, in: .trailing)

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            headerStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            headerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            scrollView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 14),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),

            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            sectionsContainer.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 4),
            sectionsContainer.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 20),
            sectionsContainer.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -20),
            sectionsContainer.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -16),

            footerDivider.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -12),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),

            footerRow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            footerRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            footerRow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }

    private func configureControls() {
        let switches: [(NSSwitch, Selector)] = [
            (autoIndentSwitch, #selector(autoIndentToggled(_:))),
            (multiLineTabSwitch, #selector(multiLineTabToggled(_:))),
            (autoClosePairsSwitch, #selector(autoClosePairsToggled(_:))),
            (highlightCurrentLineSwitch, #selector(highlightCurrentLineToggled(_:))),
            (indentWithSpacesSwitch, #selector(indentWithSpacesToggled(_:))),
            (lineNumbersSwitch, #selector(lineNumbersToggled(_:))),
            (wordWrapSwitch, #selector(wordWrapToggled(_:))),
            (bottomBarSwitch, #selector(bottomBarToggled(_:))),
            (autoSaveSwitch, #selector(autoSaveToggled(_:))),
            (trimTrailingWhitespaceSwitch, #selector(trimTrailingWhitespaceToggled(_:))),
            (ensureFinalNewlineSwitch, #selector(ensureFinalNewlineToggled(_:))),
            (autoUpdateCheckSwitch, #selector(autoUpdateCheckToggled(_:)))
        ]
        for (toggle, action) in switches {
            toggle.target = self
            toggle.action = action
            toggle.controlSize = .small
        }

        tabSizeControl.segmentStyle = .rounded
        tabSizeControl.controlSize = .small
        tabSizeControl.target = self
        tabSizeControl.action = #selector(tabSizeChanged(_:))
    }

    private func buildSection(into sectionStack: NSStackView, title: String, rows: [NSView]) {
        sectionStack.orientation = .vertical
        sectionStack.alignment = .leading
        sectionStack.spacing = 8
        sectionStack.translatesAutoresizingMaskIntoConstraints = false

        let headerLabel = NSTextField(labelWithString: title)
        headerLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        headerLabel.textColor = NSColor(white: 0.88, alpha: 1.0)
        sectionStack.addArrangedSubview(headerLabel)

        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.background.cgColor
        card.layer?.cornerRadius = 8
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 11
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cardStack)

        for (index, row) in rows.enumerated() {
            if index > 0 {
                let divider = makeDivider()
                cardStack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: cardStack.widthAnchor).isActive = true
                divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
            }
            cardStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: cardStack.widthAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14)
        ])

        sectionStack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: sectionStack.widthAnchor).isActive = true
    }

    private func makeDivider() -> NSView {
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.07).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        return divider
    }

    private func makeSwitchRow(title: String, subtitle: String, toggle: NSSwitch) -> NSView {
        makeControlRow(title: title, subtitle: subtitle, control: toggle)
    }

    private func makeControlRow(title: String, subtitle: String, control: NSView) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = NSColor(white: 0.94, alpha: 1.0)

        let subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.62, alpha: 1.0)
        subtitleLabel.maximumNumberOfLines = 3

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)

        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)

        row.addArrangedSubview(textStack)
        row.addArrangedSubview(control)
        return row
    }

    private func makeFontSizeStepper() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6

        let minusBtn = NSButton(title: "−", target: self, action: #selector(decreaseFontSizeClicked(_:)))
        minusBtn.bezelStyle = .rounded
        minusBtn.controlSize = .small

        fontSizeValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        fontSizeValueLabel.textColor = NSColor(white: 0.90, alpha: 1.0)
        fontSizeValueLabel.alignment = .center
        fontSizeValueLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 42).isActive = true

        let plusBtn = NSButton(title: "+", target: self, action: #selector(increaseFontSizeClicked(_:)))
        plusBtn.bezelStyle = .rounded
        plusBtn.controlSize = .small

        stack.addArrangedSubview(minusBtn)
        stack.addArrangedSubview(fontSizeValueLabel)
        stack.addArrangedSubview(plusBtn)
        return stack
    }

    private func syncControls() {
        autoIndentSwitch.state = store.isAutoIndentEnabled ? .on : .off
        multiLineTabSwitch.state = store.isMultiLineTabIndentEnabled ? .on : .off
        autoClosePairsSwitch.state = store.isAutoClosePairsEnabled ? .on : .off
        highlightCurrentLineSwitch.state = store.isHighlightCurrentLineEnabled ? .on : .off
        indentWithSpacesSwitch.state = store.isIndentWithSpacesEnabled ? .on : .off

        switch store.tabSize {
        case 2: tabSizeControl.selectedSegment = 0
        case 8: tabSizeControl.selectedSegment = 2
        default: tabSizeControl.selectedSegment = 1
        }

        lineNumbersSwitch.state = store.isLineNumbersVisible ? .on : .off
        wordWrapSwitch.state = store.isWordWrapEnabled ? .on : .off
        bottomBarSwitch.state = store.isBottomBarVisible ? .on : .off
        fontSizeValueLabel.stringValue = "\(Int(store.editorFontSize)) pt"

        autoSaveSwitch.state = store.isAutoSaveEnabled ? .on : .off
        trimTrailingWhitespaceSwitch.state = store.isTrimTrailingWhitespaceOnSaveEnabled ? .on : .off
        ensureFinalNewlineSwitch.state = store.isEnsureFinalNewlineOnSaveEnabled ? .on : .off
        autoUpdateCheckSwitch.state = store.isAutoUpdateCheckEnabled ? .on : .off
    }

    @objc private func categoryChanged(_ sender: NSSegmentedControl) {
        let filter = SectionFilter(rawValue: sender.selectedSegment) ?? .all
        editingSectionStack.isHidden = !(filter == .all || filter == .editing)
        displaySectionStack.isHidden = !(filter == .all || filter == .display)
        filesSectionStack.isHidden = !(filter == .all || filter == .files)
    }

    @objc private func autoIndentToggled(_ sender: NSSwitch) {
        store.isAutoIndentEnabled = (sender.state == .on)
    }

    @objc private func multiLineTabToggled(_ sender: NSSwitch) {
        store.isMultiLineTabIndentEnabled = (sender.state == .on)
    }

    @objc private func autoClosePairsToggled(_ sender: NSSwitch) {
        store.isAutoClosePairsEnabled = (sender.state == .on)
    }

    @objc private func highlightCurrentLineToggled(_ sender: NSSwitch) {
        store.isHighlightCurrentLineEnabled = (sender.state == .on)
    }

    @objc private func indentWithSpacesToggled(_ sender: NSSwitch) {
        store.isIndentWithSpacesEnabled = (sender.state == .on)
    }

    @objc private func tabSizeChanged(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0: store.tabSize = 2
        case 2: store.tabSize = 8
        default: store.tabSize = 4
        }
    }

    @objc private func lineNumbersToggled(_ sender: NSSwitch) {
        store.isLineNumbersVisible = (sender.state == .on)
    }

    @objc private func wordWrapToggled(_ sender: NSSwitch) {
        store.isWordWrapEnabled = (sender.state == .on)
    }

    @objc private func bottomBarToggled(_ sender: NSSwitch) {
        store.isBottomBarVisible = (sender.state == .on)
    }

    @objc private func decreaseFontSizeClicked(_ sender: NSButton) {
        store.editorFontSize -= 1
    }

    @objc private func increaseFontSizeClicked(_ sender: NSButton) {
        store.editorFontSize += 1
    }

    @objc private func autoSaveToggled(_ sender: NSSwitch) {
        store.isAutoSaveEnabled = (sender.state == .on)
    }

    @objc private func trimTrailingWhitespaceToggled(_ sender: NSSwitch) {
        store.isTrimTrailingWhitespaceOnSaveEnabled = (sender.state == .on)
    }

    @objc private func ensureFinalNewlineToggled(_ sender: NSSwitch) {
        store.isEnsureFinalNewlineOnSaveEnabled = (sender.state == .on)
    }

    @objc private func autoUpdateCheckToggled(_ sender: NSSwitch) {
        store.isAutoUpdateCheckEnabled = (sender.state == .on)
    }

    @objc private func resetDefaultsClicked(_ sender: NSButton) {
        store.resetToDefaults()
    }
}
