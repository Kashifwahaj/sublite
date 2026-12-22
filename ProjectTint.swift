import AppKit

/// Per-project translucent tint configuration applied to the top titlebar and sidebar.
struct ProjectTint: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var intensity: Double

    static let defaultIntensity: Double = 0.16
    static let minIntensity: Double = 0.04
    static let maxIntensity: Double = 0.35

    init(red: Double, green: Double, blue: Double, intensity: Double = defaultIntensity) {
        self.red = min(1.0, max(0.0, red))
        self.green = min(1.0, max(0.0, green))
        self.blue = min(1.0, max(0.0, blue))
        self.intensity = min(Self.maxIntensity, max(Self.minIntensity, intensity))
    }

    init?(color: NSColor, intensity: Double = defaultIntensity) {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        self.init(
            red: Double(srgb.redComponent),
            green: Double(srgb.greenComponent),
            blue: Double(srgb.blueComponent),
            intensity: intensity
        )
    }

    var baseColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1.0)
    }

    var blendedColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: intensity)
    }

    func matchesColor(_ other: ProjectTint, tolerance: Double = 0.02) -> Bool {
        abs(red - other.red) < tolerance &&
        abs(green - other.green) < tolerance &&
        abs(blue - other.blue) < tolerance
    }
}

struct ProjectTintPreset {
    let name: String
    let hex: UInt32

    var color: NSColor { NSColor(hex: hex) }
    var tint: ProjectTint { ProjectTint(color: color) ?? ProjectTint(red: 0.3, green: 0.6, blue: 0.94) }

    static let all: [ProjectTintPreset] = [
        ProjectTintPreset(name: "Ocean Blue", hex: 0x4C9AFF),
        ProjectTintPreset(name: "Teal",       hex: 0x56B6C2),
        ProjectTintPreset(name: "Emerald",    hex: 0x4EC98B),
        ProjectTintPreset(name: "Amber",      hex: 0xE5C07B),
        ProjectTintPreset(name: "Coral",      hex: 0xE07A5F),
        ProjectTintPreset(name: "Rose",       hex: 0xE06C75),
        ProjectTintPreset(name: "Violet",     hex: 0xB975E6),
        ProjectTintPreset(name: "Indigo",     hex: 0x7C7FFF)
    ]
}

/// Persists per-project top bar and sidebar tint colors in UserDefaults.
final class ProjectTintStore {
    static let shared = ProjectTintStore()
    static let didChangeNotification = Notification.Name("SubLite.ProjectTintDidChange")

    private let defaultsKey = "SubLite.ProjectTints"
    private let defaults: UserDefaults
    private let notificationCenter: NotificationCenter

    init(defaults: UserDefaults = .standard, notificationCenter: NotificationCenter = .default) {
        self.defaults = defaults
        self.notificationCenter = notificationCenter
    }

    func tint(for folderURL: URL?) -> ProjectTint? {
        guard let path = folderURL?.standardizedFileURL.path else { return nil }
        return loadAll()[path]
    }

    func setTint(_ tint: ProjectTint?, for folderURL: URL) {
        let path = folderURL.standardizedFileURL.path
        var map = loadAll()
        if let tint = tint {
            map[path] = tint
        } else {
            map.removeValue(forKey: path)
        }
        saveAll(map)
        notificationCenter.post(
            name: Self.didChangeNotification,
            object: nil,
            userInfo: ["path": path]
        )
    }

    func clearTint(for folderURL: URL) {
        setTint(nil, for: folderURL)
    }

    private func loadAll() -> [String: ProjectTint] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: ProjectTint].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveAll(_ map: [String: ProjectTint]) {
        if map.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: defaultsKey)
        }
    }
}

/// Coordinates NSColorPanel updates safely without retaining closed windows or popovers.
final class ProjectTintColorPanelCoordinator: NSObject {
    static let shared = ProjectTintColorPanelCoordinator()

    private weak var activeOwner: AnyObject?
    private var onColorSelected: ((NSColor) -> Void)?

    func open(initialColor: NSColor, owner: AnyObject, onColorSelected: @escaping (NSColor) -> Void) {
        self.activeOwner = owner
        self.onColorSelected = onColorSelected
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = initialColor
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.orderFront(nil)
    }

    func detach(owner: AnyObject) {
        if activeOwner === owner {
            activeOwner = nil
            onColorSelected = nil
        }
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        guard activeOwner != nil else { return }
        onColorSelected?(sender.color)
    }
}

