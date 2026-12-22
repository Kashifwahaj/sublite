import AppKit
import XCTest
@testable import SubLiteCore

final class TerminalWebViewAndEditorTests: XCTestCase {
    private var tempDirs: [URL] = []
    private var defaultsGuard: StandardDefaultsGuard!

    override func setUp() {
        super.setUp()
        TestSupport.ensureAppInitialized()
        defaultsGuard = StandardDefaultsGuard(keys: [
            "SubLite.TerminalFontSize",
            "SubLite.TerminalShortcutCommand",
            "SubLite.TerminalPlayCommand",
            "SubLite.TerminalLiveCommand",
            "SubLite.TerminalMicCommand",
            "SubLite.TerminalVoiceMuteCommand",
            "SubLite.TerminalVoiceStopCommand",
            "SubLite.WordWrapEnabled",
            "SubLite.EditorFontSize",
            "SubLite.SidebarFontSize",
            "SubLite.AutoSaveEnabled",
            "SubLite.BottomBarHidden"
        ])
    }

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        defaultsGuard.restore()
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let dir = try TestSupport.makeTemporaryDirectory(prefix: "SubLiteTermEditorTests")
        tempDirs.append(dir)
        return dir
    }

    // MARK: - ScrollbackRingBuffer

    func testScrollbackRingBufferWrapsAndClearsCorrectly() {
        var ring = ScrollbackRingBuffer(capacity: 3)
        XCTAssertEqual(ring.count, 0)
        XCTAssertTrue(ring.orderedRows().isEmpty)

        func row(_ ch: Character) -> [TerminalCell] { [TerminalCell(ch: ch)] }

        ring.append(row("A"))
        ring.append(row("B"))
        XCTAssertEqual(ring.orderedRows().map { $0[0].ch }, ["A", "B"])

        ring.append(row("C"))
        ring.append(row("D"))
        ring.append(row("E"))
        XCTAssertEqual(ring.count, 3)
        XCTAssertEqual(ring.orderedRows().map { $0[0].ch }, ["C", "D", "E"])
        XCTAssertEqual(ring[0][0].ch, "C")
        XCTAssertEqual(ring[2][0].ch, "E")

        ring.removeAll()
        XCTAssertEqual(ring.count, 0)
        XCTAssertTrue(ring.orderedRows().isEmpty)
    }

    // MARK: - TerminalCanvasView VT100/ANSI & Keyboard

    func testTerminalCanvasBasicTextTabsBackspaceAndWrap() {
        let canvas = TerminalCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        canvas.feed("abc\u{08}X\tZ\r\nnext")

        XCTAssertEqual(canvas.screen[0][0].ch, "a")
        XCTAssertEqual(canvas.screen[0][1].ch, "b")
        XCTAssertEqual(canvas.screen[0][2].ch, "X")
        XCTAssertEqual(canvas.screen[0][8].ch, "Z")
        XCTAssertEqual(canvas.cursorRow, 1)
        XCTAssertEqual(canvas.cursorCol, 4)
        XCTAssertTrue(canvas.currentText.contains("abX     Z\nnext"))
    }

    func testTerminalCanvasCSICursorEraseScrollRegionAndAltScreen() {
        let canvas = TerminalCanvasView(frame: .zero)
        XCTAssertEqual(canvas.cols, 80)
        XCTAssertEqual(canvas.rows, 24)

        // OSC window title should be ignored without affecting grid
        canvas.feed("\u{1B}]0;My Shell\u{07}")
        canvas.feed("Hello World")
        // Move cursor to col 7 (1-based), erase to end of line
        canvas.feed("\u{1B}[1;7H\u{1B}[K")
        XCTAssertEqual(String(canvas.screen[0].prefix(11).map(\.ch)), "Hello      ")

        // Insert & delete characters
        canvas.feed("\u{1B}[1;1H\u{1B}[2P") // delete 2 chars -> "llo"
        XCTAssertEqual(String(canvas.screen[0].prefix(3).map(\.ch)), "llo")
        canvas.feed("\u{1B}[2@He") // insert 2 spaces and write "He" -> "Hello"
        XCTAssertEqual(String(canvas.screen[0].prefix(5).map(\.ch)), "Hello")

        // Alt screen saves and restores main screen & cursor
        canvas.feed("\u{1B}[?1049h")
        XCTAssertTrue(canvas.isAltScreen)
        XCTAssertEqual(canvas.screen[0][0].ch, " ")
        canvas.feed("ALT")
        XCTAssertEqual(String(canvas.screen[0].prefix(3).map(\.ch)), "ALT")

        canvas.feed("\u{1B}[?1049l")
        XCTAssertFalse(canvas.isAltScreen)
        XCTAssertEqual(String(canvas.screen[0].prefix(5).map(\.ch)), "Hello")

        // Cursor visibility & bracketed paste
        canvas.feed("\u{1B}[?25l\u{1B}[?2004h")
        XCTAssertFalse(canvas.cursorVisible)
        XCTAssertTrue(canvas.bracketedPaste)
        canvas.feed("\u{1B}[?25h\u{1B}[?2004l")
        XCTAssertTrue(canvas.cursorVisible)
        XCTAssertFalse(canvas.bracketedPaste)
    }

    func testTerminalCanvasSGRColorsAndInverseVideo() {
        let canvas = TerminalCanvasView(frame: .zero)
        canvas.feed("\u{1B}[1;31;44mR\u{1B}[7mI\u{1B}[0mN")

        let cellR = canvas.screen[0][0]
        XCTAssertEqual(cellR.ch, "R")
        XCTAssertTrue(cellR.bold)
        XCTAssertEqual(cellR.fg, TerminalView.ansi16[1])
        XCTAssertEqual(cellR.bg, TerminalView.ansi16[4])

        // Inverse swaps fg/bg
        let cellI = canvas.screen[0][1]
        XCTAssertEqual(cellI.ch, "I")
        XCTAssertEqual(cellI.fg, TerminalView.ansi16[4])
        XCTAssertEqual(cellI.bg, TerminalView.ansi16[1])

        // Reset restores defaults
        let cellN = canvas.screen[0][2]
        XCTAssertEqual(cellN.ch, "N")
        XCTAssertFalse(cellN.bold)
        XCTAssertEqual(cellN.fg, Theme.text)
        XCTAssertNil(cellN.bg)

        // 24-bit RGB foreground
        canvas.feed("\u{1B}[38;2;12;34;56mT")
        let cellT = canvas.screen[0][3]
        let srgb = cellT.fg.usingColorSpace(.sRGB)!
        XCTAssertEqual(srgb.redComponent, 12.0 / 255.0, accuracy: 0.005)
        XCTAssertEqual(srgb.greenComponent, 34.0 / 255.0, accuracy: 0.005)
        XCTAssertEqual(srgb.blueComponent, 56.0 / 255.0, accuracy: 0.005)
    }

    func testTerminalCanvasFontClampingAndClearAll() {
        let canvas = TerminalCanvasView(frame: .zero)
        canvas.setFontSize(100)
        XCTAssertEqual(canvas.fontSize, 36)
        canvas.setFontSize(2)
        XCTAssertEqual(canvas.fontSize, 9)

        for i in 1...30 {
            canvas.feed("line \(i)\r\n")
        }
        XCTAssertGreaterThan(canvas.scrollback.count, 0)

        canvas.clearAll()
        XCTAssertEqual(canvas.scrollback.count, 0)
        XCTAssertEqual(canvas.cursorRow, 0)
        XCTAssertEqual(canvas.cursorCol, 0)
    }

    func testTerminalCanvasKeyDownByteSequencesAndBracketedPaste() throws {
        let canvas = TerminalCanvasView(frame: .zero)
        var sentChunks: [Data] = []
        canvas.onSendBytes = { sentChunks.append($0) }

        func sendKey(keyCode: UInt16, chars: String, ignoringModifiers: String? = nil, flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: ignoringModifiers ?? chars,
                isARepeat: false,
                keyCode: keyCode
            ))
            canvas.keyDown(with: event)
        }

        try sendKey(keyCode: 36, chars: "\r", flags: [])
        try sendKey(keyCode: 36, chars: "\r", flags: [.shift])
        try sendKey(keyCode: 8, chars: "\u{03}", ignoringModifiers: "c", flags: [.control])
        try sendKey(keyCode: 126, chars: "", flags: [])
        try sendKey(keyCode: 123, chars: "", flags: [.option])
        try sendKey(keyCode: 124, chars: "", flags: [.option])
        try sendKey(keyCode: 51, chars: "", flags: [.command])
        try sendKey(keyCode: 123, chars: "", flags: [.command])
        try sendKey(keyCode: 124, chars: "", flags: [.command])

        let strings = sentChunks.map { String(data: $0, encoding: .utf8) ?? "" }
        XCTAssertEqual(strings, ["\r", "\n", "\u{03}", "\u{1B}[A", "\u{1B}b", "\u{1B}f", "\u{15}", "\u{01}", "\u{05}"])

        // Test selectAllVisible -> copySelection -> pasteToPTY (with clipboard restore)
        let pb = NSPasteboard.general
        let previousClipboard = pb.string(forType: .string)
        defer {
            pb.clearContents()
            if let previous = previousClipboard {
                pb.setString(previous, forType: .string)
            }
        }

        canvas.feed("echo hi")
        canvas.selectAllVisible()
        canvas.copySelection()
        XCTAssertTrue((pb.string(forType: .string) ?? "").hasPrefix("echo hi"))

        sentChunks.removeAll()
        pb.clearContents()
        pb.setString("ls -la", forType: .string)
        canvas.pasteToPTY()
        XCTAssertEqual(String(data: sentChunks.last ?? Data(), encoding: .utf8), "ls -la")

        sentChunks.removeAll()
        canvas.feed("\u{1B}[?2004h")
        canvas.pasteToPTY()
        XCTAssertEqual(String(data: sentChunks.last ?? Data(), encoding: .utf8), "\u{1B}[200~ls -la\u{1B}[201~")
    }

    func testTerminalSessionDecodeUTF8PrefixHandlesSplitMultiByteScalar() {
        let emoji = "🚀"
        let fullBytes = Array(emoji.utf8) // 4 bytes
        let split = Data(fullBytes.prefix(2)) + Data()
        let prefixed = Data("hi".utf8) + split

        let (decoded, remainder) = TerminalSession.decodeUTF8Prefix(prefixed)
        XCTAssertEqual(decoded, "hi")
        XCTAssertEqual(remainder, split)

        let combined = remainder + Data(fullBytes.dropFirst(2))
        let (decoded2, remainder2) = TerminalSession.decodeUTF8Prefix(combined)
        XCTAssertEqual(decoded2, "🚀")
        XCTAssertTrue(remainder2.isEmpty)
    }

    func testTerminalViewCommandPreferencesTrimAndProvideDefaults() {
        UserDefaults.standard.removeObject(forKey: "SubLite.TerminalVoiceMuteCommand")
        UserDefaults.standard.removeObject(forKey: "SubLite.TerminalVoiceStopCommand")
        XCTAssertEqual(TerminalView.terminalVoiceMuteCommand, "/voice mute")
        XCTAssertEqual(TerminalView.terminalVoiceStopCommand, "/voice stop")

        TerminalView.terminalPlayCommand = "  swift test  "
        XCTAssertEqual(TerminalView.terminalPlayCommand, "swift test")
        TerminalView.terminalPlayCommand = "   "
        XCTAssertEqual(TerminalView.terminalPlayCommand, "")
    }

    // MARK: - WebViewPane

    func testWebViewPaneResolveURLAndZoomBounds() {
        XCTAssertNil(WebViewPane.resolveURL(from: ""))
        XCTAssertNil(WebViewPane.resolveURL(from: "   \n  "))

        XCTAssertEqual(WebViewPane.resolveURL(from: "https://apple.com/swift")?.absoluteString, "https://apple.com/swift")
        XCTAssertEqual(WebViewPane.resolveURL(from: "localhost:3000")?.absoluteString, "http://localhost:3000")
        XCTAssertEqual(WebViewPane.resolveURL(from: "127.0.0.1:8080/api")?.absoluteString, "http://127.0.0.1:8080/api")
        XCTAssertEqual(WebViewPane.resolveURL(from: "0.0.0.0:5173")?.absoluteString, "http://0.0.0.0:5173")
        XCTAssertEqual(WebViewPane.resolveURL(from: "[::1]:3000")?.absoluteString, "http://[::1]:3000")
        XCTAssertEqual(WebViewPane.resolveURL(from: "myapp.local")?.absoluteString, "http://myapp.local")
        XCTAssertEqual(WebViewPane.resolveURL(from: "example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(WebViewPane.resolveURL(from: "swift unit tests")?.absoluteString, "https://www.google.com/search?q=swift%20unit%20tests")

        let pane = WebViewPane()
        defer { pane.cleanup() }
        XCTAssertEqual(pane.currentPageZoom, 1.0, accuracy: 0.001)
        for _ in 0..<30 { pane.zoomIn() }
        XCTAssertEqual(pane.currentPageZoom, 3.0, accuracy: 0.001)
        for _ in 0..<40 { pane.zoomOut() }
        XCTAssertEqual(pane.currentPageZoom, 0.5, accuracy: 0.001)
        pane.resetZoom()
        XCTAssertEqual(pane.currentPageZoom, 1.0, accuracy: 0.001)
    }

    // MARK: - FindReplaceBar

    func testFindReplaceBarUpdatesCountAndTriggersCallbacks() {
        let bar = FindReplaceBar()
        var lastQuery: String?
        var closed = false
        bar.onSearchChanged = { q, _ in lastQuery = q }
        bar.onClose = { closed = true }

        bar.findField.stringValue = ""
        bar.updateCount(current: 0, total: 0)
        XCTAssertEqual(bar.countText, "")

        bar.findField.stringValue = "needle"
        bar.updateCount(current: 0, total: 0)
        XCTAssertEqual(bar.countText, "No results")

        bar.updateCount(current: 2, total: 5)
        XCTAssertEqual(bar.countText, "2 of 5")

        bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: bar.findField))
        XCTAssertEqual(lastQuery, "needle")

        let textView = NSTextView()
        XCTAssertTrue(bar.control(bar.findField, textView: textView, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertTrue(closed)
    }

    // MARK: - EditorWindowController Git Resolution & Find/Replace/Files

    func testResolveGitInfoSupportsStandardWorktreeDetachedAndNestedDirs() throws {
        let root = try makeTempDir()
        XCTAssertNil(EditorWindowController.resolveGitInfo(for: root))

        // Standard .git directory with nested branch name
        let repoA = root.appendingPathComponent("repoA", isDirectory: true)
        let nestedDir = repoA.appendingPathComponent("Sources/Core", isDirectory: true)
        let dotGitDir = repoA.appendingPathComponent(".git", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dotGitDir, withIntermediateDirectories: true)
        try "ref: refs/heads/feat/unit-tests\n".write(
            to: dotGitDir.appendingPathComponent("HEAD"),
            atomically: true,
            encoding: .utf8
        )

        let infoA = EditorWindowController.resolveGitInfo(for: nestedDir)
        XCTAssertEqual(infoA?.branchName, "feat/unit-tests")
        XCTAssertEqual(infoA?.isDetached, false)
        XCTAssertEqual(infoA?.gitDirURL, dotGitDir.standardizedFileURL)

        // Detached HEAD SHA truncated to 7 chars
        try "abcdef1234567890abcdef1234567890abcdef12\n".write(
            to: dotGitDir.appendingPathComponent("HEAD"),
            atomically: true,
            encoding: .utf8
        )
        let detached = EditorWindowController.resolveGitInfo(for: repoA)
        XCTAssertEqual(detached?.branchName, "abcdef1")
        XCTAssertEqual(detached?.isDetached, true)

        // Worktree .git file pointing via relative gitdir
        let worktree = root.appendingPathComponent("worktreeB", isDirectory: true)
        let actualGitDir = root.appendingPathComponent("bare.git/worktrees/wt", isDirectory: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: actualGitDir, withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(
            to: actualGitDir.appendingPathComponent("HEAD"),
            atomically: true,
            encoding: .utf8
        )
        try "gitdir: ../bare.git/worktrees/wt\n".write(
            to: worktree.appendingPathComponent(".git"),
            atomically: true,
            encoding: .utf8
        )

        let wtInfo = EditorWindowController.resolveGitInfo(for: worktree)
        XCTAssertEqual(wtInfo?.branchName, "main")
        XCTAssertEqual(wtInfo?.isDetached, false)
        XCTAssertEqual(wtInfo?.gitDirURL, actualGitDir.standardizedFileURL)
    }

    func testEditorWindowControllerOpenSaveFindReplaceAndSelectLocation() throws {
        let dir = try makeTempDir()
        let fileURL = dir.appendingPathComponent("sample.swift")
        try "let alpha = 1\nlet ALPHA = 2\nlet beta = alpha\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let controller = EditorWindowController()
        defer {
            controller.prepareForClose()
            controller.window?.close()
        }

        controller.openFile(fileURL, line: 2, column: 4, matchLength: 5)
        XCTAssertEqual(controller.currentFileURL, fileURL)
        XCTAssertEqual(controller.currentLanguage, .swift)
        XCTAssertFalse(controller.isDirty)
        let selected = (controller.textView.string as NSString).substring(with: controller.textView.selectedRange())
        XCTAssertEqual(selected, "ALPHA")

        // Search & step matches
        controller.findBar.findField.stringValue = "alpha"
        controller.performSearch(query: "alpha", caseSensitive: false)
        XCTAssertEqual(controller.searchMatches.count, 3)
        XCTAssertEqual(controller.currentMatchIndex, 0)
        XCTAssertEqual(controller.findBar.countText, "1 of 3")

        controller.stepMatch(delta: -1) // wraps to last match
        XCTAssertEqual(controller.currentMatchIndex, 2)
        XCTAssertEqual(controller.findBar.countText, "3 of 3")

        // Replace one and replace all
        controller.replaceCurrent(with: "gamma")
        XCTAssertTrue(controller.isDirty)
        XCTAssertEqual(controller.searchMatches.count, 2)

        controller.replaceAll(query: "alpha", replacement: "omega", caseSensitive: true)
        XCTAssertEqual(controller.textView.string, "let omega = 1\nlet ALPHA = 2\nlet beta = gamma\n")

        controller.saveFile()
        XCTAssertFalse(controller.isDirty)
        let saved = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(saved, "let omega = 1\nlet ALPHA = 2\nlet beta = gamma\n")
    }
}
