import AppKit
import Darwin

struct TerminalCell {
    var ch: Character = " "
    var fg: NSColor = Theme.text
    var bg: NSColor? = nil
    var bold: Bool = false
}

final class TerminalHeaderView: NSView {
    var onDragStart: ((NSEvent) -> Void)?
    var onDragMoved: ((NSEvent) -> Void)?
    var onDragEnded: ((NSEvent) -> Void)?
    var onClick: (() -> Void)?
    private var isDraggingPanel = false
    private var downPoint: NSPoint = .zero

    override func mouseDown(with event: NSEvent) {
        downPoint = event.locationInWindow
        isDraggingPanel = false
        onClick?()
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = event.locationInWindow
        if !isDraggingPanel {
            let dist = hypot(pt.x - downPoint.x, pt.y - downPoint.y)
            if dist > 5 {
                isDraggingPanel = true
                onDragStart?(event)
            }
        }
        if isDraggingPanel {
            onDragMoved?(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingPanel {
            isDraggingPanel = false
            onDragEnded?(event)
        }
    }
}

struct ScrollbackRingBuffer {
    private var storage: [[TerminalCell]] = []
    private var head: Int = 0
    private(set) var count: Int = 0
    let capacity: Int

    init(capacity: Int = 2000) {
        self.capacity = capacity
        self.storage.reserveCapacity(capacity)
    }

    mutating func append(_ row: [TerminalCell]) {
        if storage.count < capacity {
            storage.append(row)
            count = storage.count
        } else {
            storage[head] = row
            head = (head + 1) % capacity
            count = capacity
        }
    }

    mutating func removeAll() {
        storage.removeAll(keepingCapacity: true)
        head = 0
        count = 0
    }

    subscript(index: Int) -> [TerminalCell] {
        storage[(head + index) % capacity]
    }

    func orderedRows() -> [[TerminalCell]] {
        guard count > 0 else { return [] }
        if storage.count < capacity || head == 0 {
            return Array(storage.prefix(count))
        }
        return Array(storage[head..<capacity]) + Array(storage[0..<head])
    }
}

final class TerminalCanvasView: NSView, NSTextInputClient {
    private var markedTextStorage = NSMutableAttributedString()
    private(set) var cols: Int = 80
    private(set) var rows: Int = 24
    private(set) var screen: [[TerminalCell]] = []
    private(set) var scrollback = ScrollbackRingBuffer(capacity: 2000)
    private var savedMainScreen: [[TerminalCell]]?
    private var savedMainCursor: (Int, Int) = (0, 0)
    private(set) var isAltScreen = false

    private(set) var cursorRow = 0
    private(set) var cursorCol = 0
    private var savedCursor: (Int, Int) = (0, 0)
    private var scrollTop = 0
    private var scrollBottom = 23
    private(set) var cursorVisible = true
    private(set) var bracketedPaste = false
    private(set) var scrollOffset = 0 // 0 = bottom

    private var currentFG: NSColor = Theme.text
    private var currentBG: NSColor? = nil
    private var currentBold = false
    private var inverseVideo = false

    // Selection (only active when user drags across cells)
    private var dragOrigin: (row: Int, col: Int)?
    private(set) var selStart: (row: Int, col: Int)?
    private(set) var selEnd: (row: Int, col: Int)?

    private var escBuffer = ""
    private var inEsc = false

    private(set) var fontSize: CGFloat = 12.5
    var termFont: NSFont = NSFont(name: "SF Mono", size: 12.5) ?? NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    private var boldFont: NSFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .bold)
    private lazy var cellWidth: CGFloat = max(4.0, ("M" as NSString).size(withAttributes: [.font: termFont]).width)
    private lazy var cellHeight: CGFloat = max(10.0, ceil(termFont.ascender - termFont.descender + termFont.leading + 3))
    private let padX: CGFloat = 10
    private let padY: CGFloat = 8

    var onSendBytes: ((Data) -> Void)?
    var onClear: (() -> Void)?
    var onResizeGrid: ((UInt16, UInt16) -> Void)?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        resetGrid(cols: 80, rows: 24)
    }