/// Non-interactive circular color indicator dot.
final class TintIndicatorDotView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Circular color swatch button for preset tint colors.
private final class TintSwatchButton: NSButton {
    let swatchColor: NSColor
    var isSwatchSelected = false {
        didSet { updateBorder() }
    }

    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { updateBorder() }
    }

    init(color: NSColor, tooltip: String, target: AnyObject?, action: Selector?) {
        self.swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        self.title = ""
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.toolTip = tooltip
        self.target = target
        self.action = action
        self.wantsLayer = true
        self.layer?.cornerRadius = 11
        self.layer?.backgroundColor = color.cgColor
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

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

    private func updateBorder() {
        if isSwatchSelected {
            layer?.borderWidth = 2.0
            layer?.borderColor = NSColor.white.cgColor
        } else if isHovered {
            layer?.borderWidth = 1.5
            layer?.borderColor = NSColor(white: 1.0, alpha: 0.7).cgColor
        } else {
            layer?.borderWidth = 1.0
            layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        }
    }
}

/// Popover for configuring the current project's translucent top bar and sidebar tint.
final class ProjectTintPopoverController: NSViewController {
    private let folderURL: URL
    private weak var colorPanelOwner: AnyObject?

    private let resetBtn = HandCursorButton(title: "Reset", target: nil, action: nil)
    private let intensityValueLabel = NSTextField(labelWithString: "16%")
    private let intensitySlider = NSSlider()
    private let customColorBtn = HandCursorButton(title: "Custom Color…", target: nil, action: nil)
    private let customColorDot = NSView()
    private var swatchButtons: [(preset: ProjectTintPreset, button: TintSwatchButton)] = []
    private var observer: NSObjectProtocol?

    init(folderURL: URL, colorPanelOwner: AnyObject) {
        self.folderURL = folderURL
        self.colorPanelOwner = colorPanelOwner
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit {
        if let observer = observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 264, height: 186))
        self.view = root
        setupUI(in: root)
        root.layoutSubtreeIfNeeded()
        preferredContentSize = NSSize(width: 264, height: root.fittingSize.height)
        refreshState()

