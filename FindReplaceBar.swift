import AppKit

final class FindReplaceBar: NSView, NSTextFieldDelegate {
    let findField = NSTextField()
    let replaceField = NSTextField()
    private let countLabel = NSTextField(labelWithString: "")
    private let caseButton = NSButton(checkboxWithTitle: "Aa", target: nil, action: nil)

    var onSearchChanged: ((String, Bool) -> Void)?
    var onFindNext: (() -> Void)?
    var onFindPrevious: (() -> Void)?
    var onReplaceOne: ((String) -> Void)?
    var onReplaceAll: ((String, String, Bool) -> Void)?
    var onClose: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func setupUI() {
        let vibrancy = NSVisualEffectView()
        vibrancy.material = .headerView
        vibrancy.blendingMode = .behindWindow
        vibrancy.state = .active
        vibrancy.translatesAutoresizingMaskIntoConstraints = false
        addSubview(vibrancy)

        let topBorder = LiquidGlassChrome.makeSeparator()
        addSubview(topBorder)

        findField.placeholderString = "Find..."
        findField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        findField.delegate = self

        replaceField.placeholderString = "Replace..."
        replaceField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        replaceField.delegate = self

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)

        caseButton.target = self
        caseButton.action = #selector(triggerSearch)
        caseButton.font = NSFont.systemFont(ofSize: 11)

        let prevBtn = makeIconButton("chevron.up", tooltip: "Previous Match", action: #selector(prevClicked))
        let nextBtn = makeIconButton("chevron.down", tooltip: "Next Match", action: #selector(nextClicked))
        let replaceBtn = makeButton("Replace", action: #selector(replaceClicked))
        let replaceAllBtn = makeButton("All", action: #selector(replaceAllClicked))
        let closeBtn = makeIconButton("xmark", tooltip: "Close Find", action: #selector(closeClicked))

        let topRow = NSStackView(views: [findField, caseButton, countLabel, prevBtn, nextBtn, closeBtn])
        topRow.orientation = .horizontal
        topRow.spacing = 6

        let bottomRow = NSStackView(views: [replaceField, replaceBtn, replaceAllBtn])
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 6

        let mainStack = NSStackView(views: [topRow, bottomRow])
        mainStack.orientation = .vertical
        mainStack.spacing = 4
        mainStack.alignment = .leading
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainStack)

        NSLayoutConstraint.activate([
            vibrancy.topAnchor.constraint(equalTo: topAnchor),
            vibrancy.leadingAnchor.constraint(equalTo: leadingAnchor),
            vibrancy.trailingAnchor.constraint(equalTo: trailingAnchor),
            vibrancy.bottomAnchor.constraint(equalTo: bottomAnchor),

            topBorder.topAnchor.constraint(equalTo: topAnchor),
            topBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: trailingAnchor),

            mainStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            mainStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            mainStack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            mainStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            topRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            bottomRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            findField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            replaceField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            countLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64)
        ])
    }

    private func makeButton(_ title: String, action: Selector) -> HandCursorButton {
        let btn = HandCursorButton(title: title, target: self, action: action)
        btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 11, fixedHeight: 20)
        return btn
    }

    private func makeIconButton(_ symbolName: String, tooltip: String, action: Selector) -> HandCursorButton {
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
        let btn = HandCursorButton(image: img ?? NSImage(), target: self, action: action)
        btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 11, fixedHeight: 20, circular: true)
        btn.toolTip = tooltip
        return btn
    }

    func updateCount(current: Int, total: Int) {
        if findField.stringValue.isEmpty {
            countLabel.stringValue = ""
        } else if total == 0 {
            countLabel.stringValue = "No results"
        } else {
            countLabel.stringValue = "\(current) of \(total)"
        }
    }

    func focusFind(initialQuery: String? = nil) {
        if let q = initialQuery, !q.isEmpty { findField.stringValue = q }
        window?.makeFirstResponder(findField)
        triggerSearch()
    }

    func focusReplace() {
        window?.makeFirstResponder(replaceField)
    }

    var isCaseSensitive: Bool { caseButton.state == .on }
    var countText: String { countLabel.stringValue }

    @objc private func triggerSearch() {
        onSearchChanged?(findField.stringValue, isCaseSensitive)
    }

    @objc private func prevClicked() { onFindPrevious?() }
    @objc private func nextClicked() { onFindNext?() }
    @objc private func replaceClicked() { onReplaceOne?(replaceField.stringValue) }
    @objc private func replaceAllClicked() {
        onReplaceAll?(findField.stringValue, replaceField.stringValue, isCaseSensitive)
    }
    @objc private func closeClicked() { onClose?() }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSTextField === findField {
            triggerSearch()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onClose?()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if control === findField {
                onFindNext?()
                return true
            } else if control === replaceField {
                onReplaceOne?(replaceField.stringValue)
                return true
            }
        }
        return false
    }
}
