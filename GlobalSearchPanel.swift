import AppKit

struct GlobalSearchResult {
    let url: URL
    let fileName: String
    let relativePath: String
    let lineNumber: Int
    let column: Int
    let matchLength: Int
    let previewText: String
    let previewMatchRange: NSRange
}

final class GlobalSearchPanel: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSTextField()
    private let caseSensitiveBtn = HandCursorButton(title: "Aa", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private var heightConstraint: NSLayoutConstraint!

    private var folderURL: URL?
    private var results: [GlobalSearchResult] = []
    private var isCaseSensitive = false
    private var searchGeneration: Int = 0
    private var pendingSearchWorkItem: DispatchWorkItem?

    private let maxVisibleRows = 11
    private let rowHeight: CGFloat = 40
    private let maxResults = 500
    private let maxMatchesPerFile = 25
    private let maxFileSizeBytes = 2_000_000

    var onSelectResult: ((GlobalSearchResult) -> Void)?
    var onClose: (() -> Void)?

    private static let ignoredDirs: Set<String> = [
        ".git", "node_modules", ".build", "DerivedData", "Pods", "dist", "target", ".swiftpm"
    ]

    private static let binaryExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "ico", "icns", "tiff", "heic",
        "pdf", "zip", "gz", "tar", "dmg", "pkg", "app", "exe", "dll", "so", "dylib",
        "o", "a", "class", "jar", "war", "woff", "woff2", "ttf", "otf", "eot",
        "mp3", "mp4", "mov", "avi", "wav", "m4a", "sqlite", "db", "xcuserstate"
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        if #unavailable(macOS 26.0) {
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.45
            layer?.shadowRadius = 16
            layer?.shadowOffset = NSSize(width: 0, height: -5)
        }
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func setupUI() {
        let content = LiquidGlassChrome.embedInGlassSurface(self, cornerRadius: 16)

        let searchIcon = LiquidGlassChrome.makeSearchIcon()

        searchField.placeholderString = "Search text in folder (⇧⌘F)..."
        searchField.font = NSFont.systemFont(ofSize: 13)
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.backgroundColor = .clear
        searchField.textColor = .labelColor
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        caseSensitiveBtn.applyLiquidGlassStyle(controlSize: .small, fontSize: 11, fixedHeight: 22)
        caseSensitiveBtn.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
        caseSensitiveBtn.toolTip = "Match Case"
        caseSensitiveBtn.target = self
        caseSensitiveBtn.action = #selector(toggleCaseSensitive)
        caseSensitiveBtn.translatesAutoresizingMaskIntoConstraints = false
        caseSensitiveBtn.setContentHuggingPriority(.required, for: .horizontal)
        updateCaseButtonAppearance()

        let searchBox = LiquidGlassChrome.makeGlassSearchContainer(cornerRadius: 10)
        searchBox.addSubview(searchIcon)
        searchBox.addSubview(searchField)
        searchBox.addSubview(caseSensitiveBtn)

        statusLabel.font = NSFont.systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let separator = LiquidGlassChrome.makeSeparator()

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GlobalSearchCol"))
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = rowHeight
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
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

        content.addSubview(searchBox)
        content.addSubview(statusLabel)
        content.addSubview(separator)
        content.addSubview(scrollView)

        heightConstraint = scrollView.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            searchBox.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            searchBox.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            searchBox.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            searchBox.heightAnchor.constraint(equalToConstant: 32),

            searchIcon.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: 10),
            searchIcon.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            caseSensitiveBtn.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -6),
            caseSensitiveBtn.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 7),
            searchField.trailingAnchor.constraint(equalTo: caseSensitiveBtn.leadingAnchor, constant: -6),
            searchField.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            statusLabel.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: 6),
            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),

            separator.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 6),
            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),

            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            heightConstraint
        ])
    }

    func openPanel(folderURL: URL?, initialQuery: String? = nil) {
        self.folderURL = folderURL
        isHidden = false
        if let initialQuery = initialQuery, !initialQuery.isEmpty {
            searchField.stringValue = initialQuery
        }
        window?.makeFirstResponder(searchField)
        searchField.currentEditor()?.selectAll(nil)
        scheduleSearch(immediate: true)
    }

    func closePanel() {
        pendingSearchWorkItem?.cancel()
        pendingSearchWorkItem = nil
        searchGeneration += 1
        isHidden = true
        onClose?()
    }

    @objc private func toggleCaseSensitive() {
        isCaseSensitive.toggle()
        updateCaseButtonAppearance()
        window?.makeFirstResponder(searchField)
        scheduleSearch(immediate: true)
    }

    private func updateCaseButtonAppearance() {
        if #available(macOS 26.0, *) {
            caseSensitiveBtn.tintProminence = isCaseSensitive ? .primary : .none
            caseSensitiveBtn.bezelColor = isCaseSensitive ? NSColor(hex: 0x61AFEF) : nil
            caseSensitiveBtn.contentTintColor = isCaseSensitive ? .white : .secondaryLabelColor
        } else {
            caseSensitiveBtn.wantsLayer = true
            caseSensitiveBtn.layer?.cornerRadius = 11
            if isCaseSensitive {
                caseSensitiveBtn.layer?.backgroundColor = NSColor(hex: 0x61AFEF, alpha: 0.30).cgColor
                caseSensitiveBtn.contentTintColor = NSColor(hex: 0x61AFEF)
            } else {
                caseSensitiveBtn.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.06).cgColor
                caseSensitiveBtn.contentTintColor = .secondaryLabelColor
            }
        }
    }

    private func scheduleSearch(immediate: Bool) {
        pendingSearchWorkItem?.cancel()
        pendingSearchWorkItem = nil
        searchGeneration += 1
        let gen = searchGeneration

        guard let folder = folderURL else {
            results = []
            tableView.reloadData()
            heightConstraint.constant = 0
            statusLabel.stringValue = "Open a folder to search across files"
            return
        }

        let query = searchField.stringValue
        if query.isEmpty {
            results = []
            tableView.reloadData()
            heightConstraint.constant = 0
            statusLabel.stringValue = "Type to search in \(folder.lastPathComponent)"
            return
        }

        statusLabel.stringValue = "Searching in \(folder.lastPathComponent)..."
        let caseSensitive = isCaseSensitive

        let workItem = DispatchWorkItem { [weak self] in
            self?.performSearch(
                folderURL: folder,
                query: query,
                caseSensitive: caseSensitive,
                generation: gen
            )
        }
        pendingSearchWorkItem = workItem
        let delay: TimeInterval = immediate ? 0 : 0.10
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func performSearch(folderURL: URL, query: String, caseSensitive: Bool, generation: Int) {
        let outcome = Self.search(
            in: folderURL,
            query: query,
            caseSensitive: caseSensitive,
            maxResults: maxResults,
            maxMatchesPerFile: maxMatchesPerFile,
            maxFileSizeBytes: maxFileSizeBytes,
            shouldCancel: { [weak self] in
                guard let self = self else { return true }
                return generation != self.searchGeneration
            }
        )
        guard !outcome.cancelled else { return }

        let collected = outcome.results
        let matchedFiles = outcome.matchedFiles

        DispatchQueue.main.async { [weak self] in
            guard let self = self, generation == self.searchGeneration else { return }
            self.results = collected
            self.tableView.reloadData()
            let visibleCount = min(self.maxVisibleRows, collected.count)
            self.heightConstraint.constant = CGFloat(visibleCount) * self.rowHeight

            if collected.isEmpty {
                self.statusLabel.stringValue = "No results found"
            } else {
                let cappedSuffix = collected.count >= self.maxResults ? "+" : ""
                let fileWord = matchedFiles == 1 ? "file" : "files"
                let resultWord = collected.count == 1 ? "result" : "results"
                self.statusLabel.stringValue = "\(collected.count)\(cappedSuffix) \(resultWord) in \(matchedFiles) \(fileWord)"
                self.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                self.tableView.scrollRowToVisible(0)
            }
        }
    }

    static func search(
        in folderURL: URL,
        query: String,
        caseSensitive: Bool,
        maxResults: Int = 500,
        maxMatchesPerFile: Int = 25,
        maxFileSizeBytes: Int = 2_000_000,
        shouldCancel: @escaping () -> Bool = { false }
    ) -> (results: [GlobalSearchResult], matchedFiles: Int, cancelled: Bool) {
        guard !query.isEmpty else { return ([], 0, false) }
        let fm = FileManager.default
        let basePath = folderURL.path
        let compareOptions: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]

        var collected: [GlobalSearchResult] = []
        var matchedFiles = 0

        if let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) {
            for case let url as URL in enumerator {
                if shouldCancel() { return (collected, matchedFiles, true) }

                let name = url.lastPathComponent
                let resourceValues = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if resourceValues?.isDirectory == true {
                    if ignoredDirs.contains(name) || name.hasSuffix(".app") {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                if let size = resourceValues?.fileSize, size > maxFileSizeBytes {
                    continue
                }

                let ext = url.pathExtension.lowercased()
                if binaryExtensions.contains(ext) {
                    continue
                }

                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
                if data.count > maxFileSizeBytes { continue }

                // Skip binary files containing NUL bytes in the leading chunk
                let probeCount = min(data.count, 4096)
                if probeCount > 0, data.prefix(probeCount).contains(0) {
                    continue
                }

                guard let content = String(data: data, encoding: .utf8) ?? decodeFallbackString(data) else {
                    continue
                }

                let full = url.path
                let relativePath: String
                if full.hasPrefix(basePath) {
                    var rel = String(full.dropFirst(basePath.count))
                    if rel.hasPrefix("/") { rel.removeFirst() }
                    relativePath = rel.isEmpty ? name : rel
                } else {
                    relativePath = name
                }

                var fileMatchCount = 0
                var lineNumber = 0
                content.enumerateLines { line, stop in
                    lineNumber += 1
                    if shouldCancel() {
                        stop = true
                        return
                    }

                    var searchStart = line.startIndex
                    while searchStart < line.endIndex,
                          let foundRange = line.range(of: query, options: compareOptions, range: searchStart..<line.endIndex) {
                        let nsLine = line as NSString
                        let nsMatch = NSRange(foundRange, in: line)
                        let (preview, previewRange) = makePreview(from: nsLine, matchRange: nsMatch)

                        collected.append(GlobalSearchResult(
                            url: url,
                            fileName: name,
                            relativePath: relativePath,
                            lineNumber: lineNumber,
                            column: nsMatch.location,
                            matchLength: nsMatch.length,
                            previewText: preview,
                            previewMatchRange: previewRange
                        ))

                        fileMatchCount += 1
                        if fileMatchCount >= maxMatchesPerFile || collected.count >= maxResults {
                            stop = true
                            break
                        }

                        if foundRange.upperBound > searchStart {
                            searchStart = foundRange.upperBound
                        } else {
                            break
                        }
                    }
                }

                if shouldCancel() { return (collected, matchedFiles, true) }

                if fileMatchCount > 0 {
                    matchedFiles += 1
                }
                if collected.count >= maxResults {
                    break
                }
            }
        }

        return (collected, matchedFiles, false)
    }

    private static func decodeFallbackString(_ data: Data) -> String? {
        var converted: NSString?
        let usedLossy = UnsafeMutablePointer<ObjCBool>.allocate(capacity: 1)
        defer { usedLossy.deallocate() }
        let encoding = NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &converted, usedLossyConversion: usedLossy)
        if encoding != 0, let str = converted as String? {
            return str
        }
        return nil
    }

    static func makePreview(from nsLine: NSString, matchRange: NSRange) -> (String, NSRange) {
        let totalLen = nsLine.length
        var leadingTrim = 0
        while leadingTrim < totalLen {
            let ch = nsLine.character(at: leadingTrim)
            if ch == 0x20 || ch == 0x09 {
                leadingTrim += 1
            } else {
                break
            }
        }

        let trimmedStart = min(leadingTrim, matchRange.location)
        let trimmedLen = totalLen - trimmedStart
        let maxPreviewLen = 140

        var windowStart = trimmedStart
        var prefix = ""
        if trimmedLen > maxPreviewLen {
            let matchOffsetFromTrimmed = matchRange.location - trimmedStart
            if matchOffsetFromTrimmed > 50 {
                windowStart = trimmedStart + matchOffsetFromTrimmed - 40
                prefix = "…"
            }
        }

        let available = totalLen - windowStart
        let takeLen = min(available, maxPreviewLen)
        let slice = nsLine.substring(with: NSRange(location: windowStart, length: takeLen))
        let suffix = (windowStart + takeLen < totalLen) ? "…" : ""

        let preview = prefix + slice + suffix
        let previewMatchLoc = prefix.utf16.count + max(0, matchRange.location - windowStart)
        let safeMatchLen = min(matchRange.length, max(0, (preview as NSString).length - previewMatchLoc))
        return (preview, NSRange(location: previewMatchLoc, length: safeMatchLen))
    }

    // MARK: - Actions & Keyboard
    @objc private func rowClicked() {
        let row = tableView.clickedRow
        openRow(row >= 0 ? row : tableView.selectedRow)
    }

    private func openRow(_ row: Int) {
        guard row >= 0 && row < results.count else { return }
        let result = results[row]
        closePanel()
        onSelectResult?(result)
    }

    func controlTextDidChange(_ obj: Notification) {
        scheduleSearch(immediate: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            closePanel()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
            openRow(row)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            guard !results.isEmpty else { return true }
            let next = min(results.count - 1, max(0, tableView.selectedRow + 1))
            tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            tableView.scrollRowToVisible(next)
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            guard !results.isEmpty else { return true }
            let prev = max(0, tableView.selectedRow - 1)
            tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
            tableView.scrollRowToVisible(prev)
            return true
        }
        return false
    }

    // MARK: - NSTableViewDataSource & Delegate
    func numberOfRows(in tableView: NSTableView) -> Int {
        return results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < results.count else { return nil }
        let result = results[row]
        let id = NSUserInterfaceItemIdentifier("GlobalSearchCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id

            let headerLbl = NSTextField(labelWithString: "")
            headerLbl.lineBreakMode = .byTruncatingMiddle
            headerLbl.tag = 1
            headerLbl.translatesAutoresizingMaskIntoConstraints = false

            let previewLbl = NSTextField(labelWithString: "")
            previewLbl.lineBreakMode = .byTruncatingTail
            previewLbl.tag = 2
            previewLbl.translatesAutoresizingMaskIntoConstraints = false

            v.addSubview(headerLbl)
            v.addSubview(previewLbl)
            NSLayoutConstraint.activate([
                headerLbl.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
                headerLbl.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -10),
                headerLbl.topAnchor.constraint(equalTo: v.topAnchor, constant: 4),

                previewLbl.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
                previewLbl.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -10),
                previewLbl.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -4)
            ])
            return v
        }()

        let headerAttr = NSMutableAttributedString(
            string: result.fileName,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        headerAttr.append(NSAttributedString(
            string: ":\(result.lineNumber)",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: NSColor(hex: 0x61AFEF)
            ]
        ))
        if result.relativePath != result.fileName {
            headerAttr.append(NSAttributedString(
                string: "  \(result.relativePath)",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10.5),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
            ))
        }
        (cell.viewWithTag(1) as? NSTextField)?.attributedStringValue = headerAttr

        let previewAttr = NSMutableAttributedString(
            string: result.previewText,
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor(white: 0.78, alpha: 1.0)
            ]
        )
        let matchRange = result.previewMatchRange
        if matchRange.location != NSNotFound,
           matchRange.length > 0,
           matchRange.location + matchRange.length <= previewAttr.length {
            previewAttr.addAttributes([
                .backgroundColor: NSColor(hex: 0xE5C07B, alpha: 0.28),
                .foregroundColor: NSColor(hex: 0xE5C07B),
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
            ], range: matchRange)
        }
        (cell.viewWithTag(2) as? NSTextField)?.attributedStringValue = previewAttr

        return cell
    }
}
