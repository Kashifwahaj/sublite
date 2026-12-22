import AppKit
import WebKit

final class MarkdownPreviewView: NSView, WKNavigationDelegate {
    private let webView: WKWebView
    private var isPageLoaded = false
    private var isMermaidInjected = false
    private var lastBaseURL: URL?
    private var pendingBodyHTML: String?

    private static var cachedMermaidScriptSource: String?
    private static func loadMermaidScriptSource() -> String? {
        if let cached = cachedMermaidScriptSource { return cached }
        guard let url = Bundle.main.url(forResource: "mermaid.min", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        cachedMermaidScriptSource = source
        return source
    }

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = Theme.background
        }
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

    func update(markdown: String, baseURL: URL? = nil, resetScroll: Bool = false) {
        let bodyHTML = Self.markdownToHTML(markdown)
        renderBodyHTML(bodyHTML, baseURL: baseURL, resetScroll: resetScroll)
    }

    func update(mermaid: String, baseURL: URL? = nil, resetScroll: Bool = false) {
        let bodyHTML = Self.mermaidToHTML(mermaid)
        renderBodyHTML(bodyHTML, baseURL: baseURL, resetScroll: resetScroll)
    }

    private func ensureMermaidLoadedIfNeeded(for bodyHTML: String) {
        guard !isMermaidInjected, bodyHTML.contains("class=\"mermaid\"") else { return }
        guard let mermaidJS = Self.loadMermaidScriptSource() else { return }
        isMermaidInjected = true
        let userScript = WKUserScript(source: mermaidJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        webView.configuration.userContentController.addUserScript(userScript)
        if isPageLoaded {
            webView.evaluateJavaScript(mermaidJS, completionHandler: nil)
        }
    }

    private func renderBodyHTML(_ bodyHTML: String, baseURL: URL?, resetScroll: Bool) {
        ensureMermaidLoadedIfNeeded(for: bodyHTML)
        if !resetScroll && isPageLoaded && lastBaseURL == baseURL {
            applyBodyHTML(bodyHTML)
            return
        }

        isPageLoaded = false
        lastBaseURL = baseURL
        pendingBodyHTML = nil
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
            :root { color-scheme: dark; }
            html {
                height: 100%;
                background-color: #282C34;
                margin: 0;
                padding: 0;
            }
            body {
                min-height: 100%;
                box-sizing: border-box;
                background-color: #282C34;
                color: #ABB2BF;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
                font-size: 14px;
                line-height: 1.65;
                padding: 14px 26px 28px 26px;
                margin: 0;
                word-wrap: break-word;
            }
            body > :first-child { margin-top: 0; }
            body > :last-child { margin-bottom: 0; }
            ::selection { background: rgba(62, 68, 81, 0.85); }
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
            h4 { font-size: 1.05em; }
            p { margin: 0.65em 0; }
            strong { color: #D7DAE0; font-weight: 600; }
            del { color: #7F848E; }
            a { color: #61AFEF; text-decoration: none; }
            a:hover { text-decoration: underline; }
            code {
                font-family: "SF Mono", Menlo, monospace;
                font-size: 0.88em;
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
                margin: 0.9em 0;
                line-height: 1.5;
            }
            pre code {
                background: none;
                padding: 0;
                color: #ABB2BF;
                font-size: 0.88em;
            }
            blockquote {
                margin: 0.9em 0;
                padding: 8px 14px;
                border-left: 3px solid #61AFEF;
                border-radius: 0 6px 6px 0;
                color: #9DA5B4;
                background-color: rgba(33, 37, 43, 0.6);
            }
            blockquote p { margin: 0.25em 0; }
            blockquote p:first-child { margin-top: 0; }
            blockquote p:last-child { margin-bottom: 0; }
            ul, ol { padding-left: 1.6em; margin: 0.65em 0; }
            ul.task-list { list-style: none; padding-left: 0.2em; }
            li { margin: 0.25em 0; }
            li.task-item input[type="checkbox"] {
                margin-right: 7px;
                accent-color: #61AFEF;
                vertical-align: middle;
            }
            table {
                border-collapse: collapse;
                width: 100%;
                margin: 1em 0;
                font-size: 0.94em;
            }
            th, td {
                border: 1px solid #3E4451;
                padding: 7px 12px;
            }
            th {
                background-color: #21252B;
                color: #E5C07B;
                font-weight: 600;
            }
            tr:nth-child(even) td {
                background-color: rgba(33, 37, 43, 0.35);
            }
            hr {
                border: none;
                border-top: 1px solid #3E4451;
                margin: 1.4em 0;
            }
            img { max-width: 100%; border-radius: 4px; }
            .mermaid-block {
                margin: 1em 0;
                padding: 14px;
                background-color: #21252B;
                border: 1px solid #3E4451;
                border-radius: 6px;
                overflow-x: auto;
                text-align: center;
            }
            .mermaid-standalone {
                display: flex;
                flex-direction: column;
                align-items: center;
                justify-content: flex-start;
                min-height: calc(100vh - 44px);
                padding: 8px 0;
                overflow-x: auto;
            }
            .mermaid {
                width: 100%;
                text-align: center;
            }
            .mermaid svg {
                max-width: 100%;
                height: auto;
            }
            .mermaid-empty {
                color: #5C6370;
                font-style: italic;
                text-align: center;
                padding: 48px 16px;
            }
            .mermaid-error {
                text-align: left;
                font-family: "SF Mono", Menlo, monospace;
                font-size: 12px;
                color: #E06C75;
                background-color: rgba(224, 108, 117, 0.1);
                border: 1px solid rgba(224, 108, 117, 0.35);
                border-radius: 6px;
                padding: 10px 12px;
                white-space: pre-wrap;
                margin-bottom: 10px;
            }
        </style>
        </head>
        <body>\(bodyHTML)</body>
        <script>
            let mermaidInitialized = false;
            let renderGeneration = 0;
            let renderCounter = 0;

            function ensureMermaidInit() {
                if (mermaidInitialized || typeof window.mermaid === 'undefined') return;
                window.mermaid.initialize({
                    startOnLoad: false,
                    theme: 'dark',
                    securityLevel: 'loose',
                    themeVariables: {
                        background: '#282C34',
                        primaryColor: '#2C313C',
                        primaryTextColor: '#ABB2BF',
                        primaryBorderColor: '#61AFEF',
                        lineColor: '#61AFEF',
                        secondaryColor: '#21252B',
                        tertiaryColor: '#282C34',
                        noteBkgColor: '#21252B',
                        noteTextColor: '#ABB2BF',
                        noteBorderColor: '#3E4451',
                        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif'
                    }
                });
                mermaidInitialized = true;
            }

            window.renderMermaid = async function() {
                const nodes = Array.from(document.querySelectorAll('.mermaid'));
                if (nodes.length === 0) return;
                if (typeof window.mermaid === 'undefined') {
                    nodes.forEach(el => {
                        el.innerHTML = '<div class="mermaid-error">Mermaid renderer unavailable (mermaid.min.js not found).</div>';
                    });
                    return;
                }
                ensureMermaidInit();
                const gen = ++renderGeneration;
                for (const el of nodes) {
                    if (gen !== renderGeneration) return;
                    const source = el.textContent || '';
                    if (!source.trim()) continue;
                    const id = 'mmd-svg-' + (++renderCounter);
                    try {
                        await window.mermaid.parse(source);
                        const result = await window.mermaid.render(id, source);
                        if (gen !== renderGeneration) return;
                        el.innerHTML = result.svg;
                        if (typeof result.bindFunctions === 'function') {
                            result.bindFunctions(el);
                        }
                    } catch (err) {
                        if (gen !== renderGeneration) return;
                        const msg = (err && err.message) ? err.message : String(err);
                        const errDiv = document.createElement('div');
                        errDiv.className = 'mermaid-error';
                        errDiv.textContent = msg;
                        el.innerHTML = '';
                        el.appendChild(errDiv);
                    }
                }
            };

            document.addEventListener('DOMContentLoaded', () => { window.renderMermaid(); });
        </script>
        </html>
        """
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    private func applyBodyHTML(_ bodyHTML: String) {
        guard isPageLoaded else {
            pendingBodyHTML = bodyHTML
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: [bodyHTML]),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("if (document.body) { document.body.innerHTML = \(json)[0]; if (window.renderMermaid) { window.renderMermaid(); } }", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        if let pending = pendingBodyHTML {
            pendingBodyHTML = nil
            applyBodyHTML(pending)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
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
        // Strikethrough
        result = result.replacingOccurrences(
            of: "~~([^~]+)~~",
            with: "<del>$1</del>",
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

    private static func splitTableRow(_ line: String) -> [String]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return nil }
        var inner = trimmed
        if inner.hasPrefix("|") { inner.removeFirst() }
        if inner.hasSuffix("|") { inner.removeLast() }
        let cells = inner.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        return cells.isEmpty ? nil : cells
    }

    private static func parseTableAlignments(_ separatorLine: String) -> [String]? {
        guard let cells = splitTableRow(separatorLine), !cells.isEmpty else { return nil }
        var alignments: [String] = []
        for cell in cells {
            guard cell.range(of: "^:?-{3,}:?$", options: .regularExpression) != nil else { return nil }
            if cell.hasPrefix(":") && cell.hasSuffix(":") {
                alignments.append("center")
            } else if cell.hasSuffix(":") {
                alignments.append("right")
            } else {
                alignments.append("left")
            }
        }
        return alignments
    }

    static func mermaidToHTML(_ source: String) -> String {
        if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "<div class=\"mermaid-empty\">Empty Mermaid diagram</div>"
        }
        return "<div class=\"mermaid-standalone\"><div class=\"mermaid\">\(escapeHTML(source))</div></div>"
    }

    static func markdownToHTML(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: .newlines)
        var html: [String] = []
        var inCodeBlock = false
        var codeLanguage = ""
        var codeLines: [String] = []
        var inUL = false
        var inTaskList = false
        var inOL = false
        var blockquoteLines: [String] = []

        func closeLists() {
            if inUL { html.append("</ul>"); inUL = false; inTaskList = false }
            if inOL { html.append("</ol>"); inOL = false }
        }

        func flushBlockquote() {
            guard !blockquoteLines.isEmpty else { return }
            let paragraphs = blockquoteLines.map { "<p>\(formatInline($0))</p>" }.joined()
            html.append("<blockquote>\(paragraphs)</blockquote>")
            blockquoteLines.removeAll()
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                closeLists()
                flushBlockquote()
                if inCodeBlock {
                    let code = codeLines.joined(separator: "\n")
                    if codeLanguage == "mermaid" {
                        html.append("<div class=\"mermaid-block\"><div class=\"mermaid\">\(escapeHTML(code))</div></div>")
                    } else {
                        html.append("<pre><code>\(escapeHTML(code))</code></pre>")
                    }
                    codeLines.removeAll()
                    codeLanguage = ""
                    inCodeBlock = false
                } else {
                    codeLanguage = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                    inCodeBlock = true
                }
                index += 1
                continue
            }
            if inCodeBlock {
                codeLines.append(line)
                index += 1
                continue
            }

            if trimmed.isEmpty {
                closeLists()
                flushBlockquote()
                index += 1
                continue
            }

            if trimmed.hasPrefix("> ") || trimmed == ">" {
                closeLists()
                let content = trimmed.count > 2 ? String(trimmed.dropFirst(2)) : ""
                blockquoteLines.append(content)
                index += 1
                continue
            }
            flushBlockquote()

            if index + 1 < lines.count,
               let headerCells = splitTableRow(trimmed),
               let alignments = parseTableAlignments(lines[index + 1]),
               headerCells.count == alignments.count {
                closeLists()
                var tableHTML = ["<table><thead><tr>"]
                for (colIdx, header) in headerCells.enumerated() {
                    tableHTML.append("<th style=\"text-align:\(alignments[colIdx])\">\(formatInline(header))</th>")
                }
                tableHTML.append("</tr></thead><tbody>")
                index += 2
                while index < lines.count {
                    let rowTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !rowTrimmed.isEmpty, let rowCells = splitTableRow(rowTrimmed) else { break }
                    tableHTML.append("<tr>")
                    for colIdx in 0..<alignments.count {
                        let cellText = colIdx < rowCells.count ? rowCells[colIdx] : ""
                        tableHTML.append("<td style=\"text-align:\(alignments[colIdx])\">\(formatInline(cellText))</td>")
                    }
                    tableHTML.append("</tr>")
                    index += 1
                }
                tableHTML.append("</tbody></table>")
                html.append(tableHTML.joined())
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                closeLists()
                html.append("<hr>")
                index += 1
                continue
            }

            if let headingRange = trimmed.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                closeLists()
                let level = trimmed[headingRange].prefix { $0 == "#" }.count
                let content = String(trimmed[headingRange.upperBound...])
                html.append("<h\(level)>\(formatInline(content))</h\(level)>")
                index += 1
                continue
            }

            if let ulRange = trimmed.range(of: "^[-*+]\\s+", options: .regularExpression) {
                if inOL { html.append("</ol>"); inOL = false }
                let content = String(trimmed[ulRange.upperBound...])
                let isUnchecked = content.hasPrefix("[ ] ")
                let isChecked = content.hasPrefix("[x] ") || content.hasPrefix("[X] ")
                if isUnchecked || isChecked {
                    if inUL && !inTaskList { html.append("</ul>"); inUL = false }
                    if !inUL { html.append("<ul class=\"task-list\">"); inUL = true; inTaskList = true }
                    let label = String(content.dropFirst(4))
                    let checkedAttr = isChecked ? " checked" : ""
                    html.append("<li class=\"task-item\"><input type=\"checkbox\" disabled\(checkedAttr)>\(formatInline(label))</li>")
                } else {
                    if inUL && inTaskList { html.append("</ul>"); inUL = false; inTaskList = false }
                    if !inUL { html.append("<ul>"); inUL = true; inTaskList = false }
                    html.append("<li>\(formatInline(content))</li>")
                }
                index += 1
                continue
            }

            if let olRange = trimmed.range(of: "^\\d+\\.\\s+", options: .regularExpression) {
                if inUL { html.append("</ul>"); inUL = false; inTaskList = false }
                if !inOL { html.append("<ol>"); inOL = true }
                let content = String(trimmed[olRange.upperBound...])
                html.append("<li>\(formatInline(content))</li>")
                index += 1
                continue
            }

            closeLists()
            html.append("<p>\(formatInline(trimmed))</p>")
            index += 1
        }

        if inCodeBlock {
            html.append("<pre><code>\(escapeHTML(codeLines.joined(separator: "\n")))</code></pre>")
        }
        flushBlockquote()
        closeLists()
        return html.joined(separator: "\n")
    }
}
