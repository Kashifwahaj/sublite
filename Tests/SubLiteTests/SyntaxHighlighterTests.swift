import AppKit
import XCTest
@testable import SubLiteCore

final class SyntaxHighlighterTests: XCTestCase {
    private let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    override func setUp() {
        super.setUp()
        TestSupport.ensureAppInitialized()
    }

    private func highlight(_ source: String, language: CodeLanguage, range: NSRange? = nil) -> NSTextStorage {
        let storage = NSTextStorage(string: source)
        SyntaxHighlighter.highlight(textStorage: storage, language: language, font: font, range: range)
        return storage
    }

    private func color(in storage: NSTextStorage, substring: String, occurrence: Int = 0) -> NSColor? {
        let ns = storage.string as NSString
        var searchRange = NSRange(location: 0, length: ns.length)
        var count = 0
        while searchRange.location < ns.length {
            let found = ns.range(of: substring, options: [], range: searchRange)
            if found.location == NSNotFound { return nil }
            if count == occurrence {
                return storage.attribute(.foregroundColor, at: found.location, effectiveRange: nil) as? NSColor
            }
            count += 1
            searchRange.location = NSMaxRange(found)
            searchRange.length = ns.length - searchRange.location
        }
        return nil
    }

    private func assertColor(_ actual: NSColor?, equals expected: NSColor, file: StaticString = #filePath, line: UInt = #line) {
        guard let a = actual?.usingColorSpace(.sRGB), let e = expected.usingColorSpace(.sRGB) else {
            XCTFail("Missing or non-sRGB color: actual=\(String(describing: actual)) expected=\(expected)", file: file, line: line)
            return
        }
        XCTAssertEqual(a.redComponent, e.redComponent, accuracy: 0.005, file: file, line: line)
        XCTAssertEqual(a.greenComponent, e.greenComponent, accuracy: 0.005, file: file, line: line)
        XCTAssertEqual(a.blueComponent, e.blueComponent, accuracy: 0.005, file: file, line: line)
        XCTAssertEqual(a.alphaComponent, e.alphaComponent, accuracy: 0.005, file: file, line: line)
    }

    // MARK: - NSColor.fromCSSHex

    func testFromCSSHexParsesValidFormats() {
        assertColor(NSColor.fromCSSHex("#4C9AFF"), equals: NSColor(hex: 0x4C9AFF))
        assertColor(NSColor.fromCSSHex("  #abc  "), equals: NSColor(hex: 0xAABBCC))
        assertColor(NSColor.fromCSSHex("e06c75"), equals: NSColor(hex: 0xE06C75))
        assertColor(NSColor.fromCSSHex("f0a"), equals: NSColor(hex: 0xFF00AA))
    }

    func testFromCSSHexRejectsInvalidStrings() {
        XCTAssertNil(NSColor.fromCSSHex(""))
        XCTAssertNil(NSColor.fromCSSHex("#"))
        XCTAssertNil(NSColor.fromCSSHex("#12"))
        XCTAssertNil(NSColor.fromCSSHex("#1234"))
        XCTAssertNil(NSColor.fromCSSHex("#12345"))
        XCTAssertNil(NSColor.fromCSSHex("#GGGGGG"))
    }

    // MARK: - CodeLanguage.detect

    func testLanguageDetectionCoversAllExtensions() {
        let cases: [(String, CodeLanguage)] = [
            ("index.html", .html),
            ("page.htm", .html),
            ("config.xml", .html),
            ("icon.svg", .html),
            ("styles.css", .css),
            ("theme.scss", .css),
            ("vars.less", .css),
            ("app.js", .javascript),
            ("mod.mjs", .javascript),
            ("legacy.cjs", .javascript),
            ("App.jsx", .javascript),
            ("main.ts", .typescript),
            ("Widget.tsx", .typescript),
            ("package.json", .json),
            ("Main.java", .java),
            ("Editor.swift", .swift),
            ("lib.rs", .rust),
            ("server.go", .go),
            ("README.md", .markdown),
            ("notes.markdown", .markdown),
            ("doc.mdown", .markdown),
            ("flow.mmd", .mermaid),
            ("arch.mermaid", .mermaid),
            ("NOTES.TXT", .plainText),
            ("Makefile", .plainText),
            ("APP.SWIFT", .swift)
        ]

        for (fileName, expected) in cases {
            let url = URL(fileURLWithPath: "/tmp/\(fileName)")
            XCTAssertEqual(CodeLanguage.detect(from: url), expected, "Failed for \(fileName)")
        }
        XCTAssertEqual(CodeLanguage.detect(from: nil), .plainText)
    }

