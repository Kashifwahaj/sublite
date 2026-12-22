import AppKit

final class EditorSettingsStore {
    static let shared = EditorSettingsStore()
    static let didChangeNotification = Notification.Name("SubLite.EditorSettingsDidChange")

    static let autoIndentKey = "SubLite.AutoIndentEnabled"
    static let multiLineTabIndentKey = "SubLite.MultiLineTabIndentEnabled"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isAutoIndentEnabled: Bool {
        get {
            if defaults.object(forKey: Self.autoIndentKey) == nil { return true }
            return defaults.bool(forKey: Self.autoIndentKey)
        }
        set {
            defaults.set(newValue, forKey: Self.autoIndentKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var isMultiLineTabIndentEnabled: Bool {
        get {
            if defaults.object(forKey: Self.multiLineTabIndentKey) == nil { return true }
            return defaults.bool(forKey: Self.multiLineTabIndentKey)
        }
        set {
            defaults.set(newValue, forKey: Self.multiLineTabIndentKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    func resetToDefaults() {
        defaults.set(true, forKey: Self.autoIndentKey)
        defaults.set(true, forKey: Self.multiLineTabIndentKey)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private let store: EditorSettingsStore
    private let autoIndentSwitch = NSSwitch()
    private let multiLineTabSwitch = NSSwitch()
    private var observer: NSObjectProtocol?

    init(store: EditorSettingsStore = .shared) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 270),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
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

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 14
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rootStack)

        let headerLabel = NSTextField(labelWithString: "Editor")
        headerLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        headerLabel.textColor = NSColor(white: 0.90, alpha: 1.0)
        rootStack.addArrangedSubview(headerLabel)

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
        cardStack.spacing = 12
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cardStack)

        autoIndentSwitch.target = self
        autoIndentSwitch.action = #selector(autoIndentToggled(_:))
        autoIndentSwitch.controlSize = .small

        multiLineTabSwitch.target = self
        multiLineTabSwitch.action = #selector(multiLineTabToggled(_:))
        multiLineTabSwitch.controlSize = .small

        let row1 = makeSettingRow(
            title: "Auto-Indent & Bracket Return",
            subtitle: "Auto-indent new lines in code files and place closing brackets on the next line when pressing Return inside {}, (), or [].",
            toggle: autoIndentSwitch
        )

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.07).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        let row2 = makeSettingRow(
            title: "Multi-Line Tab & Shift+Tab",
            subtitle: "Indent all selected lines with Tab and unindent lines with Shift+Tab.",
            toggle: multiLineTabSwitch
        )

        cardStack.addArrangedSubview(row1)
        cardStack.addArrangedSubview(divider)
        cardStack.addArrangedSubview(row2)

        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            row1.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            row2.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1)
        ])

        rootStack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        let footerRow = NSStackView()
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.distribution = .gravityAreas
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        let resetBtn = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetDefaultsClicked(_:)))
        resetBtn.bezelStyle = .rounded
        resetBtn.controlSize = .regular
        footerRow.addView(resetBtn, in: .trailing)
        rootStack.addArrangedSubview(footerRow)
        footerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            rootStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -18)
        ])
    }

    private func makeSettingRow(title: String, subtitle: String, toggle: NSSwitch) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 3

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = NSColor(white: 0.94, alpha: 1.0)

        let subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.62, alpha: 1.0)
        subtitleLabel.maximumNumberOfLines = 3

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)

        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)

        row.addArrangedSubview(textStack)
        row.addArrangedSubview(toggle)
        return row
    }

    private func syncControls() {
        autoIndentSwitch.state = store.isAutoIndentEnabled ? .on : .off
        multiLineTabSwitch.state = store.isMultiLineTabIndentEnabled ? .on : .off
    }

    @objc private func autoIndentToggled(_ sender: NSSwitch) {
        store.isAutoIndentEnabled = (sender.state == .on)
    }

    @objc private func multiLineTabToggled(_ sender: NSSwitch) {
        store.isMultiLineTabIndentEnabled = (sender.state == .on)
    }

    @objc private func resetDefaultsClicked(_ sender: NSButton) {
        store.resetToDefaults()
    }
}
