import AppKit
import WebKit

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

final class WebViewPane: NSView, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, NSTextFieldDelegate {
    private let header = TerminalHeaderView()
    private let grip = DragGripView(tooltip: "Drag WebView to Reposition")
    private let backBtn: HandCursorButton
    private let forwardBtn: HandCursorButton
    private let reloadBtn: HandCursorButton
    private let urlContainer = NSView()
    private let urlIconView = NSImageView()
    private let urlField = NSTextField()
    private let clearUrlBtn: HandCursorButton
    private let progressBar = NSView()
    private var progressWidthConstraint: NSLayoutConstraint?
    private var progressObservation: NSKeyValueObservation?
    private let passkeyBanner = NSView()
    private let passkeyLabel = NSTextField(labelWithString: "Passkeys aren't supported in embedded WebViews without an Apple browser entitlement.")
    private let webView: WKWebView

    var onClose: (() -> Void)?
    var onSplitPane: (() -> Void)?
    var onDragMoved: ((NSEvent) -> Void)? {
        get { header.onDragMoved }
        set { header.onDragMoved = newValue }
    }
    var onDragEnded: ((NSEvent) -> Void)? {
        get { header.onDragEnded }
        set { header.onDragEnded = newValue }
    }

    private var isLoadingPage = false
    private var isEditingURL = false

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        let passkeyHookJS = """
        (function() {
            if (!navigator.credentials || window.__sublitePasskeyHooked) return;
            window.__sublitePasskeyHooked = true;
            const origGet = navigator.credentials.get.bind(navigator.credentials);
            const origCreate = navigator.credentials.create.bind(navigator.credentials);
            function notifyFailure(action, err) {
                try {
                    window.webkit.messageHandlers.passkeyNotice.postMessage({
                        action: action,
                        error: err ? (err.name + ': ' + err.message) : 'Failed'
                    });
                } catch (_) {}
            }
            navigator.credentials.get = function(options) {
                const p = origGet(options);
                if (options && options.publicKey) {
                    return p.catch(err => { notifyFailure('get', err); throw err; });
                }
                return p;
            };
            navigator.credentials.create = function(options) {
                const p = origCreate(options);
                if (options && options.publicKey) {
                    return p.catch(err => { notifyFailure('create', err); throw err; });
                }
                return p;
            };
        })();
        """
        let passkeyScript = WKUserScript(source: passkeyHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        config.userContentController.addUserScript(passkeyScript)

        webView = WKWebView(frame: .zero, configuration: config)

        let backImg = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) ?? NSImage()
        backBtn = HandCursorButton(image: backImg, target: nil, action: nil)

