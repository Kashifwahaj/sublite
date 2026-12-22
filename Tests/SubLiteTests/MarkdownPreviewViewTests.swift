import XCTest
@testable import SubLiteCore

final class MarkdownPreviewViewTests: XCTestCase {
    func testHeadingsAndInlineFormattingAndEscaping() {
        let md = """
        # Title & <More>
        ### Sub **bold** __strong__ *em* _ital_ ~~gone~~ `x < y` [SubLite](https://example.com) ![alt](img.png)
        """
        let html = MarkdownPreviewView.markdownToHTML(md)
        XCTAssertTrue(html.contains("<h1>Title &amp; &lt;More&gt;</h1>"))
        XCTAssertTrue(html.contains("<h3>Sub <strong>bold</strong> <strong>strong</strong> <em>em</em> <em>ital</em> <del>gone</del> <code>x &lt; y</code> <a href=\"https://example.com\">SubLite</a> <img src=\"img.png\" alt=\"alt\"></h3>"))
    }

    func testCodeBlocksAndMermaidFencedBlocks() {
        let md = """
        ```swift
        let x = a < b && c > d
        ```

        ```mermaid
        graph TD
            A --> B
        ```

        ```
        unclosed
        """
        let html = MarkdownPreviewView.markdownToHTML(md)
        XCTAssertTrue(html.contains("<pre><code>let x = a &lt; b &amp;&amp; c &gt; d</code></pre>"))
        XCTAssertTrue(html.contains("<div class=\"mermaid-block\"><div class=\"mermaid\">graph TD\n    A --&gt; B</div></div>"))
        XCTAssertTrue(html.contains("<pre><code>unclosed</code></pre>"))
    }

    func testBlockquotesAndHorizontalRules() {
        let md = """
        > First line
        >
        > Second **line**

        ---
        ***
        ___
        """
        let html = MarkdownPreviewView.markdownToHTML(md)
        XCTAssertTrue(html.contains("<blockquote><p>First line</p><p></p><p>Second <strong>line</strong></p></blockquote>"))
        XCTAssertEqual(html.components(separatedBy: "<hr>").count - 1, 3)
    }

    func testListsAndTaskListsSwitching() {
        let md = """
        - Item one
        * Item two
        - [ ] Todo
        - [x] Done
        - [X] Also done
        1. First
        2. Second
        """
        let html = MarkdownPreviewView.markdownToHTML(md)
        XCTAssertTrue(html.contains("<ul>\n<li>Item one</li>\n<li>Item two</li>\n</ul>"))
        XCTAssertTrue(html.contains("<ul class=\"task-list\">\n<li class=\"task-item\"><input type=\"checkbox\" disabled>Todo</li>\n<li class=\"task-item\"><input type=\"checkbox\" disabled checked>Done</li>\n<li class=\"task-item\"><input type=\"checkbox\" disabled checked>Also done</li>\n</ul>"))
        XCTAssertTrue(html.contains("<ol>\n<li>First</li>\n<li>Second</li>\n</ol>"))
    }

    func testTablesWithAlignmentsAndMissingCells() {
        let md = """
        | Left | Center | Right |
        | :--- | :---: | ---: |
        | a | b | c |
        | onlyOne |
        """
        let html = MarkdownPreviewView.markdownToHTML(md)
        XCTAssertTrue(html.contains("<th style=\"text-align:left\">Left</th>"))
        XCTAssertTrue(html.contains("<th style=\"text-align:center\">Center</th>"))
        XCTAssertTrue(html.contains("<th style=\"text-align:right\">Right</th>"))
        XCTAssertTrue(html.contains("<tr><td style=\"text-align:left\">a</td><td style=\"text-align:center\">b</td><td style=\"text-align:right\">c</td></tr>"))
        XCTAssertTrue(html.contains("<tr><td style=\"text-align:left\">onlyOne</td><td style=\"text-align:center\"></td><td style=\"text-align:right\"></td></tr>"))
        XCTAssertTrue(html.contains("</tbody></table>"))
    }

    func testMermaidToHTMLHandlesEmptyAndEscapedSource() {
        XCTAssertEqual(
            MarkdownPreviewView.mermaidToHTML("   \n  "),
            "<div class=\"mermaid-empty\">Empty Mermaid diagram</div>"
        )
        XCTAssertEqual(
            MarkdownPreviewView.mermaidToHTML("flowchart LR\nA[\"x < y\"] --> B"),
            "<div class=\"mermaid-standalone\"><div class=\"mermaid\">flowchart LR\nA[\"x &lt; y\"] --&gt; B</div></div>"
        )
    }
}
