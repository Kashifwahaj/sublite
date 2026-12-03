import AppKit
import WebKit

final class MarkdownPreviewView: NSView {
    private let webView: WKWebView

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.setValue(false, forKey: "drawsBackground")
        addSubview(webView)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func update(markdown: String, baseURL: URL? = nil) {
        let bodyHTML = Self.markdownToHTML(markdown)
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
            :root { color-scheme: dark; }
            body {
                background-color: #282C34;
                color: #ABB2BF;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
                font-size: 14px;
                line-height: 1.65;
                padding: 20px 28px;
                margin: 0;
                word-wrap: break-word;
            }
            h1, h2, h3, h4, h5, h6 {
                color: #E5C07B;
                margin-top: 1.3em;
                margin-bottom: 0.5em;
                font-weight: 600;
                line-height: 1.25;
            }
            h1 { font-size: 1.85em; border-bottom: 1px solid #3E4451; padding-bottom: 0.3em; }
            h2 { font-size: 1.45em; border-bottom: 1px solid #3E4451; padding-bottom: 0.25em; }
            h3 { font-size: 1.2em; }
            a { color: #61AFEF; text-decoration: none; }
            a:hover { text-decoration: underline; }
            code {
                font-family: "SF Mono", Menlo, monospace;
                font-size: 0.9em;
                background-color: #21252B;
                color: #98C379;
                padding: 2px 5px;
                border-radius: 4px;
            }
            pre {
                background-color: #21252B;
                border: 1px solid #3E4451;
                border-radius: 6px;
                padding: 12px 14px;
                overflow-x: auto;
            }
            pre code {
                background: none;
                padding: 0;
                color: #ABB2BF;
            }
            blockquote {
                margin: 0.8em 0;
                padding: 4px 14px;
                border-left: 3px solid #61AFEF;
                color: #7F848E;
                background-color: rgba(33, 37, 43, 0.5);
            }
            ul, ol { padding-left: 1.6em; }
            li { margin: 0.25em 0; }
            hr {
                border: none;
                border-top: 1px solid #3E4451;
                margin: 1.4em 0;
            }
            img { max-width: 100%; border-radius: 4px; }
        </style>
        </head>
        <body>\(bodyHTML)</body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func formatInline(_ text: String) -> String {
        var result = escapeHTML(text)
        // Inline code
        result = result.replacingOccurrences(
            of: "`([^`]+)`",
            with: "<code>$1</code>",
            options: .regularExpression
        )
        // Images
        result = result.replacingOccurrences(
            of: "!\\[([^\\]]*)\\]\\(([^)]+)\\)",
            with: "<img src=\"$2\" alt=\"$1\">",
            options: .regularExpression
        )
        // Links
        result = result.replacingOccurrences(
            of: "\\[([^\\]]+)\\]\\(([^)]+)\\)",
            with: "<a href=\"$2\">$1</a>",
            options: .regularExpression
        )
        // Bold
        result = result.replacingOccurrences(
            of: "\\*\\*([^*]+)\\*\\*|__([^_]+)__",
            with: "<strong>$1$2</strong>",
            options: .regularExpression
        )
        // Italic
        result = result.replacingOccurrences(
            of: "(?<!\\*)\\*(?!\\*)([^*]+)\\*(?!\\*)|(?<!_)_(?!_)([^_]+)_(?!_)",
            with: "<em>$1$2</em>",
            options: .regularExpression
        )
        return result
    }

    static func markdownToHTML(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: .newlines)
        var html: [String] = []
        var inCodeBlock = false
        var codeLines: [String] = []
        var inUL = false
        var inOL = false

        func closeLists() {
            if inUL { html.append("</ul>"); inUL = false }
            if inOL { html.append("</ol>"); inOL = false }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                closeLists()
                if inCodeBlock {
                    html.append("<pre><code>\(escapeHTML(codeLines.joined(separator: "\n")))</code></pre>")
                    codeLines.removeAll()
                    inCodeBlock = false
                } else {
                    inCodeBlock = true
                }
                continue
            }
            if inCodeBlock {
                codeLines.append(line)
                continue
            }

            if trimmed.isEmpty {
                closeLists()
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                closeLists()
                html.append("<hr>")
                continue
            }

            if let headingRange = trimmed.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                closeLists()
                let level = trimmed[headingRange].prefix { $0 == "#" }.count
                let content = String(trimmed[headingRange.upperBound...])
                html.append("<h\(level)>\(formatInline(content))</h\(level)>")
                continue
            }

            if trimmed.hasPrefix("> ") || trimmed == ">" {
                closeLists()
                let content = trimmed.count > 2 ? String(trimmed.dropFirst(2)) : ""
                html.append("<blockquote>\(formatInline(content))</blockquote>")
                continue
            }

            if let ulRange = trimmed.range(of: "^[-*+]\\s+", options: .regularExpression) {
                if inOL { html.append("</ol>"); inOL = false }
                if !inUL { html.append("<ul>"); inUL = true }
                let content = String(trimmed[ulRange.upperBound...])
                html.append("<li>\(formatInline(content))</li>")
                continue
            }

            if let olRange = trimmed.range(of: "^\\d+\\.\\s+", options: .regularExpression) {
                if inUL { html.append("</ul>"); inUL = false }
                if !inOL { html.append("<ol>"); inOL = true }
                let content = String(trimmed[olRange.upperBound...])
                html.append("<li>\(formatInline(content))</li>")
                continue
            }

            closeLists()
            html.append("<p>\(formatInline(trimmed))</p>")
        }

        if inCodeBlock {
            html.append("<pre><code>\(escapeHTML(codeLines.joined(separator: "\n")))</code></pre>")
        }
        closeLists()
        return html.joined(separator: "\n")
    }
}