    // MARK: - Highlighting Across Languages

    func testHighlightEmptyAndPlainText() {
        let empty = highlight("", language: .swift)
        XCTAssertEqual(empty.length, 0)

        let plain = highlight("hello world 123", language: .plainText)
        assertColor(color(in: plain, substring: "hello"), equals: Theme.text)
        assertColor(color(in: plain, substring: "123"), equals: Theme.text)
    }

    func testHighlightSwiftFeatures() {
        let code = """
        @MainActor
        #if DEBUG
        struct MyModel {
            let count = 0xFF + 0b1010 + 1_234.5e2
            let msg = "hello \\"world\\""
            let multi = \"\"\"
            line one
            \"\"\"
            // line comment
            /* block comment */
            func render() {}
        }
        #endif
        """
        let storage = highlight(code, language: .swift)
        assertColor(color(in: storage, substring: "@MainActor"), equals: Theme.attribute)
        assertColor(color(in: storage, substring: "#if"), equals: Theme.attribute)
        assertColor(color(in: storage, substring: "struct"), equals: Theme.keyword)
        assertColor(color(in: storage, substring: "MyModel"), equals: Theme.typeOrTag)
        assertColor(color(in: storage, substring: "0xFF"), equals: Theme.number)
        assertColor(color(in: storage, substring: "0b1010"), equals: Theme.number)
        assertColor(color(in: storage, substring: "1_234.5e2"), equals: Theme.number)
        assertColor(color(in: storage, substring: "\"hello"), equals: Theme.string)
        assertColor(color(in: storage, substring: "line one"), equals: Theme.string)
        assertColor(color(in: storage, substring: "// line comment"), equals: Theme.comment)
        assertColor(color(in: storage, substring: "/* block comment */"), equals: Theme.comment)
        assertColor(color(in: storage, substring: "render"), equals: Theme.function)
    }

    func testHighlightRustExtras() {
        let code = """
        #[derive(Debug)]
        fn greet<'a>(name: &'a str) -> char {
            let raw = r#"hello "world""#;
            let bytes = br"raw";
            let ch = '\\n';
            println!("{}", name);
            ch
        }
        """
        let storage = highlight(code, language: .rust)
        assertColor(color(in: storage, substring: "#[derive"), equals: Theme.attribute)
        assertColor(color(in: storage, substring: "fn"), equals: Theme.keyword)
        assertColor(color(in: storage, substring: "'a"), equals: Theme.attribute)
        assertColor(color(in: storage, substring: "str"), equals: Theme.typeOrTag)
        assertColor(color(in: storage, substring: "r#\"hello"), equals: Theme.string)
        assertColor(color(in: storage, substring: "br\"raw\""), equals: Theme.string)
        assertColor(color(in: storage, substring: "'\\n'"), equals: Theme.string)
        assertColor(color(in: storage, substring: "println!"), equals: Theme.function)
    }

    func testHighlightGoAndJava() {
        let goCode = """
        package main
        func run() error {
            raw := `multi`
            r := 'x'
            _ = raw
            _ = r
            return nil
        }
        """
        let goStorage = highlight(goCode, language: .go)
        assertColor(color(in: goStorage, substring: "package"), equals: Theme.keyword)
        assertColor(color(in: goStorage, substring: "error"), equals: Theme.typeOrTag)
        assertColor(color(in: goStorage, substring: "`multi`"), equals: Theme.string)
        assertColor(color(in: goStorage, substring: "'x'"), equals: Theme.string)

        let javaCode = """
        @Override
        public class Demo {
            private String title = "hi";
        }
        """
        let javaStorage = highlight(javaCode, language: .java)
        assertColor(color(in: javaStorage, substring: "@Override"), equals: Theme.attribute)
        assertColor(color(in: javaStorage, substring: "public"), equals: Theme.keyword)
        assertColor(color(in: javaStorage, substring: "String"), equals: Theme.typeOrTag)
        assertColor(color(in: javaStorage, substring: "\"hi\""), equals: Theme.string)
    }

