import AppKit
import XCTest
@testable import SubLiteCore

final class LineNumberRulerViewTests: XCTestCase {
    private var textView: NSTextView!
    private var scrollView: NSScrollView!
    private var ruler: LineNumberRulerView!

    override func setUp() {
        super.setUp()
        TestSupport.ensureAppInitialized()
        scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        scrollView.documentView = textView
        ruler = LineNumberRulerView(textView: textView, scrollView: scrollView)
    }

    func testEmptyAndNegativeOffsetsResolveToLine1Col1() {
        textView.string = ""
        ruler.invalidateLineCache()

        let zero = ruler.lineAndColumn(for: 0)
        XCTAssertEqual(zero.line, 1)
        XCTAssertEqual(zero.column, 1)

        let negative = ruler.lineAndColumn(for: -10)
        XCTAssertEqual(negative.line, 1)
        XCTAssertEqual(negative.column, 1)
    }

    func testMultiLineAndTrailingNewlineOffsets() {
        textView.string = "alpha\nbeta\n"
        ruler.invalidateLineCache()

        XCTAssertEqual(ruler.lineAndColumn(for: 0).line, 1)
        XCTAssertEqual(ruler.lineAndColumn(for: 0).column, 1)
        XCTAssertEqual(ruler.lineAndColumn(for: 5).line, 1)   // on '\n'
        XCTAssertEqual(ruler.lineAndColumn(for: 5).column, 6)
        XCTAssertEqual(ruler.lineAndColumn(for: 6).line, 2)   // 'b'
        XCTAssertEqual(ruler.lineAndColumn(for: 6).column, 1)
        XCTAssertEqual(ruler.lineAndColumn(for: 10).line, 2)  // second '\n'
        XCTAssertEqual(ruler.lineAndColumn(for: 10).column, 5)
        XCTAssertEqual(ruler.lineAndColumn(for: 11).line, 3)  // empty trailing line 3
        XCTAssertEqual(ruler.lineAndColumn(for: 11).column, 1)
    }

    func testUTF16EmojiSurrogatePairOffsets() {
        // "😀" occupies 2 UTF-16 code units, so 'x' starts at UTF-16 offset 2 -> column 3
        textView.string = "😀x\ny"
        ruler.invalidateLineCache()

        let afterEmoji = ruler.lineAndColumn(for: 2)
        XCTAssertEqual(afterEmoji.line, 1)
        XCTAssertEqual(afterEmoji.column, 3)

        let line2 = ruler.lineAndColumn(for: 4)
        XCTAssertEqual(line2.line, 2)
        XCTAssertEqual(line2.column, 1)
    }

    func testNotificationInvalidatesLineCache() {
        textView.string = "one"
        XCTAssertEqual(ruler.lineAndColumn(for: 3).line, 1)

        textView.string = "one\ntwo\nthree"
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)

        let pos = ruler.lineAndColumn(for: 8)
        XCTAssertEqual(pos.line, 3)
        XCTAssertEqual(pos.column, 1)
    }
}
