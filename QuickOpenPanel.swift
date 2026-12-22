import AppKit

struct QuickOpenEntry {
    let url: URL
    let fileName: String
    let relativePath: String
    let lowerFileNameBytes: [UInt8]
    let lowerPathBytes: [UInt8]

    init(url: URL, basePath: String) {
        self.url = url
        self.fileName = url.lastPathComponent
        let full = url.path
        if full.hasPrefix(basePath) {
            var rel = String(full.dropFirst(basePath.count))
            if rel.hasPrefix("/") { rel.removeFirst() }
            self.relativePath = rel.isEmpty ? url.lastPathComponent : rel
        } else {
            self.relativePath = url.lastPathComponent
        }
        self.lowerFileNameBytes = Array(self.fileName.lowercased().utf8)
        self.lowerPathBytes = Array(self.relativePath.lowercased().utf8)
    }
}

final class QuickOpenPanel: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSTextField()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private var heightConstraint: NSLayoutConstraint!

    private(set) var entries: [QuickOpenEntry] = []
    private(set) var recentURLs: [URL] = []
    private(set) var filtered: [QuickOpenEntry] = []
    private let maxVisibleRows = 10
    private let rowHeight: CGFloat = 34

    var onSelectFile: ((URL) -> Void)?
    var onClose: (() -> Void)?

    private static let ignoredDirs: Set<String> = [
        ".git", "node_modules", ".build", "DerivedData", "Pods", "dist", "target", ".swiftpm"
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

        searchField.placeholderString = "Search files by name (⌘P)..."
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

        let separator = LiquidGlassChrome.makeSeparator()

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("QuickOpenCol"))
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

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 7),
            searchField.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -10),
            searchField.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),

            separator.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: 8),
            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),

            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            heightConstraint
        ])
    }

    func indexFolder(_ folderURL: URL) {
        let basePath = folderURL.path
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var collected: [QuickOpenEntry] = []
            collected.reserveCapacity(256)
            let fm = FileManager.default
            if let enumerator = fm.enumerator(
                at: folderURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) {
                for case let url as URL in enumerator {
                    let name = url.lastPathComponent
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        if Self.ignoredDirs.contains(name) || name.hasSuffix(".app") {
                            enumerator.skipDescendants()
                        }
                        continue
                    }
                    collected.append(QuickOpenEntry(url: url, basePath: basePath))
                    if collected.count >= 15_000 { break }
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.entries = collected
                if !self.isHidden {
                    self.updateFilter(self.searchField.stringValue)
                }
            }
        }
    }

    func recordRecentFile(_ url: URL) {
        let standardized = url.standardizedFileURL
        recentURLs.removeAll { $0 == standardized }
        recentURLs.insert(standardized, at: 0)
        if recentURLs.count > 25 {
            recentURLs.removeLast(recentURLs.count - 25)
        }
    }

    func openPalette() {
        isHidden = false
        searchField.stringValue = ""
        updateFilter("")
        window?.makeFirstResponder(searchField)
    }

    func closePalette() {
        isHidden = true
        onClose?()
    }

    // MARK: - Fast Subsequence Fuzzy Scoring
    func setEntriesForTesting(_ entries: [QuickOpenEntry], query: String = "") {
        self.entries = entries
        updateFilter(query)
    }

    private func updateFilter(_ query: String) {
        filtered = Self.filterEntries(entries, recentURLs: recentURLs, query: query)

        tableView.reloadData()
        let visibleCount = min(maxVisibleRows, filtered.count)
        heightConstraint.constant = CGFloat(visibleCount) * rowHeight
        if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            tableView.scrollRowToVisible(0)
        }
    }

    static func filterEntries(
        _ entries: [QuickOpenEntry],
        recentURLs: [URL],
        query: String,
        limit: Int = 50,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> [QuickOpenEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty {
            var seen = Set<URL>()
            var result: [QuickOpenEntry] = []
            for r in recentURLs {
                if let match = entries.first(where: { $0.url.standardizedFileURL == r }) {
                    result.append(match)
                    seen.insert(match.url)
                } else if fileExists(r) {
                    let entry = QuickOpenEntry(url: r, basePath: "")
                    result.append(entry)
                    seen.insert(r)
                }
                if result.count >= limit { break }
            }
            for e in entries where !seen.contains(e.url) {
                result.append(e)
                if result.count >= limit { break }
            }
            return result
        }

        let queryBytes = Array(trimmed.utf8)
        var scored: [(entry: QuickOpenEntry, score: Int)] = []
        scored.reserveCapacity(64)

        let recentSet = Dictionary(uniqueKeysWithValues: recentURLs.enumerated().map { ($1, 25 - $0) })

        for entry in entries {
            if let nameScore = fuzzyScore(query: queryBytes, target: entry.lowerFileNameBytes) {
                let recencyBonus = (recentSet[entry.url.standardizedFileURL] ?? 0) * 15
                scored.append((entry, nameScore * 3 + recencyBonus))
            } else if let pathScore = fuzzyScore(query: queryBytes, target: entry.lowerPathBytes) {
                let recencyBonus = (recentSet[entry.url.standardizedFileURL] ?? 0) * 15
                scored.append((entry, pathScore + recencyBonus))
            }
        }

        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.entry.fileName.count < $1.entry.fileName.count
        }
        return Array(scored.prefix(limit).map { $0.entry })
    }

    static func fuzzyScore(query: [UInt8], target: [UInt8]) -> Int? {
        guard !query.isEmpty, query.count <= target.count else { return nil }
        var qi = 0
        var score = 0
        var consecutive = 0
        var lastMatchIdx = -2

        for ti in 0..<target.count {
            if target[ti] == query[qi] {
                if ti == 0 || target[ti - 1] == 0x2F || target[ti - 1] == 0x5F || target[ti - 1] == 0x2D || target[ti - 1] == 0x2E {
                    score += 20 // boundary bonus ('/', '_', '-', '.')
                }
                if ti == lastMatchIdx + 1 {
                    consecutive += 1
                    score += 12 + consecutive * 4
                } else {
                    consecutive = 0
                    score += 5
                }
                if ti == qi {
                    score += 15 // prefix bonus
                }
                lastMatchIdx = ti
                qi += 1
                if qi == query.count {
                    return score - (target.count - query.count)
                }
            }
        }
        return nil
    }

    // MARK: - Actions & Keyboard
    @objc private func rowClicked() {
        let row = tableView.clickedRow
        openRow(row >= 0 ? row : tableView.selectedRow)
    }

    private func openRow(_ row: Int) {
        guard row >= 0 && row < filtered.count else { return }
        let url = filtered[row].url
        closePalette()
        onSelectFile?(url)
    }

    func controlTextDidChange(_ obj: Notification) {
        updateFilter(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            closePalette()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
            openRow(row)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            guard !filtered.isEmpty else { return true }
            let next = min(filtered.count - 1, max(0, tableView.selectedRow + 1))
            tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            tableView.scrollRowToVisible(next)
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            guard !filtered.isEmpty else { return true }
            let prev = max(0, tableView.selectedRow - 1)
            tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
            tableView.scrollRowToVisible(prev)
            return true
        }
        return false
    }

    // MARK: - NSTableViewDataSource & Delegate
    func numberOfRows(in tableView: NSTableView) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < filtered.count else { return nil }
        let entry = filtered[row]
        let id = NSUserInterfaceItemIdentifier("QuickOpenCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let nameLbl = NSTextField(labelWithString: "")
            nameLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            nameLbl.textColor = .white
            nameLbl.lineBreakMode = .byTruncatingTail
            nameLbl.tag = 1
            nameLbl.translatesAutoresizingMaskIntoConstraints = false

            let pathLbl = NSTextField(labelWithString: "")
            pathLbl.font = NSFont.systemFont(ofSize: 10.5)
            pathLbl.textColor = .secondaryLabelColor
            pathLbl.lineBreakMode = .byTruncatingHead
            pathLbl.tag = 2
            pathLbl.translatesAutoresizingMaskIntoConstraints = false

            v.addSubview(nameLbl)
            v.addSubview(pathLbl)
            NSLayoutConstraint.activate([
                nameLbl.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
                nameLbl.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -10),
                nameLbl.topAnchor.constraint(equalTo: v.topAnchor, constant: 3),

                pathLbl.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
                pathLbl.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -10),
                pathLbl.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -3)
            ])
            return v
        }()

        (cell.viewWithTag(1) as? NSTextField)?.stringValue = entry.fileName
        (cell.viewWithTag(2) as? NSTextField)?.stringValue = entry.relativePath
        return cell
    }
}