        let fwdImg = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) ?? NSImage()
        forwardBtn = HandCursorButton(image: fwdImg, target: nil, action: nil)

        let reloadImg = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Reload")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) ?? NSImage()
        reloadBtn = HandCursorButton(image: reloadImg, target: nil, action: nil)

        let clearImg = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear URL")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)) ?? NSImage()
        clearUrlBtn = HandCursorButton(image: clearImg, target: nil, action: nil)

        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        LiquidGlassChrome.applyPaneStyle(self, cornerRadius: 10)

        webView.configuration.userContentController.add(WeakScriptMessageHandler(self), name: "passkeyNotice")

        setupUI()
        loadStartPage()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func setupUI() {
        header.wantsLayer = true
        header.layer?.backgroundColor = Theme.sidebarBg.cgColor
        header.translatesAutoresizingMaskIntoConstraints = false
        header.onClick = { [weak self] in self?.focusWebView() }

        grip.translatesAutoresizingMaskIntoConstraints = false
        grip.setContentCompressionResistancePriority(.required, for: .horizontal)
        grip.onDragMoved = { [weak self] event in self?.header.onDragMoved?(event) }
        grip.onDragEnded = { [weak self] event in self?.header.onDragEnded?(event) }

        for (btn, tip, action) in [
            (backBtn, "Back", #selector(goBackClicked)),
            (forwardBtn, "Forward", #selector(goForwardClicked)),
            (reloadBtn, "Reload", #selector(reloadClicked))
        ] as [(HandCursorButton, String, Selector)] {
            btn.target = self
            btn.action = action
            btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20, circular: true)
            btn.toolTip = tip
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.translatesAutoresizingMaskIntoConstraints = false
        }

        urlContainer.translatesAutoresizingMaskIntoConstraints = false
        urlContainer.wantsLayer = true
        urlContainer.layer?.backgroundColor = Theme.statusBg.cgColor
        urlContainer.layer?.cornerRadius = 11
        urlContainer.layer?.borderWidth = 1
        urlContainer.layer?.borderColor = NSColor(white: 1.0, alpha: 0.10).cgColor
        urlContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let urlClick = NSClickGestureRecognizer(target: self, action: #selector(urlContainerClicked))
        urlContainer.addGestureRecognizer(urlClick)

        urlIconView.translatesAutoresizingMaskIntoConstraints = false
        urlIconView.imageScaling = .scaleProportionallyDown
        urlIconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        urlField.translatesAutoresizingMaskIntoConstraints = false
        urlField.delegate = self
        urlField.font = NSFont.systemFont(ofSize: 11.5)
        urlField.textColor = Theme.text
        urlField.backgroundColor = .clear
        urlField.isBezeled = false
        urlField.isBordered = false
        urlField.drawsBackground = false
        urlField.focusRingType = .none
        urlField.lineBreakMode = .byTruncatingTail
        urlField.cell?.usesSingleLineMode = true
        urlField.cell?.isScrollable = true
        urlField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        urlField.placeholderAttributedString = NSAttributedString(
            string: "Search or enter URL (localhost:3000, https://...)",
            attributes: [
                .foregroundColor: NSColor(white: 0.48, alpha: 1.0),
                .font: NSFont.systemFont(ofSize: 11.5)
            ]
        )

        clearUrlBtn.translatesAutoresizingMaskIntoConstraints = false
        clearUrlBtn.isBordered = false
        clearUrlBtn.bezelStyle = .inline
        clearUrlBtn.contentTintColor = NSColor(white: 0.55, alpha: 1.0)
        clearUrlBtn.target = self
        clearUrlBtn.action = #selector(clearURLClicked)
        clearUrlBtn.toolTip = "Clear URL"
        clearUrlBtn.isHidden = true
        clearUrlBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        urlContainer.addSubview(urlIconView)
        urlContainer.addSubview(urlField)
        urlContainer.addSubview(clearUrlBtn)

        let splitBtn = makeHeaderButton("Split", action: #selector(splitPaneClicked), tooltip: "New Parallel WebView Pane")
        let externalBtn = makeSymbolButton("safari", action: #selector(openExternalClicked), tooltip: "Open in Default Browser")
        let closeBtn = makeSymbolButton("xmark", action: #selector(closeClicked), tooltip: "Close WebView Pane")
        for btn in [splitBtn, externalBtn, closeBtn] {
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        }

        let headerSeparator = LiquidGlassChrome.makeSeparator()

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.wantsLayer = true
        progressBar.layer?.backgroundColor = Theme.function.cgColor
        progressBar.alphaValue = 0

        header.addSubview(grip)
        header.addSubview(backBtn)
        header.addSubview(forwardBtn)
        header.addSubview(reloadBtn)
        header.addSubview(urlContainer)
        header.addSubview(splitBtn)
        header.addSubview(externalBtn)
        header.addSubview(closeBtn)
        header.addSubview(headerSeparator)
        header.addSubview(progressBar)

        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = Theme.background
        }
        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }
        webView.allowsBackForwardNavigationGestures = true

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            DispatchQueue.main.async {
                self?.updateProgressBar(progress: webView.estimatedProgress)
            }
        }

        addSubview(webView)
        addSubview(passkeyBanner)
        addSubview(header)

        setupPasskeyBanner()

        let pWidth = progressBar.widthAnchor.constraint(equalTo: header.widthAnchor, multiplier: 0.0)
        progressWidthConstraint = pWidth

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 34),

            grip.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 8),
            grip.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            backBtn.leadingAnchor.constraint(equalTo: grip.trailingAnchor, constant: 6),
            backBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            forwardBtn.leadingAnchor.constraint(equalTo: backBtn.trailingAnchor, constant: 3),
            forwardBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            reloadBtn.leadingAnchor.constraint(equalTo: forwardBtn.trailingAnchor, constant: 3),
            reloadBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            closeBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            closeBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            externalBtn.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -6),
            externalBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            splitBtn.trailingAnchor.constraint(equalTo: externalBtn.leadingAnchor, constant: -6),
            splitBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            urlContainer.leadingAnchor.constraint(equalTo: reloadBtn.trailingAnchor, constant: 8),
            urlContainer.trailingAnchor.constraint(equalTo: splitBtn.leadingAnchor, constant: -8),
            urlContainer.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            urlContainer.heightAnchor.constraint(equalToConstant: 22),

            urlIconView.leadingAnchor.constraint(equalTo: urlContainer.leadingAnchor, constant: 9),
            urlIconView.centerYAnchor.constraint(equalTo: urlContainer.centerYAnchor),
            urlIconView.widthAnchor.constraint(equalToConstant: 12),
            urlIconView.heightAnchor.constraint(equalToConstant: 12),

            clearUrlBtn.trailingAnchor.constraint(equalTo: urlContainer.trailingAnchor, constant: -7),
            clearUrlBtn.centerYAnchor.constraint(equalTo: urlContainer.centerYAnchor),
            clearUrlBtn.widthAnchor.constraint(equalToConstant: 14),
            clearUrlBtn.heightAnchor.constraint(equalToConstant: 14),

            urlField.leadingAnchor.constraint(equalTo: urlIconView.trailingAnchor, constant: 6),
            urlField.trailingAnchor.constraint(equalTo: clearUrlBtn.leadingAnchor, constant: -4),
            urlField.centerYAnchor.constraint(equalTo: urlContainer.centerYAnchor),

            headerSeparator.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            headerSeparator.bottomAnchor.constraint(equalTo: header.bottomAnchor),

            progressBar.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            progressBar.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 1.5),
            pWidth,

            webView.topAnchor.constraint(equalTo: header.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),

            passkeyBanner.topAnchor.constraint(equalTo: header.bottomAnchor),
            passkeyBanner.leadingAnchor.constraint(equalTo: leadingAnchor),
            passkeyBanner.trailingAnchor.constraint(equalTo: trailingAnchor),
            passkeyBanner.heightAnchor.constraint(equalToConstant: 32)
        ])

        updateNavButtons()
        updateURLBarChrome()
    }

    private func setupPasskeyBanner() {
        passkeyBanner.translatesAutoresizingMaskIntoConstraints = false
        passkeyBanner.wantsLayer = true
        passkeyBanner.layer?.backgroundColor = Theme.statusBg.cgColor
        passkeyBanner.isHidden = true

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.image = NSImage(systemSymbolName: "key.fill", accessibilityDescription: "Passkey")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        icon.contentTintColor = Theme.function

        passkeyLabel.translatesAutoresizingMaskIntoConstraints = false
        passkeyLabel.font = NSFont.systemFont(ofSize: 11.5)
        passkeyLabel.textColor = Theme.text
        passkeyLabel.lineBreakMode = .byTruncatingTail

        let openBtn = makeHeaderButton("Open in Browser", action: #selector(openExternalClicked), tooltip: "Open in Default Browser for Passkey Sign-In")
        let dismissBtn = makeSymbolButton("xmark", action: #selector(dismissPasskeyBanner), tooltip: "Dismiss")
        let sep = LiquidGlassChrome.makeSeparator()

        passkeyBanner.addSubview(icon)
        passkeyBanner.addSubview(passkeyLabel)
        passkeyBanner.addSubview(openBtn)
        passkeyBanner.addSubview(dismissBtn)
        passkeyBanner.addSubview(sep)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: passkeyBanner.leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: passkeyBanner.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 14),
            icon.heightAnchor.constraint(equalToConstant: 14),

            dismissBtn.trailingAnchor.constraint(equalTo: passkeyBanner.trailingAnchor, constant: -8),
            dismissBtn.centerYAnchor.constraint(equalTo: passkeyBanner.centerYAnchor),

            openBtn.trailingAnchor.constraint(equalTo: dismissBtn.leadingAnchor, constant: -6),
            openBtn.centerYAnchor.constraint(equalTo: passkeyBanner.centerYAnchor),

            passkeyLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            passkeyLabel.trailingAnchor.constraint(lessThanOrEqualTo: openBtn.leadingAnchor, constant: -8),
            passkeyLabel.centerYAnchor.constraint(equalTo: passkeyBanner.centerYAnchor),

            sep.leadingAnchor.constraint(equalTo: passkeyBanner.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: passkeyBanner.trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: passkeyBanner.bottomAnchor)
        ])
    }

    @objc private func dismissPasskeyBanner() {
        passkeyBanner.isHidden = true
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "passkeyNotice" else { return }
        DispatchQueue.main.async { [weak self] in
            self?.passkeyBanner.isHidden = false
        }
    }

    private func makeHeaderButton(_ title: String, action: Selector, tooltip: String) -> HandCursorButton {
        let btn = HandCursorButton(title: title, target: self, action: action)
        btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20)
        btn.toolTip = tooltip
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }

    private func makeSymbolButton(_ symbolName: String, action: Selector, tooltip: String) -> HandCursorButton {
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
        let btn = HandCursorButton(image: img ?? NSImage(), target: self, action: action)
        btn.applyLiquidGlassStyle(controlSize: .small, fontSize: 10.5, fixedHeight: 20, circular: true)
        btn.toolTip = tooltip
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }

    func focusURLBar() {
        window?.makeFirstResponder(urlField)
        urlField.currentEditor()?.selectAll(nil)
    }

    func focusWebView() {
        window?.makeFirstResponder(webView)
    }

    var currentPageZoom: CGFloat { webView.pageZoom }
    var currentURLString: String { urlField.stringValue }

    static func resolveURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let urlString: String
        if trimmed.contains("://") {
            urlString = trimmed
        } else if trimmed.hasPrefix("localhost")
            || trimmed.hasPrefix("127.0.0.1")
            || trimmed.hasPrefix("0.0.0.0")
            || trimmed.hasPrefix("[::1]")
            || trimmed.contains(".local") {
            urlString = "http://\(trimmed)"
        } else if !trimmed.contains(" ") && trimmed.contains(".") {
            urlString = "https://\(trimmed)"
        } else {
            let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
            urlString = "https://www.google.com/search?q=\(encoded)"
        }

        return URL(string: urlString)
    }

    func loadURLString(_ raw: String) {
        guard let url = Self.resolveURL(from: raw) else { return }
        urlField.stringValue = url.absoluteString
        updateURLBarChrome()
        webView.load(URLRequest(url: url))
    }

    func zoomIn() {
        webView.pageZoom = min(3.0, webView.pageZoom + 0.1)
    }

    func zoomOut() {
        webView.pageZoom = max(0.5, webView.pageZoom - 0.1)
    }

    func resetZoom() {
        webView.pageZoom = 1.0
    }

    func cleanup() {
        progressObservation?.invalidate()
        progressObservation = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "passkeyNotice")
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    private func loadStartPage() {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
            :root { color-scheme: dark; }
            body {
                margin: 0;
                min-height: 100vh;
                background: #282C34;
                color: #ABB2BF;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
                display: flex;
                align-items: center;
                justify-content: center;
            }
            .card {
                text-align: center;
                padding: 28px 32px;
                max-width: 440px;
            }
            h2 {
                margin: 0 0 8px 0;
                font-size: 16px;
                font-weight: 600;
                color: #E5E9F0;
            }
            p {
                margin: 0 0 18px 0;
                font-size: 12.5px;
                color: #7F848E;
            }
            .chips {
                display: flex;
                flex-wrap: wrap;
                gap: 8px;
                justify-content: center;
            }
            a {
                display: inline-block;
                padding: 6px 12px;
                border-radius: 6px;
                background: #21252B;
                border: 1px solid rgba(255,255,255,0.1);
                color: #61AFEF;
                text-decoration: none;
                font-size: 12px;
            }
            a:hover {
                background: #2C313A;
                border-color: rgba(97,175,239,0.5);
            }
        </style>
        </head>
        <body>
            <div class="card">
                <h2>WebView</h2>
                <p>Enter a URL in the bar above, or open a quick link:</p>
                <div class="chips">
                    <a href="http://localhost:3000">localhost:3000</a>
                    <a href="http://localhost:5173">localhost:5173</a>
                    <a href="http://localhost:8080">localhost:8080</a>
                    <a href="https://www.google.com">Google</a>
                    <a href="https://github.com">GitHub</a>
                </div>
            </div>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    private func updateNavButtons() {
        backBtn.isEnabled = webView.canGoBack
        backBtn.alphaValue = webView.canGoBack ? 1.0 : 0.45
        forwardBtn.isEnabled = webView.canGoForward
        forwardBtn.alphaValue = webView.canGoForward ? 1.0 : 0.45

        let symbol = isLoadingPage ? "xmark" : "arrow.clockwise"
        let tip = isLoadingPage ? "Stop Loading" : "Reload"
        reloadBtn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)) ?? NSImage()
        reloadBtn.toolTip = tip
    }

    private func updateURLBarChrome() {
        let text = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeURL = webView.url
        let isHTTPS = (activeURL?.scheme == "https") || text.hasPrefix("https://")
        let hasURL = !text.isEmpty && activeURL?.scheme != "about"

        let symbolName: String
        let tint: NSColor
        if isHTTPS {
            symbolName = "lock.fill"
            tint = Theme.string
        } else if hasURL || !text.isEmpty {
            symbolName = "globe"
            tint = NSColor(white: 0.58, alpha: 1.0)
        } else {
            symbolName = "magnifyingglass"
            tint = NSColor(white: 0.50, alpha: 1.0)
        }

        urlIconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
        urlIconView.contentTintColor = tint

        clearUrlBtn.isHidden = !isEditingURL || urlField.stringValue.isEmpty

        if isEditingURL {
            urlContainer.layer?.borderColor = Theme.function.withAlphaComponent(0.70).cgColor
            urlContainer.layer?.borderWidth = 1.25
        } else {
            urlContainer.layer?.borderColor = NSColor(white: 1.0, alpha: 0.10).cgColor
            urlContainer.layer?.borderWidth = 1.0
        }
    }

    private func updateProgressBar(progress: Double) {
        let clamped = max(0.0, min(1.0, progress))
        progressWidthConstraint?.isActive = false
        progressWidthConstraint = progressBar.widthAnchor.constraint(equalTo: header.widthAnchor, multiplier: CGFloat(clamped))
        progressWidthConstraint?.isActive = true

        if isLoadingPage && clamped < 1.0 {
            progressBar.alphaValue = 1.0
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                progressBar.animator().alphaValue = 0.0
            }
        }
    }

    // MARK: - Actions
    @objc private func urlContainerClicked() {
        focusURLBar()
    }

    @objc private func clearURLClicked() {
        urlField.stringValue = ""
        focusURLBar()
        updateURLBarChrome()
    }
    @objc private func goBackClicked() {
        if webView.canGoBack { webView.goBack() }
    }

    @objc private func goForwardClicked() {
        if webView.canGoForward { webView.goForward() }
    }

    @objc private func reloadClicked() {
        if isLoadingPage {
            webView.stopLoading()
        } else if webView.url != nil && webView.url?.scheme != "about" {
            webView.reload()
        } else {
            loadURLString(urlField.stringValue)
        }
    }

    @objc private func splitPaneClicked() {
        onSplitPane?()
    }

    @objc private func openExternalClicked() {
        if let url = webView.url, url.scheme == "http" || url.scheme == "https" {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func closeClicked() {
        onClose?()
    }

    // MARK: - NSTextFieldDelegate
    func controlTextDidBeginEditing(_ obj: Notification) {
        isEditingURL = true
        updateURLBarChrome()
    }

    func controlTextDidChange(_ obj: Notification) {
        updateURLBarChrome()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        isEditingURL = false
        updateURLBarChrome()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            loadURLString(urlField.stringValue)
            focusWebView()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if let url = webView.url, url.scheme != "about" {
                urlField.stringValue = url.absoluteString
            } else {
                urlField.stringValue = ""
            }
            focusWebView()
            return true
        }
        return false
    }

    // MARK: - WKNavigationDelegate
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoadingPage = true
        passkeyBanner.isHidden = true
        if let url = webView.url, url.scheme != "about" {
            urlField.stringValue = url.absoluteString
        }
        updateNavButtons()
        updateURLBarChrome()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let url = webView.url, url.scheme != "about" {
            urlField.stringValue = url.absoluteString
        }
        updateNavButtons()
        updateURLBarChrome()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoadingPage = false
        if let url = webView.url, url.scheme != "about" {
            urlField.stringValue = url.absoluteString
        }
        updateNavButtons()
        updateURLBarChrome()
        updateProgressBar(progress: 1.0)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoadingPage = false
        updateNavButtons()
        updateProgressBar(progress: 1.0)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoadingPage = false
        updateNavButtons()
        updateProgressBar(progress: 1.0)
    }

    // MARK: - WKUIDelegate
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}