        observer = NotificationCenter.default.addObserver(
            forName: ProjectTintStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self else { return }
            if let path = note.userInfo?["path"] as? String,
               path != self.folderURL.standardizedFileURL.path {
                return
            }
            self.refreshState()
        }
    }

    private func setupUI(in root: NSView) {
        let titleLabel = NSTextField(labelWithString: "Project Tint")
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let projectLabel = NSTextField(labelWithString: folderURL.lastPathComponent)
        projectLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        projectLabel.textColor = .secondaryLabelColor
        projectLabel.lineBreakMode = .byTruncatingTail
        projectLabel.translatesAutoresizingMaskIntoConstraints = false

        resetBtn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 22)
        resetBtn.target = self
        resetBtn.action = #selector(resetClicked)
        resetBtn.translatesAutoresizingMaskIntoConstraints = false

        let colorHeader = NSTextField(labelWithString: "TINT COLOR")
        colorHeader.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        colorHeader.textColor = .secondaryLabelColor
        colorHeader.translatesAutoresizingMaskIntoConstraints = false

        let swatchStack = NSStackView()
        swatchStack.orientation = .horizontal
        swatchStack.spacing = 8
        swatchStack.alignment = .centerY
        swatchStack.translatesAutoresizingMaskIntoConstraints = false

        for (index, preset) in ProjectTintPreset.all.enumerated() {
            let btn = TintSwatchButton(
                color: preset.color,
                tooltip: preset.name,
                target: self,
                action: #selector(presetClicked(_:))
            )
            btn.tag = index
            btn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 22),
                btn.heightAnchor.constraint(equalToConstant: 22)
            ])
            swatchStack.addArrangedSubview(btn)
            swatchButtons.append((preset, btn))
        }

        let blendHeader = NSTextField(labelWithString: "TRANSLUCENT BLEND")
        blendHeader.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        blendHeader.textColor = .secondaryLabelColor
        blendHeader.translatesAutoresizingMaskIntoConstraints = false

        intensityValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        intensityValueLabel.textColor = .secondaryLabelColor
        intensityValueLabel.alignment = .right
        intensityValueLabel.translatesAutoresizingMaskIntoConstraints = false

        intensitySlider.minValue = ProjectTint.minIntensity * 100.0
        intensitySlider.maxValue = ProjectTint.maxIntensity * 100.0
        intensitySlider.isContinuous = true
        intensitySlider.controlSize = .small
        intensitySlider.target = self
        intensitySlider.action = #selector(intensityChanged(_:))
        intensitySlider.translatesAutoresizingMaskIntoConstraints = false

        customColorDot.wantsLayer = true
        customColorDot.layer?.cornerRadius = 6
        customColorDot.layer?.borderWidth = 1
        customColorDot.layer?.borderColor = NSColor(white: 1.0, alpha: 0.25).cgColor
        customColorDot.translatesAutoresizingMaskIntoConstraints = false

        customColorBtn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 11.5, fixedHeight: 26)
        customColorBtn.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Custom Color")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        customColorBtn.imagePosition = .imageLeading
        customColorBtn.target = self
        customColorBtn.action = #selector(customColorClicked)
        customColorBtn.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(titleLabel)
        root.addSubview(projectLabel)
        root.addSubview(resetBtn)
        root.addSubview(colorHeader)
        root.addSubview(swatchStack)
        root.addSubview(blendHeader)
        root.addSubview(intensityValueLabel)
        root.addSubview(intensitySlider)
        root.addSubview(customColorBtn)
        root.addSubview(customColorDot)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 264),

            titleLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: resetBtn.leadingAnchor, constant: -8),

            projectLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            projectLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            projectLabel.trailingAnchor.constraint(lessThanOrEqualTo: resetBtn.leadingAnchor, constant: -8),

            resetBtn.centerYAnchor.constraint(equalTo: titleLabel.bottomAnchor),
            resetBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            colorHeader.topAnchor.constraint(equalTo: projectLabel.bottomAnchor, constant: 14),
            colorHeader.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),

            swatchStack.topAnchor.constraint(equalTo: colorHeader.bottomAnchor, constant: 8),
            swatchStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            swatchStack.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),

            blendHeader.topAnchor.constraint(equalTo: swatchStack.bottomAnchor, constant: 14),
            blendHeader.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),

            intensityValueLabel.centerYAnchor.constraint(equalTo: blendHeader.centerYAnchor),
            intensityValueLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            intensitySlider.topAnchor.constraint(equalTo: blendHeader.bottomAnchor, constant: 6),
            intensitySlider.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            intensitySlider.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            customColorBtn.topAnchor.constraint(equalTo: intensitySlider.bottomAnchor, constant: 12),
            customColorBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            customColorBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),

            customColorDot.centerYAnchor.constraint(equalTo: customColorBtn.centerYAnchor),
            customColorDot.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            customColorDot.widthAnchor.constraint(equalToConstant: 12),
            customColorDot.heightAnchor.constraint(equalToConstant: 12)
        ])
    }

    private func refreshState() {
        let current = ProjectTintStore.shared.tint(for: folderURL)
        resetBtn.isEnabled = (current != nil)

        let intensity = current?.intensity ?? ProjectTint.defaultIntensity
        let pct = Int(round(intensity * 100.0))
        intensitySlider.doubleValue = Double(pct)
        intensityValueLabel.stringValue = "\(pct)%"

        for item in swatchButtons {
            if let current = current {
                item.button.isSwatchSelected = current.matchesColor(item.preset.tint)
            } else {
                item.button.isSwatchSelected = false
            }
        }

        if let current = current {
            customColorDot.isHidden = false
            customColorDot.layer?.backgroundColor = current.baseColor.cgColor
        } else {
            customColorDot.isHidden = true
        }
    }

    @objc private func presetClicked(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0, idx < ProjectTintPreset.all.count else { return }
        let preset = ProjectTintPreset.all[idx]
        let intensity = ProjectTintStore.shared.tint(for: folderURL)?.intensity
            ?? (intensitySlider.doubleValue / 100.0)
        if let tint = ProjectTint(color: preset.color, intensity: intensity) {
            ProjectTintStore.shared.setTint(tint, for: folderURL)
        }
    }

    @objc private func intensityChanged(_ sender: NSSlider) {
        let newIntensity = sender.doubleValue / 100.0
        let existing = ProjectTintStore.shared.tint(for: folderURL)
            ?? ProjectTintPreset.all[0].tint
        let updated = ProjectTint(
            red: existing.red,
            green: existing.green,
            blue: existing.blue,
            intensity: newIntensity
        )
        ProjectTintStore.shared.setTint(updated, for: folderURL)
    }

    @objc private func resetClicked() {
        ProjectTintStore.shared.clearTint(for: folderURL)
    }

    @objc private func customColorClicked() {
        guard let owner = colorPanelOwner else { return }
        let folder = self.folderURL
        let current = ProjectTintStore.shared.tint(for: folder)
        let initialColor = current?.baseColor ?? ProjectTintPreset.all[0].color
        ProjectTintColorPanelCoordinator.shared.open(initialColor: initialColor, owner: owner) { color in
            let intensity = ProjectTintStore.shared.tint(for: folder)?.intensity
                ?? ProjectTint.defaultIntensity
            if let tint = ProjectTint(color: color, intensity: intensity) {
                ProjectTintStore.shared.setTint(tint, for: folder)
            }
        }
    }
}
