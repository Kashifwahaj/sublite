import AppKit
import Darwin

private final class TerminalTextView: NSTextView {
    var onSendBytes: ((Data) -> Void)?
    var onClear: (() -> Void)?
    var onResizeGrid: ((UInt16, UInt16) -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        notifyGridSize()
    }

    func notifyGridSize() {
        guard let font = self.font else { return }
        let charWidth = max(6.0, ("M" as NSString).size(withAttributes: [.font: font]).width)
        let lineHeight = max(12.0, ceil(font.ascender - font.descender + font.leading + 2))
        let cols = UInt16(max(20, Int((bounds.width - 16) / charWidth)))
        let rows = UInt16(max(4, Int((bounds.height - 12) / lineHeight)))
        onResizeGrid?(cols, rows)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command) {
            if let chars = event.charactersIgnoringModifiers?.lowercased() {
                if chars == "c" { copy(nil); return }
                if chars == "v" { pasteToPTY(); return }
                if chars == "k" { onClear?(); return }
            }
            super.keyDown(with: event)
            return
        }

        if flags.contains(.control), let chars = event.charactersIgnoringModifiers?.lowercased(),
           let scalar = chars.unicodeScalars.first {
            let v = scalar.value
            if v >= 97 && v <= 122 { // a-z -> 1..26
                sendByte(UInt8(v - 96))
                return
            }
            if v == 91 { sendByte(0x1B); return } // Ctrl+[
            if v == 92 { sendByte(0x1C); return } // Ctrl+\
            if v == 93 { sendByte(0x1D); return } // Ctrl+]
        }

        switch event.keyCode {
        case 36, 76: sendString("\r"); return      // Return / Enter
        case 51: sendByte(0x7F); return            // Backspace
        case 117: sendString("\u{1B}[3~"); return  // Forward Delete
        case 48: sendString("\t"); return          // Tab
        case 53: sendByte(0x1B); return            // Escape
        case 126: sendString("\u{1B}[A"); return   // Up
        case 125: sendString("\u{1B}[B"); return   // Down
        case 124: sendString("\u{1B}[C"); return   // Right
        case 123: sendString("\u{1B}[D"); return   // Left
        case 115: sendString("\u{1B}[H"); return   // Home
        case 119: sendString("\u{1B}[F"); return   // End
        case 116: sendString("\u{1B}[5~"); return  // PageUp
        case 121: sendString("\u{1B}[6~"); return  // PageDown
        default: break
        }

        if let chars = event.characters, !chars.isEmpty {
            sendString(chars)
        }
    }

    override func paste(_ sender: Any?) {
        pasteToPTY()
    }

    private func pasteToPTY() {
        if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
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
}

final class TerminalView: NSView {
    private let scrollView = NSScrollView()
    private let textView = TerminalTextView(usingTextLayoutManager: false)
    private let titleLabel = NSTextField(labelWithString: "TERMINAL  (zsh)")

    private let termFont = NSFont(name: "SF Mono", size: 12) ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private var masterFD: Int32 = -1
    private var childPID: pid_t = 0
    private var readSource: DispatchSourceRead?
    private let ioQueue = DispatchQueue(label: "sublite.terminal.io")
    private var pendingUTF8 = Data()

    // Terminal state
    private var currentFG: NSColor = Theme.text
    private var currentBold = false
    private var cursorOffset: Int = 0 // UTF-16 offset in textStorage
    private var workingDirectory: URL?
    private var isStarted = false

    var onClose: (() -> Void)?