    func testHighlightTypeScriptAndJavaScript() {
        let tsCode = """
        @Injectable
        interface Config {
            endpoint?: string;
        }
        const $el = useState<string>("ok");
        """
        let tsStorage = highlight(tsCode, language: .typescript)
        assertColor(color(in: tsStorage, substring: "@Injectable"), equals: Theme.attribute)
        assertColor(color(in: tsStorage, substring: "interface"), equals: Theme.keyword)
        assertColor(color(in: tsStorage, substring: "Config"), equals: Theme.typeOrTag)
        assertColor(color(in: tsStorage, substring: "endpoint"), equals: Theme.attribute)
        assertColor(color(in: tsStorage, substring: "string"), equals: Theme.typeOrTag)
        assertColor(color(in: tsStorage, substring: "useState"), equals: Theme.function)
        assertColor(color(in: tsStorage, substring: "\"ok\""), equals: Theme.string)

        let jsCode = "const $tmp = `val`; console.log('done');"
        let jsStorage = highlight(jsCode, language: .javascript)
        assertColor(color(in: jsStorage, substring: "const"), equals: Theme.keyword)
        assertColor(color(in: jsStorage, substring: "console"), equals: Theme.typeOrTag)
        assertColor(color(in: jsStorage, substring: "`val`"), equals: Theme.string)
        assertColor(color(in: jsStorage, substring: "'done'"), equals: Theme.string)
    }

    func testHighlightJSONKeysValuesNumbersAndLiterals() {
        let json = """
        {
          "name": "SubLite",
          "escaped\\"key": -42.5e+1,
          "active": true,
          "missing": null
        }
        """
        let storage = highlight(json, language: .json)
        assertColor(color(in: storage, substring: "\"name\""), equals: Theme.typeOrTag)
        assertColor(color(in: storage, substring: "\"SubLite\""), equals: Theme.string)
        assertColor(color(in: storage, substring: "\"escaped\\\"key\""), equals: Theme.typeOrTag)
        assertColor(color(in: storage, substring: "-42.5e+1"), equals: Theme.number)
        assertColor(color(in: storage, substring: "true"), equals: Theme.keyword)
        assertColor(color(in: storage, substring: "null"), equals: Theme.keyword)
    }