    func setFontSize(_ newSize: CGFloat) {
        let clamped = min(36, max(9, newSize))
        guard clamped != fontSize else { return }
        fontSize = clamped
        termFont = NSFont(name: "SF Mono", size: clamped) ?? NSFont.monospacedSystemFont(ofSize: clamped, weight: .regular)
        boldFont = NSFont.monospacedSystemFont(ofSize: clamped, weight: .bold)
        cellWidth = max(4.0, ("M" as NSString).size(withAttributes: [.font: termFont]).width)
        cellHeight = max(10.0, ceil(termFont.ascender - termFont.descender + termFont.leading + 3))
        if bounds.width > 40 && bounds.height > 30 {
            let newCols = max(20, Int((bounds.width - padX * 2) / cellWidth))
            let newRows = max(4, Int((bounds.height - padY * 2) / cellHeight))
            if newCols != cols || newRows != rows {
                resizeScreen(toCols: newCols, rows: newRows)
                onResizeGrid?(UInt16(newCols), UInt16(newRows))
            }
        }
        needsDisplay = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .iBeam)
    }

    private func blankRow(width: Int) -> [TerminalCell] {
        [TerminalCell](repeating: TerminalCell(), count: max(1, width))
    }

    private func resetGrid(cols newCols: Int, rows newRows: Int) {
        cols = max(20, newCols)
        rows = max(4, newRows)
        screen = (0..<rows).map { _ in blankRow(width: cols) }
        scrollTop = 0
        scrollBottom = rows - 1
        cursorRow = min(cursorRow, rows - 1)
        cursorCol = min(cursorCol, cols - 1)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width > 40 && newSize.height > 30 else { return }
        let newCols = max(20, Int((newSize.width - padX * 2) / cellWidth))
        let newRows = max(4, Int((newSize.height - padY * 2) / cellHeight))
        if newCols != cols || newRows != rows {
            resizeScreen(toCols: newCols, rows: newRows)
            onResizeGrid?(UInt16(newCols), UInt16(newRows))
        }
    }

    private func resizeScreen(toCols newCols: Int, rows newRows: Int) {
        var newScreen = (0..<newRows).map { _ in blankRow(width: newCols) }
        let copyRows = min(rows, newRows)
        let copyCols = min(cols, newCols)
        for r in 0..<copyRows {
            for c in 0..<copyCols {
                newScreen[r][c] = screen[r][c]
            }
        }
        screen = newScreen
        cols = newCols
        rows = newRows
        scrollTop = 0
        scrollBottom = rows - 1
        cursorRow = min(cursorRow, rows - 1)
        cursorCol = min(cursorCol, cols - 1)
        needsDisplay = true
    }

    func notifyGridSize() {
        guard bounds.width > 40 && bounds.height > 30 else { return }
        onResizeGrid?(UInt16(cols), UInt16(rows))
    }

    func clearAll() {
        scrollback.removeAll()
        screen = (0..<rows).map { _ in blankRow(width: cols) }
        cursorRow = 0
        cursorCol = 0
        scrollOffset = 0
        selStart = nil
        selEnd = nil
        dragOrigin = nil
        needsDisplay = true
    }

    var currentText: String {
        let allRows = (isAltScreen ? [] : scrollback.orderedRows()) + screen
        return allRows.map { row in
            var s = String(row.map { $0.ch })
            while s.last == " " { s.removeLast() }
            return s
        }.joined(separator: "\n")
    }

    // MARK: - Input & Scrolling
    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func scrollWheel(with event: NSEvent) {
        guard !isAltScreen else { return }
        let delta = Int(event.scrollingDeltaY > 0 ? ceil(event.scrollingDeltaY / 3.0) : floor(event.scrollingDeltaY / 3.0))
        if delta != 0 {
            scrollOffset = max(0, min(scrollback.count, scrollOffset + delta))
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.modifierFlags.contains(.command), let url = linkURL(at: event) {
            NSWorkspace.shared.open(url)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        dragOrigin = cellAt(point: pt)
        if selStart != nil || selEnd != nil {
            selStart = nil
            selEnd = nil
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let pos = cellAt(point: pt)
        if pos.row != origin.row || pos.col != origin.col {
            selStart = origin
            selEnd = pos
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragOrigin = nil
    }

    private func cellAt(point: NSPoint) -> (row: Int, col: Int) {
        let c = max(0, min(cols - 1, Int((point.x - padX) / cellWidth)))
        let r = max(0, min(rows - 1, Int((point.y - padY) / cellHeight)))
        return (r, c)
    }

    private func rowString(at row: Int) -> String? {
        guard let rowCells = visibleRow(row) else { return nil }
        let limit = min(cols, rowCells.count)
        guard limit > 0 else { return nil }
        return String(rowCells[0..<limit].map { $0.ch })
    }

    private func linkURL(at event: NSEvent) -> URL? {
        let pt = convert(event.locationInWindow, from: nil)
        guard pt.x >= padX, pt.y >= padY else { return nil }
        let c = Int((pt.x - padX) / cellWidth)
        let r = Int((pt.y - padY) / cellHeight)
        guard r >= 0, r < rows, c >= 0, c < cols, let line = rowString(at: r) else { return nil }
        return LinkDetector.link(atCharOffset: c, in: line)
    }

    @objc private func menuCopy(_ sender: Any?) { copySelection() }
    @objc private func menuPaste(_ sender: Any?) { pasteToPTY() }
    @objc private func menuSelectAll(_ sender: Any?) { selectAllVisible() }
    @objc private func menuClear(_ sender: Any?) { onClear?() }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if let a = selStart, let b = selEnd, a.row != b.row || a.col != b.col {
            let copyItem = NSMenuItem(title: "Copy", action: #selector(menuCopy(_:)), keyEquivalent: "")
            copyItem.target = self
            menu.addItem(copyItem)
        }
        let pasteItem = NSMenuItem(title: "Paste", action: #selector(menuPaste(_:)), keyEquivalent: "")
        pasteItem.target = self
        menu.addItem(pasteItem)

        let selectAllItem = NSMenuItem(title: "Select All", action: #selector(menuSelectAll(_:)), keyEquivalent: "")
        selectAllItem.target = self
        menu.addItem(selectAllItem)

        menu.addItem(NSMenuItem.separator())
        let clearItem = NSMenuItem(title: "Clear", action: #selector(menuClear(_:)), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)

        if let url = linkURL(at: event) {
            LinkDetector.prependLinkMenuItems(for: url, to: menu)
        }
        return menu
    }

    private var isTabPressed = false

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 48 {
            isTabPressed = false
        }
        super.keyUp(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command) {
            if event.keyCode == 51 {
                sendByte(0x15) // Ctrl+U
                return
            }
            if event.keyCode == 117 {
                sendByte(0x0B) // Ctrl+K
                return
            }
            if event.keyCode == 123 {
                scrollOffset = 0
                selStart = nil
                selEnd = nil
                sendByte(0x01) // Ctrl+A (beginning of line)
                return
            }
            if event.keyCode == 124 {
                scrollOffset = 0
                selStart = nil
                selEnd = nil
                sendByte(0x05) // Ctrl+E (end of line)
                return
            }
            if let chars = event.charactersIgnoringModifiers?.lowercased() {
                if chars == "a" { selectAllVisible(); return }
                if chars == "c" { copySelection(); return }
                if chars == "v" { pasteToPTY(); return }
                if chars == "k" { clearAll(); onClear?(); return }
            }
            super.keyDown(with: event)
            return
        }

        scrollOffset = 0
        selStart = nil
        selEnd = nil

        if flags.contains(.control), let chars = event.charactersIgnoringModifiers?.lowercased(),
           let scalar = chars.unicodeScalars.first {
            let v = scalar.value
            if v >= 97 && v <= 122 {
                sendByte(UInt8(v - 96))
                return
            }
            if v == 91 { sendByte(0x1B); return }
            if v == 92 { sendByte(0x1C); return }
            if v == 93 { sendByte(0x1D); return }
        }

        switch event.keyCode {
        case 36, 76:
            sendString(flags.contains(.shift) ? "\n" : "\r")
            return
        case 51:
            if flags.contains(.option) || isTabPressed {
                sendString("\u{1B}\u{7F}")
            } else {
                sendByte(0x7F)
            }
            return
        case 117: sendString("\u{1B}[3~"); return
        case 48:
            isTabPressed = true
            sendString("\t")
            return
        case 53: sendByte(0x1B); return
        case 126: sendString("\u{1B}[A"); return
        case 125: sendString("\u{1B}[B"); return
        case 124:
            if flags.contains(.option) || isTabPressed {
                sendString("\u{1B}f")
            } else {
                sendString("\u{1B}[C")
            }
            return
        case 123:
            if flags.contains(.option) || isTabPressed {
                sendString("\u{1B}b")
            } else {
                sendString("\u{1B}[D")
            }
            return
        case 115: sendString("\u{1B}[H"); return
        case 119: sendString("\u{1B}[F"); return
        case 116: sendString("\u{1B}[5~"); return
        case 121: sendString("\u{1B}[6~"); return
        case 96:
            if flags.isEmpty {
                NSApp.sendAction(Selector(("startDictation:")), to: nil, from: self)
                return
            }
        default: break
        }

        if let chars = event.characters, !chars.isEmpty {
            sendString(chars)
        }
    }

    // MARK: - NSTextInputClient (macOS Dictation & IME Support)
    func insertText(_ string: Any, replacementRange: NSRange) {
        let str: String
        if let s = string as? String {
            str = s
        } else if let attr = string as? NSAttributedString {
            str = attr.string
        } else {
            return
        }
        markedTextStorage = NSMutableAttributedString()
        needsDisplay = true
        if !str.isEmpty {
            scrollOffset = 0
            sendString(str)
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if let s = string as? String {
            markedTextStorage = NSMutableAttributedString(string: s)
        } else if let attr = string as? NSAttributedString {
            markedTextStorage = NSMutableAttributedString(attributedString: attr)
        } else {
            markedTextStorage = NSMutableAttributedString()
        }
        needsDisplay = true
    }

    func unmarkText() {
        markedTextStorage = NSMutableAttributedString()
        needsDisplay = true
    }

    func selectedRange() -> NSRange {
        return NSRange(location: 0, length: 0)
    }

    func markedRange() -> NSRange {
        if markedTextStorage.length > 0 {
            return NSRange(location: 0, length: markedTextStorage.length)
        }
        return NSRange(location: NSNotFound, length: 0)
    }

    func hasMarkedText() -> Bool {
        return markedTextStorage.length > 0
    }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        return nil
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        return [.underlineStyle, .foregroundColor, .backgroundColor]
    }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let cx = padX + CGFloat(cursorCol) * cellWidth
        let cy = padY + CGFloat(cursorRow) * cellHeight
        let localRect = NSRect(x: cx, y: cy, width: cellWidth, height: cellHeight)
        let winRect = convert(localRect, to: nil)
        return window?.convertToScreen(winRect) ?? winRect
    }

    func characterIndex(for point: NSPoint) -> Int {
        return 0
    }

    override func selectAll(_ sender: Any?) {
        selectAllVisible()
    }

    func selectAllVisible() {
        guard rows > 0, cols > 0 else { return }
        selStart = (0, 0)
        selEnd = (rows - 1, cols - 1)
        needsDisplay = true
    }

    func copySelection() {
        guard let a = selStart, let b = selEnd else { return }
        let start = (a.row < b.row || (a.row == b.row && a.col <= b.col)) ? a : b
        let end = (start.row == a.row && start.col == a.col) ? b : a
        var lines: [String] = []
        for r in start.row...end.row {
            guard let rowCells = visibleRow(r) else { continue }
            let c0 = (r == start.row) ? start.col : 0
            let c1 = (r == end.row) ? end.col : cols - 1
            if c0 <= c1 {
                var line = String(rowCells[c0...min(c1, rowCells.count - 1)].map { $0.ch })
                if r != end.row {
                    while line.last == " " { line.removeLast() }
                }
                lines.append(line)
            }
        }
        let text = lines.joined(separator: "\n")
        if !text.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    func pasteToPTY() {
        guard let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else { return }
        if bracketedPaste {
            sendString("\u{1B}[200~" + str + "\u{1B}[201~")
        } else {
            sendString(str)
        }
    }

    private func sendByte(_ byte: UInt8) {
        onSendBytes?(Data([byte]))
    }

    private func sendString(_ str: String) {
        if let data = str.data(using: .utf8) {
            onSendBytes?(data)
        }
    }

    // MARK: - VT100 / ANSI Stream Processor
    func feed(_ text: String) {
        for sc in text.unicodeScalars {
            if inEsc {
                escBuffer.unicodeScalars.append(sc)
                if processEscBuffer() {
                    inEsc = false
                    escBuffer = ""
                }
                continue
            }

            switch sc.value {
            case 0x1B:
                inEsc = true
                escBuffer = ""
            case 0x0D:
                cursorCol = 0
            case 0x0A, 0x0B, 0x0C:
                lineFeed()
            case 0x08:
                if cursorCol > 0 { cursorCol -= 1 }
            case 0x09:
                cursorCol = min(cols - 1, ((cursorCol / 8) + 1) * 8)
            case 0x07:
                break
            default:
                if sc.value >= 0x20 {
                    putChar(Character(sc))
                }
            }
        }
        needsDisplay = true
    }

    private func putChar(_ ch: Character) {
        if cursorCol >= cols {
            cursorCol = 0
            lineFeed()
        }
        let fg = inverseVideo ? (currentBG ?? Theme.sidebarBg) : currentFG
        let bg = inverseVideo ? currentFG : currentBG
        screen[cursorRow][cursorCol] = TerminalCell(ch: ch, fg: fg, bg: bg, bold: currentBold)
        cursorCol += 1
    }

    private func lineFeed() {
        if cursorRow == scrollBottom {
            scrollUp(top: scrollTop, bottom: scrollBottom, count: 1)
        } else if cursorRow < rows - 1 {
            cursorRow += 1
        }
    }

    private func scrollUp(top: Int, bottom: Int, count: Int) {
        let n = min(count, bottom - top + 1)
        guard n > 0 else { return }
        if !isAltScreen && top == 0 {
            for i in 0..<n {
                scrollback.append(screen[i])
            }
        }
        for r in top..<(bottom - n + 1) {
            screen[r] = screen[r + n]
        }
        for r in (bottom - n + 1)...bottom {
            screen[r] = blankRow(width: cols)
        }
    }

    private func scrollDown(top: Int, bottom: Int, count: Int) {
        let n = min(count, bottom - top + 1)
        guard n > 0 else { return }
        for r in stride(from: bottom, through: top + n, by: -1) {
            screen[r] = screen[r - n]
        }
        for r in top..<(top + n) {
            screen[r] = blankRow(width: cols)
        }
    }

    private func processEscBuffer() -> Bool {
        guard let first = escBuffer.unicodeScalars.first else { return false }

        if first == "[" {
            guard escBuffer.unicodeScalars.count >= 2,
                  let last = escBuffer.unicodeScalars.last else { return false }
            if last.value >= 0x40 && last.value <= 0x7E {
                let start = escBuffer.index(after: escBuffer.startIndex)
                let end = escBuffer.index(before: escBuffer.endIndex)
                let params = String(escBuffer[start..<end])
                handleCSI(params: params, cmd: Character(last))
                return true
            }
            return escBuffer.count > 64
        }

        if first == "]" {
            if escBuffer.unicodeScalars.last?.value == 0x07 || escBuffer.hasSuffix("\u{1B}\\") {
                return true
            }
            return escBuffer.count > 512
        }

        if first == "(" || first == ")" || first == "#" {
            return escBuffer.unicodeScalars.count >= 2
        }

        switch first {
        case "7": savedCursor = (cursorRow, cursorCol)
        case "8": (cursorRow, cursorCol) = (min(rows - 1, savedCursor.0), min(cols - 1, savedCursor.1))
        case "M":
            if cursorRow == scrollTop {
                scrollDown(top: scrollTop, bottom: scrollBottom, count: 1)
            } else if cursorRow > 0 {
                cursorRow -= 1
            }
        case "D": lineFeed()
        case "E": cursorCol = 0; lineFeed()
        case "c":
            resetGrid(cols: cols, rows: rows)
            currentFG = Theme.text
            currentBG = nil
            currentBold = false
            inverseVideo = false
        default: break
        }
        return true
    }

    private func handleCSI(params: String, cmd: Character) {
        if params.hasPrefix("?") {
            let modes = params.dropFirst().split(separator: ";").compactMap { Int($0) }
            for m in modes {
                switch m {
                case 25: cursorVisible = (cmd == "h")
                case 2004: bracketedPaste = (cmd == "h")
                case 47, 1047, 1049:
                    if cmd == "h" && !isAltScreen {
                        savedMainScreen = screen
                        savedMainCursor = (cursorRow, cursorCol)
                        isAltScreen = true
                        scrollOffset = 0
                        screen = (0..<rows).map { _ in blankRow(width: cols) }
                        cursorRow = 0
                        cursorCol = 0
                    } else if cmd == "l" && isAltScreen {
                        isAltScreen = false
                        if let saved = savedMainScreen {
                            screen = saved
                            savedMainScreen = nil
                            if screen.count != rows || screen.first?.count != cols {
                                resizeScreen(toCols: cols, rows: rows)
                            }
                        }
                        cursorRow = min(rows - 1, savedMainCursor.0)
                        cursorCol = min(cols - 1, savedMainCursor.1)
                        scrollOffset = 0
                    }
                default: break
                }
            }
            return
        }

        let parts = params.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        let p0 = parts.first ?? 0

        switch cmd {
        case "m": applySGR(params)
        case "H", "f":
            let r = max(1, parts.count >= 1 && parts[0] > 0 ? parts[0] : 1)
            let c = max(1, parts.count >= 2 && parts[1] > 0 ? parts[1] : 1)
            cursorRow = min(rows - 1, r - 1)
            cursorCol = min(cols - 1, c - 1)
        case "A": cursorRow = max(scrollTop, cursorRow - max(1, p0))
        case "B": cursorRow = min(scrollBottom, cursorRow + max(1, p0))
        case "C": cursorCol = min(cols - 1, cursorCol + max(1, p0))
        case "D": cursorCol = max(0, cursorCol - max(1, p0))
        case "E": cursorCol = 0; cursorRow = min(scrollBottom, cursorRow + max(1, p0))
        case "F": cursorCol = 0; cursorRow = max(scrollTop, cursorRow - max(1, p0))
        case "G": cursorCol = min(cols - 1, max(0, max(1, p0) - 1))
        case "d": cursorRow = min(rows - 1, max(0, max(1, p0) - 1))
        case "J":
            if p0 == 0 {
                for c in cursorCol..<cols { screen[cursorRow][c] = TerminalCell() }
                if cursorRow + 1 < rows {
                    for r in (cursorRow + 1)..<rows { screen[r] = blankRow(width: cols) }
                }
            } else if p0 == 1 {
                for r in 0..<cursorRow { screen[r] = blankRow(width: cols) }
                for c in 0...cursorCol { screen[cursorRow][c] = TerminalCell() }
            } else if p0 == 2 || p0 == 3 {
                screen = (0..<rows).map { _ in blankRow(width: cols) }
                if p0 == 3 { scrollback.removeAll() }
            }
        case "K":
            if p0 == 0 {
                for c in cursorCol..<cols { screen[cursorRow][c] = TerminalCell() }
            } else if p0 == 1 {
                for c in 0...cursorCol { screen[cursorRow][c] = TerminalCell() }
            } else if p0 == 2 {
                screen[cursorRow] = blankRow(width: cols)
            }
        case "L":
            let n = max(1, p0)
            if cursorRow >= scrollTop && cursorRow <= scrollBottom {
                scrollDown(top: cursorRow, bottom: scrollBottom, count: n)
            }
        case "M":
            let n = max(1, p0)
            if cursorRow >= scrollTop && cursorRow <= scrollBottom {
                scrollUp(top: cursorRow, bottom: scrollBottom, count: n)
            }
        case "P":
            let n = min(cols - cursorCol, max(1, p0))
            screen[cursorRow].removeSubrange(cursorCol..<(cursorCol + n))
            screen[cursorRow].append(contentsOf: [TerminalCell](repeating: TerminalCell(), count: n))
        case "@":
            let n = min(cols - cursorCol, max(1, p0))
            screen[cursorRow].insert(contentsOf: [TerminalCell](repeating: TerminalCell(), count: n), at: cursorCol)
            screen[cursorRow].removeLast(n)
        case "X":
            let n = min(cols - cursorCol, max(1, p0))
            for c in cursorCol..<(cursorCol + n) { screen[cursorRow][c] = TerminalCell() }
        case "r":
            let top = max(1, parts.count >= 1 && parts[0] > 0 ? parts[0] : 1) - 1
            let bot = min(rows, parts.count >= 2 && parts[1] > 0 ? parts[1] : rows) - 1
            if top < bot {
                scrollTop = top
                scrollBottom = bot
            } else {
                scrollTop = 0
                scrollBottom = rows - 1
            }
            cursorRow = 0
            cursorCol = 0
        case "S": scrollUp(top: scrollTop, bottom: scrollBottom, count: max(1, p0))
        case "T": scrollDown(top: scrollTop, bottom: scrollBottom, count: max(1, p0))
        case "s": savedCursor = (cursorRow, cursorCol)
        case "u": (cursorRow, cursorCol) = (min(rows - 1, savedCursor.0), min(cols - 1, savedCursor.1))
        default: break
        }
    }

    private func applySGR(_ params: String) {
        if params.isEmpty {
            currentFG = Theme.text
            currentBG = nil
            currentBold = false
            inverseVideo = false
            return
        }
        let codes = params.split(separator: ";").compactMap { Int($0) }
        var idx = 0
        while idx < codes.count {
            let code = codes[idx]
            switch code {
            case 0:
                currentFG = Theme.text
                currentBG = nil
                currentBold = false
                inverseVideo = false
            case 1: currentBold = true
            case 7: inverseVideo = true
            case 22: currentBold = false
            case 27: inverseVideo = false
            case 30...37: currentFG = TerminalView.ansi16[code - 30]
            case 39: currentFG = Theme.text
            case 40...47: currentBG = TerminalView.ansi16[code - 40]
            case 49: currentBG = nil
            case 90...97: currentFG = TerminalView.ansi16[code - 90 + 8]
            case 100...107: currentBG = TerminalView.ansi16[code - 100 + 8]
            case 38, 48:
                let isFG = (code == 38)
                if idx + 2 < codes.count && codes[idx + 1] == 5 {
                    let c = color256(codes[idx + 2])
                    if isFG { currentFG = c } else { currentBG = c }
                    idx += 2
                } else if idx + 4 < codes.count && codes[idx + 1] == 2 {
                    let c = NSColor(
                        srgbRed: CGFloat(codes[idx + 2]) / 255.0,
                        green: CGFloat(codes[idx + 3]) / 255.0,
                        blue: CGFloat(codes[idx + 4]) / 255.0,
                        alpha: 1.0
                    )
                    if isFG { currentFG = c } else { currentBG = c }
                    idx += 4
                }
            default: break
            }
            idx += 1
        }
    }

    private func color256(_ n: Int) -> NSColor {
        if n < 16 { return TerminalView.ansi16[max(0, n)] }
        if n >= 232 {
            let g = CGFloat(8 + (n - 232) * 10) / 255.0
            return NSColor(srgbRed: g, green: g, blue: g, alpha: 1.0)
        }
        let v = n - 16
        return NSColor(
            srgbRed: CGFloat((v / 36) * 51) / 255.0,
            green: CGFloat(((v / 6) % 6) * 51) / 255.0,
            blue: CGFloat((v % 6) * 51) / 255.0,
            alpha: 1.0
        )
    }

    private func visibleRow(_ r: Int) -> [TerminalCell]? {
        if isAltScreen || scrollOffset == 0 {
            return r < screen.count ? screen[r] : nil
        }
        let sbStart = max(0, scrollback.count - scrollOffset)
        let idx = sbStart + r
        if idx < scrollback.count {
            return scrollback[idx]
        }
        let sIdx = idx - scrollback.count
        return sIdx < screen.count ? screen[sIdx] : nil
    }

    // MARK: - Drawing
    override func draw(_ dirtyRect: NSRect) {
        Theme.sidebarBg.setFill()
        dirtyRect.fill()

        let firstRow = max(0, Int(floor((dirtyRect.minY - padY) / cellHeight)))
        let lastRow = min(rows - 1, Int(ceil((dirtyRect.maxY - padY) / cellHeight)))
        guard firstRow <= lastRow else { return }

        let hasSelection: Bool = {
            guard let a = selStart, let b = selEnd else { return false }
            return a.row != b.row || a.col != b.col
        }()
        let sA = selStart ?? (0, 0)
        let sB = selEnd ?? (0, 0)
        let normStart = (sA.row < sB.row || (sA.row == sB.row && sA.col <= sB.col)) ? sA : sB
        let normEnd = (normStart.row == sA.row && normStart.col == sA.col) ? sB : sA

        for r in firstRow...lastRow {
            guard let rowCells = visibleRow(r) else { continue }
            let y = padY + CGFloat(r) * cellHeight

            // Compute last non-space column so selection doesn't highlight trailing empty space
            var lastNonSpace = -1
            for idx in stride(from: min(cols, rowCells.count) - 1, through: 0, by: -1) {
                if rowCells[idx].ch != " " || rowCells[idx].bg != nil {
                    lastNonSpace = idx
                    break
                }
            }

            for c in 0..<min(cols, rowCells.count) {
                let x = padX + CGFloat(c) * cellWidth
                let isSelected = hasSelection && c <= lastNonSpace && (
                    (r > normStart.row && r < normEnd.row) ||
                    (r == normStart.row && r == normEnd.row && c >= normStart.col && c <= normEnd.col) ||
                    (r == normStart.row && r < normEnd.row && c >= normStart.col) ||
                    (r == normEnd.row && r > normStart.row && c <= normEnd.col)
                )
                if isSelected {
                    Theme.selection.setFill()
                    NSRect(x: x, y: y, width: cellWidth, height: cellHeight).fill()
                } else if let bg = rowCells[c].bg {
                    bg.setFill()
                    NSRect(x: x, y: y, width: cellWidth, height: cellHeight).fill()
                }
            }

            var c = 0
            let limit = min(cols, rowCells.count)
            while c < limit {
                let cell = rowCells[c]
                if cell.ch == " " {
                    c += 1
                    continue
                }
                let runStart = c
                var run = String(cell.ch)
                c += 1
                while c < limit {
                    let next = rowCells[c]
                    if next.fg == cell.fg && next.bold == cell.bold && next.ch != " " {
                        run.append(next.ch)
                        c += 1
                    } else {
                        break
                    }
                }
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: cell.bold ? boldFont : termFont,
                    .foregroundColor: cell.fg
                ]
                (run as NSString).draw(at: NSPoint(x: padX + CGFloat(runStart) * cellWidth, y: y), withAttributes: attrs)
            }

            // Visual underline for recognized HTTP/HTTPS links
            if lastNonSpace >= 0 {
                let rowStr = String(rowCells[0...lastNonSpace].map { $0.ch })
                for linkMatch in LinkDetector.matches(in: rowStr) {
                    let startIdx = String.Index(utf16Offset: linkMatch.range.location, in: rowStr)
                    let endIdx = String.Index(utf16Offset: NSMaxRange(linkMatch.range), in: rowStr)
                    let c0 = rowStr.distance(from: rowStr.startIndex, to: startIdx)
                    let c1 = rowStr.distance(from: rowStr.startIndex, to: endIdx)
                    if c1 > c0 {
                        rowCells[min(c0, limit - 1)].fg.withAlphaComponent(0.65).setFill()
                        NSRect(
                            x: padX + CGFloat(c0) * cellWidth,
                            y: y + cellHeight - 2,
                            width: CGFloat(c1 - c0) * cellWidth,
                            height: 1
                        ).fill()
                    }
                }
            }
        }

        // Draw live marked text (e.g., macOS Dictation / IME composition) at cursor
        if markedTextStorage.length > 0 {
            let cx = padX + CGFloat(cursorCol) * cellWidth
            let cy = padY + CGFloat(cursorRow) * cellHeight
            let markedAttrs: [NSAttributedString.Key: Any] = [
                .font: termFont,
                .foregroundColor: NSColor.white,
                .backgroundColor: Theme.selection,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]
            (markedTextStorage.string as NSString).draw(at: NSPoint(x: cx, y: cy), withAttributes: markedAttrs)
        }

        // VS Code-style cursor
        if cursorVisible && scrollOffset == 0 && cursorRow >= 0 && cursorRow < rows && cursorCol >= 0 && cursorCol < cols {
            let cx = padX + CGFloat(cursorCol) * cellWidth
            let cy = padY + CGFloat(cursorRow) * cellHeight
            let cursorRect = NSRect(x: cx, y: cy, width: cellWidth, height: cellHeight)
            if window?.firstResponder === self {
                NSColor(hex: 0xAEAFAD, alpha: 0.85).setFill()
                cursorRect.fill()
                if cursorCol < screen[cursorRow].count {
                    let ch = screen[cursorRow][cursorCol].ch
                    if ch != " " {
                        (String(ch) as NSString).draw(
                            at: NSPoint(x: cx, y: cy),
                            withAttributes: [.font: termFont, .foregroundColor: Theme.sidebarBg]
                        )
                    }
                }
            } else {
                NSColor(hex: 0xAEAFAD, alpha: 0.65).setStroke()
                NSBezierPath(rect: cursorRect.insetBy(dx: 0.5, dy: 0.5)).stroke()
            }
        }
    }
}

enum VoiceToolbarState {
    case initial
    case aiReady
    case voiceActive
}

final class TerminalSession {
    let id: Int
    var title: String
    let canvas = TerminalCanvasView()
    var masterFD: Int32 = -1
    var childPID: pid_t = 0
    var readSource: DispatchSourceRead?
    let ioQueue: DispatchQueue
    var pendingUTF8 = Data()
    var workingDirectory: URL?
    var isStarted = false
    var voiceState: VoiceToolbarState = .initial
    var isVoiceMuted = false

    init(id: Int, workingDirectory: URL?) {
        self.id = id
        self.title = "zsh \(id)"
        self.workingDirectory = workingDirectory
        self.ioQueue = DispatchQueue(label: "sublite.terminal.io.\(id)")
    }

    func start() {
        stop()
        canvas.clearAll()
        isStarted = true

        var ws = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        var fd: Int32 = -1
        let pid = forkpty(&fd, nil, nil, &ws)

        if pid < 0 {
            canvas.feed("Failed to start terminal PTY.\r\n")
            isStarted = false
            return
        }

        if pid == 0 {
            if let dir = workingDirectory?.path {
                chdir(dir)
            } else if let home = getenv("HOME") {
                chdir(home)
            }
            setenv("TERM", "xterm-256color", 1)
            setenv("COLORTERM", "truecolor", 1)
            setenv("LANG", "en_US.UTF-8", 1)

            let shell = strdup("/bin/zsh")
            let arg1 = strdup("-i")
            let arg2 = strdup("-l")
            var args: [UnsafeMutablePointer<CChar>?] = [shell, arg1, arg2, nil]
            execv("/bin/zsh", &args)
            _exit(127)
        }

        masterFD = fd
        childPID = pid

        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        source.setEventHandler { [weak self] in
            self?.readFromPTY()
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.masterFD, fd >= 0 {
                close(fd)
                self?.masterFD = -1
            }
        }
        readSource = source
        source.resume()
        canvas.notifyGridSize()
    }

    func stop() {
        readSource?.cancel()
        readSource = nil
        if childPID > 0 {
            kill(childPID, SIGHUP)
            var status: Int32 = 0
            waitpid(childPID, &status, WNOHANG)
            childPID = 0
        }
        if masterFD >= 0 {
            close(masterFD)
            masterFD = -1
        }
        isStarted = false
    }

    func write(_ data: Data) {
        guard masterFD >= 0 else { return }
        let fd = masterFD
        ioQueue.async {
            data.withUnsafeBytes { raw in
                guard let ptr = raw.baseAddress else { return }
                var remaining = raw.count
                var offset = 0
                while remaining > 0 {
                    let written = Darwin.write(fd, ptr.advanced(by: offset), remaining)
                    if written > 0 {
                        offset += written
                        remaining -= written
                    } else {
                        break
                    }
                }
            }
        }
    }

    func resize(cols: UInt16, rows: UInt16) {
        guard masterFD >= 0 else { return }
        var ws = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(masterFD, TIOCSWINSZ, &ws)
    }

    private func readFromPTY() {
        guard masterFD >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 16384)
        let n = Darwin.read(masterFD, &buf, buf.count)
        if n > 0 {
            pendingUTF8.append(contentsOf: buf[0..<n])
            let (decoded, remainder) = Self.decodeUTF8Prefix(pendingUTF8)
            pendingUTF8 = remainder
            if !decoded.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    self?.canvas.feed(decoded)
                }
            }
        } else if n == 0 {
            DispatchQueue.main.async { [weak self] in
                self?.canvas.feed("\r\n[Process exited]\r\n")
                self?.isStarted = false
            }
        }
    }

    static func decodeUTF8Prefix(_ data: Data) -> (String, Data) {
        if let str = String(data: data, encoding: .utf8) {
            return (str, Data())
        }
        for trim in 1...min(3, data.count) {
            let prefix = data.prefix(data.count - trim)
            if let str = String(data: prefix, encoding: .utf8) {
                return (str, data.suffix(trim))
            }
        }
        return (String(decoding: data, as: UTF8.self), Data())
    }
}

final class DragGripView: NSImageView {
    var onDragMoved: ((NSEvent) -> Void)?
    var onDragEnded: ((NSEvent) -> Void)?
    private var isDraggingPanel = false
    private var downPoint: NSPoint = .zero
    private var trackingArea: NSTrackingArea?

    init(tooltip: String) {
        super.init(frame: .zero)
        let img = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        self.image = img
        self.imageScaling = .scaleProportionallyDown
        self.contentTintColor = NSColor(white: 0.82, alpha: 1.0)
        self.toolTip = tooltip
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.openHand.set() }
    override func mouseEntered(with event: NSEvent) { NSCursor.openHand.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.openHand.set() }

    override func mouseDown(with event: NSEvent) {
        downPoint = event.locationInWindow
        isDraggingPanel = false
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = event.locationInWindow
        if !isDraggingPanel && hypot(pt.x - downPoint.x, pt.y - downPoint.y) > 5 {
            isDraggingPanel = true
        }
        if isDraggingPanel { onDragMoved?(event) }
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingPanel {
            isDraggingPanel = false
            onDragEnded?(event)
        }
    }
}

final class TerminalView: NSView {
    private let header = TerminalHeaderView()
    private var headerHeightConstraint: NSLayoutConstraint!
    private let grip = DragGripView(tooltip: "Drag Terminal to Reposition")
    private let tabsStack = NSStackView()
    private let controlsStack = NSStackView()
    private let contentHost = NSView()
    private var headerSymbolButtons: [(button: HandCursorButton, symbol: String)] = []
    private var headerTextButtons: [HandCursorButton] = []
    private var playBtn: HandCursorButton!
    private var agentBtn: HandCursorButton!
    private var liveBtn: HandCursorButton!
    private var micBtn: HandCursorButton!
    private var voiceMuteBtn: HandCursorButton!
    private var voiceStopBtn: HandCursorButton!
    private var commandEditorPopover: NSPopover?
    private var shortcutObserver: NSObjectProtocol?
    private var playShortcutObserver: NSObjectProtocol?
    private var liveShortcutObserver: NSObjectProtocol?
    private var micShortcutObserver: NSObjectProtocol?
    private var voiceMuteShortcutObserver: NSObjectProtocol?
    private var voiceStopShortcutObserver: NSObjectProtocol?

    private static let fontSizeKey = "SubLite.TerminalFontSize"
    private static let defaultFontSize: CGFloat = 12.5
    private static let terminalShortcutCommandKey = "SubLite.TerminalShortcutCommand"
    private static let terminalShortcutDidChangeNotification = Notification.Name("SubLite.TerminalShortcutCommandDidChange")
    private static let terminalPlayCommandKey = "SubLite.TerminalPlayCommand"
    private static let terminalPlayDidChangeNotification = Notification.Name("SubLite.TerminalPlayCommandDidChange")
    private static let terminalLiveCommandKey = "SubLite.TerminalLiveCommand"
    private static let terminalLiveDidChangeNotification = Notification.Name("SubLite.TerminalLiveCommandDidChange")
    private static let terminalMicCommandKey = "SubLite.TerminalMicCommand"
    private static let terminalMicDidChangeNotification = Notification.Name("SubLite.TerminalMicCommandDidChange")
    private static let terminalVoiceMuteCommandKey = "SubLite.TerminalVoiceMuteCommand"
    private static let terminalVoiceMuteDidChangeNotification = Notification.Name("SubLite.TerminalVoiceMuteCommandDidChange")
    private static let defaultVoiceMuteCommand = "/voice mute"
    private static let terminalVoiceStopCommandKey = "SubLite.TerminalVoiceStopCommand"
    private static let terminalVoiceStopDidChangeNotification = Notification.Name("SubLite.TerminalVoiceStopCommandDidChange")
    private static let defaultVoiceStopCommand = "/voice stop"

    static var terminalLiveCommand: String {
        get {
            UserDefaults.standard.string(forKey: terminalLiveCommandKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: terminalLiveCommandKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: terminalLiveCommandKey)
            }
            NotificationCenter.default.post(name: terminalLiveDidChangeNotification, object: nil)
        }
    }

    static var terminalMicCommand: String {
        get {
            UserDefaults.standard.string(forKey: terminalMicCommandKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: terminalMicCommandKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: terminalMicCommandKey)
            }
            NotificationCenter.default.post(name: terminalMicDidChangeNotification, object: nil)
        }
    }

    static var terminalVoiceMuteCommand: String {
        get {
            guard let raw = UserDefaults.standard.string(forKey: terminalVoiceMuteCommandKey) else {
                return defaultVoiceMuteCommand
            }
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed, forKey: terminalVoiceMuteCommandKey)
            NotificationCenter.default.post(name: terminalVoiceMuteDidChangeNotification, object: nil)
        }
    }

    static var terminalVoiceStopCommand: String {
        get {
            guard let raw = UserDefaults.standard.string(forKey: terminalVoiceStopCommandKey) else {
                return defaultVoiceStopCommand
            }
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed, forKey: terminalVoiceStopCommandKey)
            NotificationCenter.default.post(name: terminalVoiceStopDidChangeNotification, object: nil)
        }
    }

    static var terminalShortcutCommand: String {
        get {
            UserDefaults.standard.string(forKey: terminalShortcutCommandKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: terminalShortcutCommandKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: terminalShortcutCommandKey)
            }
            NotificationCenter.default.post(name: terminalShortcutDidChangeNotification, object: nil)
        }
    }

    static var terminalPlayCommand: String {
        get {
            UserDefaults.standard.string(forKey: terminalPlayCommandKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: terminalPlayCommandKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: terminalPlayCommandKey)
            }
            NotificationCenter.default.post(name: terminalPlayDidChangeNotification, object: nil)
        }
    }

    private var sessions: [TerminalSession] = []
    private var activeSessionIndex = -1
    private var nextSessionID = 1
    private var workingDirectory: URL?
    private(set) var fontSize: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "SubLite.TerminalFontSize")
        return saved > 0 ? min(36, max(9, CGFloat(saved))) : 12.5
    }()

    var onClose: (() -> Void)?
    var onSplitPane: (() -> Void)?
    var onDragStart: ((NSEvent) -> Void)? {
        get { header.onDragStart }
        set { header.onDragStart = newValue }
    }
    var onDragMoved: ((NSEvent) -> Void)? {
        get { header.onDragMoved }
        set { header.onDragMoved = newValue }
    }
    var onDragEnded: ((NSEvent) -> Void)? {
        get { header.onDragEnded }
        set { header.onDragEnded = newValue }
    }

    var terminalText: String {
        guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count else { return "" }
        return sessions[activeSessionIndex].canvas.currentText
    }

    static let ansi16: [NSColor] = [
        NSColor(hex: 0x282C34), // 0 Black
        NSColor(hex: 0xE06C75), // 1 Red
        NSColor(hex: 0x98C379), // 2 Green
        NSColor(hex: 0xE5C07B), // 3 Yellow
        NSColor(hex: 0x61AFEF), // 4 Blue
        NSColor(hex: 0xC678DD), // 5 Magenta
        NSColor(hex: 0x56B6C2), // 6 Cyan
        NSColor(hex: 0xABB2BF), // 7 White
        NSColor(hex: 0x5C6370), // 8 Bright Black
        NSColor(hex: 0xE06C75), // 9 Bright Red
        NSColor(hex: 0x98C379), // 10 Bright Green
        NSColor(hex: 0xE5C07B), // 11 Bright Yellow
        NSColor(hex: 0x61AFEF), // 12 Bright Blue
        NSColor(hex: 0xC678DD), // 13 Bright Magenta
        NSColor(hex: 0x56B6C2), // 14 Bright Cyan
        NSColor(hex: 0xFFFFFF)  // 15 Bright White
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.sidebarBg.cgColor
        LiquidGlassChrome.applyPaneStyle(self, cornerRadius: 10)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit {
        if let observer = shortcutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = playShortcutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = liveShortcutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = micShortcutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = voiceMuteShortcutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = voiceStopShortcutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        for s in sessions { s.stop() }
    }

    private func setupUI() {
        header.translatesAutoresizingMaskIntoConstraints = false
        header.onClick = { [weak self] in self?.focusTerminal() }

        grip.translatesAutoresizingMaskIntoConstraints = false
        grip.onDragMoved = { [weak self] event in self?.header.onDragMoved?(event) }
        grip.onDragEnded = { [weak self] event in self?.header.onDragEnded?(event) }

        tabsStack.orientation = .horizontal
        tabsStack.spacing = 4
        tabsStack.alignment = .centerY
        tabsStack.translatesAutoresizingMaskIntoConstraints = false

        playBtn = makeSymbolButton("play", action: #selector(playShortcutClicked), tooltip: "")
        playBtn.onRightClick = { [weak self] in self?.showPlayCommandEditor() }
        refreshPlayShortcutButton()
        playShortcutObserver = NotificationCenter.default.addObserver(
            forName: Self.terminalPlayDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshPlayShortcutButton()
        }

        agentBtn = makeSymbolButton("sparkles", action: #selector(agentShortcutClicked), tooltip: "")
        agentBtn.onRightClick = { [weak self] in self?.showAgentCommandEditor() }
        refreshAgentShortcutButton()
        shortcutObserver = NotificationCenter.default.addObserver(
            forName: Self.terminalShortcutDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshAgentShortcutButton()
        }

        liveBtn = makeSymbolButton("waveform", action: #selector(liveClicked), tooltip: "")
        liveBtn.onRightClick = { [weak self] in self?.showLiveCommandEditor() }
        refreshLiveShortcutButton()
        liveShortcutObserver = NotificationCenter.default.addObserver(
            forName: Self.terminalLiveDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshLiveShortcutButton()
        }

        micBtn = makeSymbolButton("mic", action: #selector(micClicked), tooltip: "")
        micBtn.onRightClick = { [weak self] in self?.showMicCommandEditor() }
        refreshMicShortcutButton()
        micShortcutObserver = NotificationCenter.default.addObserver(
            forName: Self.terminalMicDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshMicShortcutButton()
        }

        voiceMuteBtn = makeSymbolButton("speaker.slash", action: #selector(voiceMuteClicked), tooltip: "")
        voiceMuteBtn.onRightClick = { [weak self] in self?.showVoiceMuteCommandEditor() }
        refreshVoiceMuteShortcutButton()
        voiceMuteShortcutObserver = NotificationCenter.default.addObserver(
            forName: Self.terminalVoiceMuteDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshVoiceMuteShortcutButton()
        }

        voiceStopBtn = makeSymbolButton("stop.circle", action: #selector(voiceStopClicked), tooltip: "")
        voiceStopBtn.contentTintColor = NSColor(hex: 0xE06C75)
        voiceStopBtn.onRightClick = { [weak self] in self?.showVoiceStopCommandEditor() }
        refreshVoiceStopShortcutButton()
        voiceStopShortcutObserver = NotificationCenter.default.addObserver(
            forName: Self.terminalVoiceStopDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshVoiceStopShortcutButton()
        }

        controlsStack.orientation = .horizontal
        controlsStack.spacing = 6
        controlsStack.alignment = .centerY
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(playBtn)
        controlsStack.addArrangedSubview(agentBtn)
        controlsStack.addArrangedSubview(liveBtn)
        controlsStack.addArrangedSubview(micBtn)
        controlsStack.addArrangedSubview(voiceMuteBtn)
        controlsStack.addArrangedSubview(voiceStopBtn)

        let addBtn = makeSymbolButton("plus", action: #selector(addTerminalClicked), tooltip: "New Terminal Tab")
        let splitBtn = makeHeaderButton("Split", action: #selector(splitPaneClicked), tooltip: "New Parallel Terminal Pane")
        let killBtn = makeSymbolButton("trash", action: #selector(killActiveClicked), tooltip: "Kill Terminal")
        let clearBtn = makeHeaderButton("Clear", action: #selector(clearClicked), tooltip: "Clear Terminal")
        let closeBtn = makeSymbolButton("xmark", action: #selector(closeClicked), tooltip: "Close Terminal Pane")

        header.addSubview(grip)
        header.addSubview(tabsStack)
        header.addSubview(controlsStack)
        header.addSubview(addBtn)
        header.addSubview(splitBtn)
        header.addSubview(killBtn)
        header.addSubview(clearBtn)
        header.addSubview(closeBtn)

        contentHost.wantsLayer = true
        contentHost.layer?.masksToBounds = true
        contentHost.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentHost)
        addSubview(header)

        headerHeightConstraint = header.heightAnchor.constraint(equalToConstant: 30)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerHeightConstraint,

            grip.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 8),
            grip.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            tabsStack.leadingAnchor.constraint(equalTo: grip.trailingAnchor, constant: 6),
            tabsStack.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            tabsStack.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -8),

            closeBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            closeBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            clearBtn.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -6),
            clearBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            killBtn.trailingAnchor.constraint(equalTo: clearBtn.leadingAnchor, constant: -6),
            killBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            splitBtn.trailingAnchor.constraint(equalTo: killBtn.leadingAnchor, constant: -6),
            splitBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            addBtn.trailingAnchor.constraint(equalTo: splitBtn.leadingAnchor, constant: -6),
            addBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            controlsStack.trailingAnchor.constraint(equalTo: addBtn.leadingAnchor, constant: -6),
            controlsStack.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            contentHost.topAnchor.constraint(equalTo: header.bottomAnchor),
            contentHost.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentHost.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        updateVoiceControlsUI()
        updateHeaderScale()
    }

    private func makeHeaderButton(_ title: String, action: Selector, tooltip: String) -> HandCursorButton {
        let btn = HandCursorButton(title: title, target: self, action: action)
        btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20)
        btn.toolTip = tooltip
        btn.translatesAutoresizingMaskIntoConstraints = false
        headerTextButtons.append(btn)
        return btn
    }

    private func makeSymbolButton(_ symbolName: String, action: Selector, tooltip: String) -> HandCursorButton {
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
        let btn = HandCursorButton(image: img ?? NSImage(), target: self, action: action)
        btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20, circular: true)
        btn.toolTip = tooltip
        btn.translatesAutoresizingMaskIntoConstraints = false
        headerSymbolButtons.append((btn, symbolName))
        return btn
    }

    private func refreshPlayShortcutButton() {
        let cmd = Self.terminalPlayCommand
        if cmd.isEmpty {
            playBtn.toolTip = "Run Command in New Terminal (Click or Right-click to set command)"
        } else {
            playBtn.toolTip = "Run \"\(cmd)\" in New Terminal (Right-click to change command)"
        }
    }

    private func refreshAgentShortcutButton() {
        let cmd = Self.terminalShortcutCommand
        if cmd.isEmpty {
            agentBtn.toolTip = "Run AI Command in Terminal (Click or Right-click to set command)"
        } else {
            agentBtn.toolTip = "Run \"\(cmd)\" in Terminal (Right-click to change command)"
        }
    }

    private func refreshLiveShortcutButton() {
        let cmd = Self.terminalLiveCommand
        if cmd.isEmpty {
            liveBtn.toolTip = "Live Voice Command (Click or Right-click to set command)"
        } else {
            liveBtn.toolTip = "Run \"\(cmd)\" in Terminal (Right-click to change command)"
        }
    }

    private func refreshMicShortcutButton() {
        let cmd = Self.terminalMicCommand
        if cmd.isEmpty {
            micBtn.toolTip = "Voice Command — ⌘⇧V (Click or Right-click to set command)"
        } else {
            micBtn.toolTip = "Run \"\(cmd)\" in Terminal — ⌘⇧V (Right-click to change command)"
        }
    }

    private var activeVoiceState: VoiceToolbarState {
        get {
            guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count else { return .initial }
            return sessions[activeSessionIndex].voiceState
        }
        set {
            guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count else { return }
            sessions[activeSessionIndex].voiceState = newValue
            updateVoiceControlsUI()
        }
    }

    private var activeVoiceMuted: Bool {
        get {
            guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count else { return false }
            return sessions[activeSessionIndex].isVoiceMuted
        }
        set {
            guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count else { return }
            sessions[activeSessionIndex].isVoiceMuted = newValue
            updateVoiceControlsUI()
        }
    }

    private func updateVoiceControlsUI() {
        let state = activeVoiceState
        let muted = activeVoiceMuted

        playBtn.isHidden = false
        agentBtn.isHidden = false
        liveBtn.isHidden = (state != .aiReady)
        micBtn.isHidden = (state != .aiReady)
        voiceMuteBtn.isHidden = (state != .voiceActive)
        voiceStopBtn.isHidden = (state != .voiceActive)

        updateMuteButtonAppearance(muted: muted)
        refreshVoiceMuteShortcutButton()
    }

    private func updateMuteButtonAppearance(muted: Bool) {
        let symbolName = muted ? "speaker.slash.fill" : "speaker.slash"
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: muted ? "Unmute Voice" : "Mute Voice")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) {
            voiceMuteBtn.image = img
        }
        if #available(macOS 26.0, *) {
            if muted {
                voiceMuteBtn.tintProminence = .primary
                voiceMuteBtn.bezelColor = .systemGreen
                voiceMuteBtn.contentTintColor = .white
            } else {
                voiceMuteBtn.tintProminence = .none
                voiceMuteBtn.bezelColor = nil
                voiceMuteBtn.contentTintColor = nil
            }
        } else {
            if muted {
                voiceMuteBtn.bezelColor = .systemGreen
                voiceMuteBtn.contentTintColor = .systemGreen
            } else {
                voiceMuteBtn.bezelColor = nil
                voiceMuteBtn.contentTintColor = NSColor(white: 0.92, alpha: 1.0)
            }
        }
    }

    private func refreshVoiceMuteShortcutButton() {
        let cmd = Self.terminalVoiceMuteCommand
        let stateLabel = activeVoiceMuted ? "Unmute Voice" : "Mute Voice"
        if cmd.isEmpty {
            voiceMuteBtn.toolTip = "\(stateLabel) (Click or Right-click to set command)"
        } else {
            voiceMuteBtn.toolTip = "\(stateLabel) — \"\(cmd)\" (Right-click to change command)"
        }
    }

    private func refreshVoiceStopShortcutButton() {
        let cmd = Self.terminalVoiceStopCommand
        if cmd.isEmpty {
            voiceStopBtn.toolTip = "Stop Voice Command (Click or Right-click to set command)"
        } else {
            voiceStopBtn.toolTip = "Run \"\(cmd)\" in Terminal (Right-click to change command)"
        }
    }

    private func showPlayCommandEditor(runAfterSave: Bool = false) {
        showCommandEditor(
            title: "Run Command in New Terminal",
            placeholder: "e.g. npm run dev",
            initialCommand: Self.terminalPlayCommand,
            anchor: playBtn
        ) { [weak self] newCommand in
            Self.terminalPlayCommand = newCommand
            if runAfterSave {
                self?.playShortcutClicked()
            }
        }
    }

    private func showAgentCommandEditor(runAfterSave: Bool = false) {
        showCommandEditor(
            title: "AI Shortcut Command",
            placeholder: "e.g. claude or agy init",
            initialCommand: Self.terminalShortcutCommand,
            anchor: agentBtn
        ) { [weak self] newCommand in
            Self.terminalShortcutCommand = newCommand
            if runAfterSave {
                self?.agentShortcutClicked()
            }
        }
    }

    func showLiveCommandEditor(runAfterSave: Bool = false) {
        showCommandEditor(
            title: "Live Voice Command",
            placeholder: "e.g. /voice live",
            initialCommand: Self.terminalLiveCommand,
            anchor: liveBtn
        ) { [weak self] newCommand in
            Self.terminalLiveCommand = newCommand
            if runAfterSave {
                self?.liveClicked()
            }
        }
    }

    func showMicCommandEditor(runAfterSave: Bool = false) {
        showCommandEditor(
            title: "Mic Shortcut Command",
            placeholder: "e.g. /voice or /voice dictate",
            initialCommand: Self.terminalMicCommand,
            anchor: micBtn
        ) { [weak self] newCommand in
            Self.terminalMicCommand = newCommand
            if runAfterSave {
                self?.micClicked()
            }
        }
    }

    func showVoiceMuteCommandEditor(runAfterSave: Bool = false) {
        showCommandEditor(
            title: "Mute Voice Command",
            placeholder: "e.g. /voice mute",
            initialCommand: Self.terminalVoiceMuteCommand,
            anchor: voiceMuteBtn
        ) { [weak self] newCommand in
            Self.terminalVoiceMuteCommand = newCommand
            if runAfterSave {
                self?.voiceMuteClicked()
            }
        }
    }

    func showVoiceStopCommandEditor(runAfterSave: Bool = false) {
        showCommandEditor(
            title: "Stop Voice Command",
            placeholder: "e.g. /voice stop",
            initialCommand: Self.terminalVoiceStopCommand,
            anchor: voiceStopBtn
        ) { [weak self] newCommand in
            Self.terminalVoiceStopCommand = newCommand
            if runAfterSave {
                self?.voiceStopClicked()
            }
        }
    }

    private func showCommandEditor(
        title: String,
        placeholder: String,
        initialCommand: String,
        anchor: NSView,
        onSave: @escaping (String) -> Void
    ) {
        if let existing = commandEditorPopover, existing.isShown {
            existing.performClose(nil)
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentViewController = TerminalCommandEditorViewController(
            titleText: title,
            placeholder: placeholder,
            initialCommand: initialCommand,
            onSave: { [weak popover] newCommand in
                onSave(newCommand)
                popover?.performClose(nil)
            },
            onCancel: { [weak popover] in
                popover?.performClose(nil)
            }
        )
        commandEditorPopover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func focusTerminal() {
        guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count else { return }
        window?.makeFirstResponder(sessions[activeSessionIndex].canvas)
    }

    func ensureStarted(in directory: URL?) {
        if let dir = directory {
            workingDirectory = dir
        }
        if sessions.isEmpty {
            addNewSession()
        }
    }

    func openSession(in directory: URL) {
        workingDirectory = directory
        addNewSession()
    }

    func setWorkingDirectory(_ directory: URL) {
        workingDirectory = directory
        if activeSessionIndex >= 0 && activeSessionIndex < sessions.count {
            let s = sessions[activeSessionIndex]
            if s.isStarted {
                let escaped = directory.path.replacingOccurrences(of: "'", with: "'\\''")
                if let data = "cd '\(escaped)'\r".data(using: .utf8) {
                    s.write(data)
                }
            }
        }
    }

    func zoomIn() {
        setFontSize(fontSize + 1)
    }

    func zoomOut() {
        setFontSize(fontSize - 1)
    }

    func resetZoom() {
        setFontSize(Self.defaultFontSize)
    }

    private var headerScale: CGFloat {
        min(2.0, max(0.85, fontSize / Self.defaultFontSize))
    }

    private func updateHeaderScale() {
        let scale = headerScale
        let buttonHeight = round(20 * scale)
        let buttonFontSize = (10.5 * scale * 2).rounded() / 2
        let symbolPointSize = (10 * scale * 2).rounded() / 2
        headerHeightConstraint.constant = max(26, buttonHeight + 10)
        for entry in headerSymbolButtons {
            entry.button.updateLiquidGlassSize(
                fontSize: buttonFontSize,
                fixedHeight: buttonHeight,
                circular: true,
                symbolName: entry.symbol,
                symbolPointSize: symbolPointSize
            )
        }
        for btn in headerTextButtons {
            btn.updateLiquidGlassSize(
                fontSize: buttonFontSize,
                fixedHeight: buttonHeight,
                circular: false
            )
        }
        for case let tabBtn as NSButton in tabsStack.arrangedSubviews {
            let isActive = tabBtn.tag == activeSessionIndex
            tabBtn.font = NSFont.monospacedSystemFont(ofSize: buttonFontSize, weight: isActive ? .semibold : .regular)
        }
    }

    func setFontSize(_ newSize: CGFloat) {
        let clamped = min(36, max(9, newSize))
        guard clamped != fontSize else { return }
        fontSize = clamped
        UserDefaults.standard.set(Double(clamped), forKey: Self.fontSizeKey)
        for session in sessions {
            session.canvas.setFontSize(clamped)
        }
        updateHeaderScale()
    }

    @discardableResult
    func addNewSession() -> Int {
        let session = TerminalSession(id: nextSessionID, workingDirectory: workingDirectory)
        nextSessionID += 1

        session.canvas.translatesAutoresizingMaskIntoConstraints = false
        session.canvas.setFontSize(fontSize)
        session.canvas.onSendBytes = { [weak session] data in session?.write(data) }
        session.canvas.onClear = { [weak session] in session?.write(Data([0x0C])) }
        session.canvas.onResizeGrid = { [weak session] cols, rows in session?.resize(cols: cols, rows: rows) }

        sessions.append(session)
        selectSession(at: sessions.count - 1)
        session.start()
        focusTerminal()
        return sessions.count - 1
    }

    private func selectSession(at index: Int) {
        guard index >= 0 && index < sessions.count else { return }
        activeSessionIndex = index

        for sub in contentHost.subviews { sub.removeFromSuperview() }
        let canvas = sessions[index].canvas
        canvas.wantsLayer = true
        contentHost.addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: contentHost.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
        ])
        rebuildTabsUI()
        updateVoiceControlsUI()
        focusTerminal()
    }

    private func rebuildTabsUI() {
        for v in tabsStack.arrangedSubviews {
            tabsStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let tabFontSize = (10.5 * headerScale * 2).rounded() / 2
        for (idx, session) in sessions.enumerated() {
            let isActive = (idx == activeSessionIndex)
            let btn = HandCursorButton(title: " \(session.title) ", target: self, action: #selector(tabClicked(_:)))
            btn.tag = idx
            btn.isBordered = false
            btn.font = NSFont.monospacedSystemFont(ofSize: tabFontSize, weight: isActive ? .semibold : .regular)
            btn.contentTintColor = isActive ? NSColor.white : Theme.gutterText
            tabsStack.addArrangedSubview(btn)
        }
    }

    func sendInput(_ str: String) {
        guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count,
              let data = str.data(using: .utf8) else { return }
        sessions[activeSessionIndex].write(data)
    }

    @objc private func tabClicked(_ sender: NSButton) {
        selectSession(at: sender.tag)
    }

    func triggerMicShortcut() {
        micClicked()
    }

    @objc private func playShortcutClicked() {
        let cmd = Self.terminalPlayCommand
        guard !cmd.isEmpty else {
            showPlayCommandEditor(runAfterSave: true)
            return
        }
        addNewSession()
        sendInput("\(cmd)\r")
        focusTerminal()
    }

    @objc private func agentShortcutClicked() {
        let cmd = Self.terminalShortcutCommand
        guard !cmd.isEmpty else {
            showAgentCommandEditor(runAfterSave: true)
            return
        }
        sendInput("\(cmd)\r")
        if activeSessionIndex >= 0 && activeSessionIndex < sessions.count {
            sessions[activeSessionIndex].isVoiceMuted = false
            sessions[activeSessionIndex].voiceState = .aiReady
            updateVoiceControlsUI()
        }
        focusTerminal()
    }

    @objc private func liveClicked() {
        let cmd = Self.terminalLiveCommand
        guard !cmd.isEmpty else {
            showLiveCommandEditor(runAfterSave: true)
            return
        }
        sendInput("\(cmd)\r")
        if activeSessionIndex >= 0 && activeSessionIndex < sessions.count {
            sessions[activeSessionIndex].isVoiceMuted = false
            sessions[activeSessionIndex].voiceState = .voiceActive
            updateVoiceControlsUI()
        }
        focusTerminal()
    }

    @objc private func micClicked() {
        let cmd = Self.terminalMicCommand
        guard !cmd.isEmpty else {
            showMicCommandEditor(runAfterSave: true)
            return
        }
        sendInput("\(cmd)\r")
        if activeSessionIndex >= 0 && activeSessionIndex < sessions.count {
            sessions[activeSessionIndex].isVoiceMuted = false
            sessions[activeSessionIndex].voiceState = .voiceActive
            updateVoiceControlsUI()
        }
        focusTerminal()
    }

    @objc private func voiceMuteClicked() {
        let cmd = Self.terminalVoiceMuteCommand
        guard !cmd.isEmpty else {
            showVoiceMuteCommandEditor(runAfterSave: true)
            return
        }
        sendInput("\(cmd)\r")
        activeVoiceMuted.toggle()
        focusTerminal()
    }

    @objc private func voiceStopClicked() {
        let cmd = Self.terminalVoiceStopCommand
        guard !cmd.isEmpty else {
            showVoiceStopCommandEditor(runAfterSave: true)
            return
        }
        sendInput("\(cmd)\r")
        if activeSessionIndex >= 0 && activeSessionIndex < sessions.count {
            sessions[activeSessionIndex].isVoiceMuted = false
            sessions[activeSessionIndex].voiceState = .aiReady
            updateVoiceControlsUI()
        }
        focusTerminal()
    }

    @objc private func addTerminalClicked() {
        addNewSession()
    }

    @objc private func splitPaneClicked() {
        onSplitPane?()
    }

    func stopAllSessions() {
        for s in sessions { s.stop() }
        sessions.removeAll()
        activeSessionIndex = -1
    }

    @objc private func killActiveClicked() {
        guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count else { return }
        let targetSession = sessions[activeSessionIndex]

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.icon = NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete Terminal")
        alert.messageText = "Delete \"\(targetSession.title)\"?"
        alert.informativeText = "This will terminate the running process in this terminal."

        let deleteButton = alert.addButton(withTitle: "Delete")
        if #available(macOS 11.0, *) {
            deleteButton.hasDestructiveAction = true
        }
        alert.addButton(withTitle: "Cancel")

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self else { return }
            guard response == .alertFirstButtonReturn else {
                self.focusTerminal()
                return
            }
            self.killSession(targetSession)
        }

        if let window = self.window {
            alert.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    private func killSession(_ targetSession: TerminalSession) {
        guard let idx = sessions.firstIndex(where: { $0 === targetSession }) else { return }
        let wasActive = (idx == activeSessionIndex)
        targetSession.stop()
        sessions.remove(at: idx)
        if sessions.isEmpty {
            activeSessionIndex = -1
            for sub in contentHost.subviews { sub.removeFromSuperview() }
            rebuildTabsUI()
            updateVoiceControlsUI()
            onClose?()
        } else {
            let nextIdx: Int
            if wasActive {
                nextIdx = min(idx, sessions.count - 1)
            } else if idx < activeSessionIndex {
                nextIdx = activeSessionIndex - 1
            } else {
                nextIdx = activeSessionIndex
            }
            selectSession(at: nextIdx)
        }
    }

    @objc private func clearClicked() {
        guard activeSessionIndex >= 0 && activeSessionIndex < sessions.count else { return }
        sessions[activeSessionIndex].canvas.clearAll()
        sessions[activeSessionIndex].write(Data([0x0C]))
        focusTerminal()
    }

    @objc private func closeClicked() {
        onClose?()
    }
}

private final class TerminalCommandEditorViewController: NSViewController, NSTextFieldDelegate {
    private let titleText: String
    private let placeholder: String
    private let initialCommand: String
    private let onSave: (String) -> Void
    private let onCancel: () -> Void
    private let textField = NSTextField()

    init(
        titleText: String = "Terminal Shortcut Command",
        placeholder: String = "e.g. agy init",
        initialCommand: String,
        onSave: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.titleText = titleText
        self.placeholder = placeholder
        self.initialCommand = initialCommand
        self.onSave = onSave
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 92))

        let titleLabel = NSTextField(labelWithString: titleText)
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = NSColor(white: 0.9, alpha: 1.0)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        textField.stringValue = initialCommand
        textField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textField.placeholderString = placeholder
        textField.bezelStyle = .roundedBezel
        textField.delegate = self
        textField.target = self
        textField.action = #selector(saveClicked)
        textField.translatesAutoresizingMaskIntoConstraints = false

        let hintLabel = NSTextField(labelWithString: "Enter to save · Esc to cancel")
        hintLabel.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        hintLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveClicked))
        saveButton.bezelStyle = .rounded
        saveButton.controlSize = .small
        saveButton.keyEquivalent = "\r"
        saveButton.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(titleLabel)
        container.addSubview(textField)
        container.addSubview(hintLabel)
        container.addSubview(saveButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),

            textField.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            textField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            textField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),

            hintLabel.topAnchor.constraint(equalTo: textField.bottomAnchor, constant: 8),
            hintLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            hintLabel.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),

            saveButton.topAnchor.constraint(equalTo: textField.bottomAnchor, constant: 6),
            saveButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            saveButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10)
        ])

        self.view = container
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(textField)
        textField.currentEditor()?.selectAll(nil)
    }

    @objc private func saveClicked() {
        let trimmed = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            onSave(trimmed)
        } else {
            onCancel()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel()
            return true
        }
        return false
    }
}