    private static let ansi16: [NSColor] = [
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
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit {
        stopSession()
    }

    private func setupUI() {
        let header = NSView()
        header.wantsLayer = true
        header.layer?.backgroundColor = Theme.statusBg.cgColor
        header.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        titleLabel.textColor = Theme.gutterText
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let clearBtn = makeHeaderButton("Clear", action: #selector(clearClicked))
        let restartBtn = makeHeaderButton("Restart", action: #selector(restartClicked))
        let closeBtn = makeHeaderButton("✕", action: #selector(closeClicked))

        header.addSubview(titleLabel)
        header.addSubview(clearBtn)
        header.addSubview(restartBtn)
        header.addSubview(closeBtn)

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.backgroundColor = Theme.sidebarBg
        textView.textColor = Theme.text
        textView.font = termFont
        textView.textContainerInset = NSSize(width: 8, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.onSendBytes = { [weak self] data in self?.writeToPTY(data) }
        textView.onClear = { [weak self] in self?.clearScreen() }
        textView.onResizeGrid = { [weak self] cols, rows in self?.resizePTY(cols: cols, rows: rows) }

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Theme.sidebarBg
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(header)
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 26),

            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            closeBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            closeBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            restartBtn.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -6),
            restartBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            clearBtn.trailingAnchor.constraint(equalTo: restartBtn.leadingAnchor, constant: -6),
            clearBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func makeHeaderButton(_ title: String, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .rounded
        btn.controlSize = .mini
        btn.font = NSFont.systemFont(ofSize: 10)
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }

    func focusTerminal() {
        window?.makeFirstResponder(textView)
    }

    func ensureStarted(in directory: URL?) {
        if let dir = directory {
            workingDirectory = dir
            titleLabel.stringValue = "TERMINAL  —  \(dir.lastPathComponent)"
        }
        guard !isStarted else { return }
        startSession()
    }

    func setWorkingDirectory(_ directory: URL) {
        workingDirectory = directory
        titleLabel.stringValue = "TERMINAL  —  \(directory.lastPathComponent)"
        if isStarted {
            let escaped = directory.path.replacingOccurrences(of: "'", with: "'\\''")
            if let data = "cd '\(escaped)'\r".data(using: .utf8) {
                writeToPTY(data)
            }
        }
    }

    func startSession() {
        stopSession()
        clearScreen()
        isStarted = true

        var ws = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        var fd: Int32 = -1
        let pid = forkpty(&fd, nil, nil, &ws)

        if pid < 0 {
            appendOutput("Failed to start terminal PTY.\n")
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
        textView.notifyGridSize()
    }

    func stopSession() {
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

    private func writeToPTY(_ data: Data) {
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

    private func resizePTY(cols: UInt16, rows: UInt16) {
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
            // Decode valid UTF-8 prefix, keeping incomplete trailing bytes for next read
            let (decoded, remainder) = decodeUTF8Prefix(pendingUTF8)
            pendingUTF8 = remainder
            if !decoded.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    self?.appendOutput(decoded)
                }
            }
        } else if n == 0 {
            DispatchQueue.main.async { [weak self] in
                self?.appendOutput("\n[Process exited]\n")
                self?.isStarted = false
            }
        }
    }

    private func decodeUTF8Prefix(_ data: Data) -> (String, Data) {
        if let str = String(data: data, encoding: .utf8) {
            return (str, Data())
        }
        // Trim up to 3 trailing bytes in case a multi-byte UTF-8 sequence was split
        for trim in 1...min(3, data.count) {
            let prefix = data.prefix(data.count - trim)
            if let str = String(data: prefix, encoding: .utf8) {
                return (str, data.suffix(trim))
            }
        }
        return (String(decoding: data, as: UTF8.self), Data())
    }

    // MARK: - Minimal ANSI/VT100 Parser
    private func appendOutput(_ text: String) {
        guard let storage = textView.textStorage else { return }
        storage.beginEditing()

        var i = text.startIndex
        var plainStart = i

        func flushPlain(upTo end: String.Index) {
            guard plainStart < end else { return }
            insertText(String(text[plainStart..<end]), into: storage)
        }

        while i < text.endIndex {
            let ch = text[i]
            if ch == "\u{1B}" {
                flushPlain(upTo: i)
                let next = text.index(after: i)
                if next < text.endIndex {
                    let kind = text[next]
                    if kind == "[" { // CSI
                        var j = text.index(after: next)
                        while j < text.endIndex {
                            let c = text[j].asciiValue ?? 0
                            if c >= 0x40 && c <= 0x7E {
                                let params = String(text[text.index(after: next)..<j])
                                handleCSI(params: params, command: text[j], storage: storage)
                                i = text.index(after: j)
                                plainStart = i
                                break
                            }
                            j = text.index(after: j)
                        }
                        if j == text.endIndex {
                            i = j
                            plainStart = i
                        }
                        continue
                    } else if kind == "]" { // OSC (window title etc.) -> skip until BEL or ST
                        var j = text.index(after: next)
                        while j < text.endIndex {
                            if text[j] == "\u{07}" {
                                j = text.index(after: j)
                                break
                            }
                            if text[j] == "\u{1B}" {
                                let st = text.index(after: j)
                                if st < text.endIndex && text[st] == "\\" {
                                    j = text.index(after: st)
                                    break
                                }
                            }
                            j = text.index(after: j)
                        }
                        i = j
                        plainStart = i
                        continue
                    } else if kind == "(" || kind == ")" { // Charset designation
                        let after = text.index(after: next)
                        i = after < text.endIndex ? text.index(after: after) : after
                        plainStart = i
                        continue
                    }
                }
                i = next < text.endIndex ? text.index(after: next) : next
                plainStart = i
            } else if ch == "\r" {
                flushPlain(upTo: i)
                let next = text.index(after: i)
                if next < text.endIndex && text[next] == "\n" {
                    insertText("\n", into: storage)
                    i = text.index(after: next)
                } else {
                    moveCursorToLineStart(in: storage)
                    i = next
                }
                plainStart = i
            } else if ch == "\u{08}" { // Backspace
                flushPlain(upTo: i)
                let lineStart = currentLineStart(in: storage)
                if cursorOffset > lineStart {
                    cursorOffset -= 1
                }
                i = text.index(after: i)
                plainStart = i
            } else if ch == "\u{07}" { // Bell
                flushPlain(upTo: i)
                i = text.index(after: i)
                plainStart = i
            } else {
                i = text.index(after: i)
            }
        }

        flushPlain(upTo: text.endIndex)

        // Bound scrollback memory (~250K chars)
        let maxChars = 250_000
        if storage.length > maxChars {
            let trimCount = storage.length - 200_000
            storage.deleteCharacters(in: NSRange(location: 0, length: trimCount))
            cursorOffset = max(0, cursorOffset - trimCount)
        }

        storage.endEditing()
        textView.scrollToEndOfDocument(nil)
    }

    private func currentAttrs() -> [NSAttributedString.Key: Any] {
        let font = currentBold
            ? NSFont.monospacedSystemFont(ofSize: termFont.pointSize, weight: .bold)
            : termFont
        return [
            .foregroundColor: currentFG,
            .font: font
        ]
    }

    private func insertText(_ str: String, into storage: NSTextStorage) {
        guard !str.isEmpty else { return }
        let attrStr = NSAttributedString(string: str, attributes: currentAttrs())
        let nsLen = attrStr.length

        if cursorOffset >= storage.length {
            storage.append(attrStr)
            cursorOffset = storage.length
            return
        }

        // Overwrite characters on current line up to '\n', then insert remainder
        let nsText = storage.string as NSString
        var lineEnd = cursorOffset
        while lineEnd < nsText.length && nsText.character(at: lineEnd) != 0x0A {
            lineEnd += 1
        }

        if !str.contains("\n") && cursorOffset < lineEnd {
            let overwriteLen = min(nsLen, lineEnd - cursorOffset)
            storage.replaceCharacters(in: NSRange(location: cursorOffset, length: overwriteLen), with: attrStr)
            cursorOffset += nsLen
        } else {
            storage.insert(attrStr, at: cursorOffset)
            cursorOffset += nsLen
        }
    }

    private func currentLineStart(in storage: NSTextStorage) -> Int {
        let nsText = storage.string as NSString
        var pos = min(cursorOffset, nsText.length)
        while pos > 0 && nsText.character(at: pos - 1) != 0x0A {
            pos -= 1
        }
        return pos
    }

    private func moveCursorToLineStart(in storage: NSTextStorage) {
        cursorOffset = currentLineStart(in: storage)
    }

    private func handleCSI(params: String, command: Character, storage: NSTextStorage) {
        switch command {
        case "m":
            applySGR(params)
        case "K":
            let mode = Int(params) ?? 0
            let nsText = storage.string as NSString
            let lineStart = currentLineStart(in: storage)
            var lineEnd = cursorOffset
            while lineEnd < nsText.length && nsText.character(at: lineEnd) != 0x0A {
                lineEnd += 1
            }
            if mode == 0 && cursorOffset < lineEnd {
                storage.deleteCharacters(in: NSRange(location: cursorOffset, length: lineEnd - cursorOffset))
            } else if mode == 1 && cursorOffset > lineStart {
                let len = cursorOffset - lineStart
                storage.replaceCharacters(in: NSRange(location: lineStart, length: len), with: String(repeating: " ", count: len))
            } else if mode == 2 && lineEnd > lineStart {
                storage.deleteCharacters(in: NSRange(location: lineStart, length: lineEnd - lineStart))
                cursorOffset = lineStart
            }
        case "J":
            let mode = Int(params) ?? 0
            if mode == 2 || mode == 3 {
                storage.setAttributedString(NSAttributedString())
                cursorOffset = 0
            }
        case "C":
            let n = max(1, Int(params) ?? 1)
            cursorOffset = min(storage.length, cursorOffset + n)
        case "D":
            let n = max(1, Int(params) ?? 1)
            cursorOffset = max(currentLineStart(in: storage), cursorOffset - n)
        case "G":
            let col = max(1, Int(params) ?? 1)
            cursorOffset = min(storage.length, currentLineStart(in: storage) + col - 1)
        default:
            break
        }
    }

    private func applySGR(_ params: String) {
        if params.isEmpty {
            currentFG = Theme.text
            currentBold = false
            return
        }
        let codes = params.split(separator: ";").compactMap { Int($0) }
        var idx = 0
        while idx < codes.count {
            let code = codes[idx]
            switch code {
            case 0:
                currentFG = Theme.text
                currentBold = false
            case 1:
                currentBold = true
            case 22:
                currentBold = false
            case 30...37:
                currentFG = Self.ansi16[code - 30]
            case 39:
                currentFG = Theme.text
            case 90...97:
                currentFG = Self.ansi16[code - 90 + 8]
            case 38:
                if idx + 2 < codes.count && codes[idx + 1] == 5 {
                    currentFG = color256(codes[idx + 2])
                    idx += 2
                } else if idx + 4 < codes.count && codes[idx + 1] == 2 {
                    currentFG = NSColor(
                        srgbRed: CGFloat(codes[idx + 2]) / 255.0,
                        green: CGFloat(codes[idx + 3]) / 255.0,
                        blue: CGFloat(codes[idx + 4]) / 255.0,
                        alpha: 1.0
                    )
                    idx += 4
                }
            default:
                break
            }
            idx += 1
        }
    }

    private func color256(_ n: Int) -> NSColor {
        if n < 16 { return Self.ansi16[max(0, n)] }
        if n >= 232 {
            let gray = CGFloat(8 + (n - 232) * 10) / 255.0
            return NSColor(srgbRed: gray, green: gray, blue: gray, alpha: 1.0)
        }
        let v = n - 16
        let r = CGFloat((v / 36) * 51) / 255.0
        let g = CGFloat(((v / 6) % 6) * 51) / 255.0
        let b = CGFloat((v % 6) * 51) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    func clearScreen() {
        textView.textStorage?.setAttributedString(NSAttributedString())
        cursorOffset = 0
    }

    @objc private func clearClicked() {
        clearScreen()
        writeToPTY(Data([0x0C])) // Ctrl+L to redraw prompt
    }

    @objc private func restartClicked() {
        startSession()
        focusTerminal()
    }

    @objc private func closeClicked() {
        onClose?()
    }
}