    func testHighlightHTMLAndEmbeddedStyleAndScriptEvenOnPartialRange() {
        let html = """
        <!DOCTYPE html>
        <!-- header comment -->
        <html>
        <head>
        <style>
        .box { color: #ff00aa; }
        </style>
        <script>
        const answer = 42;
        </script>
        </head>
        <body>
        <div class="hero">Hello &amp; welcome</div>
        </body>
        </html>
        """
        let full = highlight(html, language: .html)
        assertColor(color(in: full, substring: "<!DOCTYPE"), equals: Theme.typeOrTag)
        assertColor(color(in: full, substring: "<!-- header"), equals: Theme.comment)
        assertColor(color(in: full, substring: "div"), equals: Theme.keyword)
        assertColor(color(in: full, substring: "class"), equals: Theme.attribute)
        assertColor(color(in: full, substring: "\"hero\""), equals: Theme.string)
        assertColor(color(in: full, substring: "&amp;"), equals: Theme.number)
        assertColor(color(in: full, substring: ".box"), equals: Theme.function)
        assertColor(color(in: full, substring: "const"), equals: Theme.keyword)
        assertColor(color(in: full, substring: "42"), equals: Theme.number)

        // Partial range targeting only inside <script> should still recognize JS context
        let ns = html as NSString
        let scriptSnippetRange = ns.range(of: "const answer = 42;")
        let partial = NSTextStorage(string: html)
        partial.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: ns.length))
        SyntaxHighlighter.highlight(textStorage: partial, language: .html, font: font, range: scriptSnippetRange)
        assertColor(color(in: partial, substring: "const"), equals: Theme.keyword)
        assertColor(color(in: partial, substring: "42"), equals: Theme.number)
        // Outside targetRange remains untouched
        assertColor(color(in: partial, substring: "<!DOCTYPE"), equals: NSColor.red)
    }

    func testHighlightCSSColorsAndHexUnderline() {
        let css = """
        @media screen {
          .card:hover {
            color: #4C9AFF;
            margin: 12px !important;
          }
        }
        /* note */
        """
        let storage = highlight(css, language: .css)
        assertColor(color(in: storage, substring: "@media"), equals: Theme.keyword)
        assertColor(color(in: storage, substring: "!important"), equals: Theme.keyword)
        assertColor(color(in: storage, substring: ".card"), equals: Theme.function)
        assertColor(color(in: storage, substring: ":hover"), equals: Theme.function)
        assertColor(color(in: storage, substring: "12px"), equals: Theme.number)
        assertColor(color(in: storage, substring: "/* note */"), equals: Theme.comment)

        let ns = css as NSString
        let hexRange = ns.range(of: "#4C9AFF")
        let underlineStyle = storage.attribute(.underlineStyle, at: hexRange.location, effectiveRange: nil) as? Int
        let underlineColor = storage.attribute(.underlineColor, at: hexRange.location, effectiveRange: nil) as? NSColor
        XCTAssertEqual(underlineStyle, NSUnderlineStyle.thick.rawValue)
        assertColor(underlineColor, equals: NSColor(hex: 0x4C9AFF))
    }

    func testHighlightMarkdownAndMermaidAndHTTPLinkUnderline() {
        let md = """
        # Heading
        > Quote
        - **bold** *italic* `code` [link](https://example.com)
        """
        let mdStorage = highlight(md, language: .markdown)
        assertColor(color(in: mdStorage, substring: "# Heading"), equals: Theme.function)
        assertColor(color(in: mdStorage, substring: "> Quote"), equals: Theme.comment)
        assertColor(color(in: mdStorage, substring: "**bold**"), equals: Theme.typeOrTag)
        assertColor(color(in: mdStorage, substring: "*italic*"), equals: Theme.attribute)
        assertColor(color(in: mdStorage, substring: "`code`"), equals: Theme.string)

        let nsMd = md as NSString
        let linkRange = nsMd.range(of: "https://example.com")
        let linkUnderline = mdStorage.attribute(.underlineStyle, at: linkRange.location, effectiveRange: nil) as? Int
        XCTAssertEqual(linkUnderline, NSUnderlineStyle.single.rawValue)

        let mmd = """
        %% diagram comment
        flowchart LR
            A["Start"] --> B
        """
        let mmdStorage = highlight(mmd, language: .mermaid)
        assertColor(color(in: mmdStorage, substring: "%% diagram comment"), equals: Theme.comment)
        assertColor(color(in: mmdStorage, substring: "flowchart"), equals: Theme.keyword)
        assertColor(color(in: mmdStorage, substring: "LR"), equals: Theme.keyword)
        assertColor(color(in: mmdStorage, substring: "\"Start\""), equals: Theme.string)
        assertColor(color(in: mmdStorage, substring: "-->"), equals: Theme.function)
    }

    // MARK: - LinkDetector

    func testLinkDetectorStripsTrailingPunctuationAndUnmatchedBrackets() {
        let text = "Check (https://example.com/a_(b)), [http://localhost:3000/test?x=1], and https://sub.org/path! Ignore ftp://host."
        let matches = LinkDetector.matches(in: text)
        XCTAssertEqual(matches.map { $0.url.absoluteString }, [
            "https://example.com/a_(b)",
            "http://localhost:3000/test?x=1",
            "https://sub.org/path"
        ])
    }

    func testLinkDetectorIgnoresEmptyOrHostlessURLsAndRespectsRange() {
        let text = "bad https:// ok https://valid.dev/1 https://second.dev/2"
        let ns = text as NSString
        let firstHalf = NSRange(location: 0, length: ns.range(of: "https://second").location)
        let matches = LinkDetector.matches(in: text, range: firstHalf)
        XCTAssertEqual(matches.map { $0.url.absoluteString }, ["https://valid.dev/1"])
    }

    func testLinkDetectorAtUTF16IndexAndCharOffsetWithEmoji() {
        let line = "🚀 see https://swift.org/docs now"
        let ns = line as NSString
        let urlRange = ns.range(of: "https://swift.org/docs")

        XCTAssertEqual(LinkDetector.link(atUTF16Index: urlRange.location, in: line)?.absoluteString, "https://swift.org/docs")
        XCTAssertEqual(LinkDetector.link(atUTF16Index: NSMaxRange(urlRange) - 1, in: line)?.absoluteString, "https://swift.org/docs")
        XCTAssertNil(LinkDetector.link(atUTF16Index: NSMaxRange(urlRange), in: line))
        XCTAssertNil(LinkDetector.link(atUTF16Index: -1, in: line))
        XCTAssertNil(LinkDetector.link(atUTF16Index: ns.length, in: line))

        // Character offset accounts for 1-char emoji that takes 2 UTF-16 code units
        XCTAssertNil(LinkDetector.link(atCharOffset: 5, in: line))
        XCTAssertEqual(LinkDetector.link(atCharOffset: 6, in: line)?.absoluteString, "https://swift.org/docs")
        XCTAssertNil(LinkDetector.link(atCharOffset: -1, in: line))
        XCTAssertNil(LinkDetector.link(atCharOffset: line.count, in: line))
    }
}
