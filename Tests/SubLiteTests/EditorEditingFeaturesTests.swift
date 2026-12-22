import AppKit
import XCTest
@testable import SubLiteCore

final class EditorEditingFeaturesTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!
    private var store: EditorSettingsStore!

    override func setUp() {
        super.setUp()
        TestSupport.ensureAppInitialized()
        defaultsSuiteName = "SubLiteEditorEditingTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)!
        store = EditorSettingsStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: defaultsSuiteName)
        super.tearDown()
    }

    private func makeEditor(text: String, selection: NSRange, isCode: Bool = true) -> EditorTextView {
        let tv = EditorTextView(usingTextLayoutManager: false)
        tv.settingsStore = store
        tv.isCodeLanguageProvider = { isCode }
        tv.string = text
        tv.setSelectedRange(selection)
        return tv
    }

    // MARK: - EditorSettingsStore

    func testSettingsStoreDefaultsToggleAndReset() {
        XCTAssertTrue(store.isAutoIndentEnabled)
        XCTAssertTrue(store.isMultiLineTabIndentEnabled)

        var notificationCount = 0
        let obs = NotificationCenter.default.addObserver(
            forName: EditorSettingsStore.didChangeNotification,
            object: store,
            queue: nil
        ) { _ in
            notificationCount += 1
        }
        defer { NotificationCenter.default.removeObserver(obs) }

        store.isAutoIndentEnabled = false
        store.isMultiLineTabIndentEnabled = false
        XCTAssertFalse(store.isAutoIndentEnabled)
        XCTAssertFalse(store.isMultiLineTabIndentEnabled)
        XCTAssertEqual(notificationCount, 2)

        store.resetToDefaults()
        XCTAssertTrue(store.isAutoIndentEnabled)
        XCTAssertTrue(store.isMultiLineTabIndentEnabled)
        XCTAssertEqual(notificationCount, 3)
    }

    // MARK: - CodeLanguage.isCodeFile

    func testCodeLanguageClassification() {
        XCTAssertFalse(CodeLanguage.plainText.isCodeFile)
        XCTAssertFalse(CodeLanguage.markdown.isCodeFile)
        XCTAssertFalse(CodeLanguage.mermaid.isCodeFile)
        XCTAssertTrue(CodeLanguage.swift.isCodeFile)
        XCTAssertTrue(CodeLanguage.javascript.isCodeFile)
        XCTAssertTrue(CodeLanguage.typescript.isCodeFile)
        XCTAssertTrue(CodeLanguage.json.isCodeFile)
        XCTAssertTrue(CodeLanguage.html.isCodeFile)
        XCTAssertTrue(CodeLanguage.css.isCodeFile)
        XCTAssertTrue(CodeLanguage.java.isCodeFile)
        XCTAssertTrue(CodeLanguage.rust.isCodeFile)
        XCTAssertTrue(CodeLanguage.go.isCodeFile)
    }

    // MARK: - Feature 1: Auto-Indent & Enter Inside Brackets

    func testAutoIndentPreservesLeadingTabsAndSpacesInCodeFiles() {
        let tv = makeEditor(text: "\t  let x = 1", selection: NSRange(location: 12, length: 0), isCode: true)
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(tv.string, "\t  let x = 1\n\t  ")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 16, length: 0))
    }

    func testAutoIndentAddsExtraTabAfterOpeningBracket() {
        let tv = makeEditor(text: "\tif cond {", selection: NSRange(location: 10, length: 0), isCode: true)
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(tv.string, "\tif cond {\n\t\t")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 13, length: 0))
    }

    func testEnterInsideBracketsSplitsClosingBracketToNextLine() {
        // Curly braces
        let curly = makeEditor(text: "\tfunc foo() {}", selection: NSRange(location: 13, length: 0), isCode: true)
        curly.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(curly.string, "\tfunc foo() {\n\t\t\n\t}")
        XCTAssertEqual(curly.selectedRange(), NSRange(location: 16, length: 0))

        // Parentheses with spaces inside
        let parens = makeEditor(text: "call(  )", selection: NSRange(location: 6, length: 0), isCode: true)
        parens.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(parens.string, "call(\n\t\n)")
        XCTAssertEqual(parens.selectedRange(), NSRange(location: 7, length: 0))

        // Square brackets
        let square = makeEditor(text: "  let arr = []", selection: NSRange(location: 13, length: 0), isCode: true)
        square.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(square.string, "  let arr = [\n  \t\n  ]")
        XCTAssertEqual(square.selectedRange(), NSRange(location: 17, length: 0))
    }

    func testAutoIndentDisabledInNonCodeFilesOrWhenToggledOff() {
        let plain = makeEditor(text: "\tfunc foo() {}", selection: NSRange(location: 13, length: 0), isCode: false)
        plain.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(plain.string, "\tfunc foo() {\n}")

        store.isAutoIndentEnabled = false
        let disabled = makeEditor(text: "\tfunc foo() {}", selection: NSRange(location: 13, length: 0), isCode: true)
        disabled.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(disabled.string, "\tfunc foo() {\n}")
    }

    // MARK: - Feature 2: Multi-Line Tab & Shift+Tab

    func testMultiLineTabIndentsAllSelectedLinesAndPreservesSelection() {
        let tv = makeEditor(text: "alpha\nbeta\ngamma", selection: NSRange(location: 2, length: 7))
        tv.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(tv.string, "\talpha\n\tbeta\ngamma")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 3, length: 8))
    }

    func testMultiLineTabDoesNotIndentTrailingLineAfterNewline() {
        let tv = makeEditor(text: "alpha\nbeta\ngamma", selection: NSRange(location: 0, length: 11))
        tv.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(tv.string, "\talpha\n\tbeta\ngamma")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 0, length: 13))
    }

    func testSingleLineTabReplacesSelectionNormally() {
        let tv = makeEditor(text: "alpha", selection: NSRange(location: 1, length: 3))
        tv.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(tv.string, "a\ta")
    }

    func testShiftTabBacktabsMultiLineAndSingleLineSelections() {
        let tv = makeEditor(text: "\talpha\n    beta\n  gamma", selection: NSRange(location: 0, length: 16))
        tv.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        XCTAssertEqual(tv.string, "alpha\nbeta\n  gamma")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 0, length: 11))

        // Single line cursor backtab
        let single = makeEditor(text: "\t  hello", selection: NSRange(location: 4, length: 0))
        single.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        XCTAssertEqual(single.string, "  hello")
        XCTAssertEqual(single.selectedRange(), NSRange(location: 3, length: 0))
    }

    func testMultiLineTabAndBacktabRespectSettingToggle() {
        store.isMultiLineTabIndentEnabled = false
        let tv = makeEditor(text: "alpha\nbeta", selection: NSRange(location: 0, length: 10))
        tv.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(tv.string, "\t")
    }
}
