import AppKit

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    static func fromCSSHex(_ str: String) -> NSColor? {
        var cleaned = str.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        if cleaned.count == 3 {
            cleaned = cleaned.map { "\($0)\($0)" }.joined()
        }
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else { return nil }
        return NSColor(hex: val)
    }
}

enum CodeLanguage: String, CaseIterable {
    case plainText = "Plain Text"
    case html = "HTML"
    case css = "CSS"
    case javascript = "JavaScript"
    case typescript = "TypeScript"
    case json = "JSON"
    case java = "Java"
    case swift = "Swift"
    case rust = "Rust"
    case go = "Go"
    case markdown = "Markdown"

    static func detect(from url: URL?) -> CodeLanguage {
        guard let ext = url?.pathExtension.lowercased() else { return .plainText }
        switch ext {
        case "html", "htm", "xml", "svg": return .html
        case "css", "scss", "less": return .css
        case "js", "mjs", "cjs", "jsx": return .javascript
        case "ts", "tsx": return .typescript
        case "json": return .json
        case "java": return .java
        case "swift": return .swift
        case "rs": return .rust
        case "go": return .go
        case "md", "markdown", "mdown": return .markdown
        default: return .plainText
        }
    }
}

// One Dark Pro — high-contrast, low-eye-strain palette
struct Theme {
    static let background   = NSColor(hex: 0x282C34)
    static let sidebarBg    = NSColor(hex: 0x21252B)
    static let statusBg     = NSColor(hex: 0x1D2026)
    static let gutterBg     = NSColor(hex: 0x282C34)
    static let gutterText   = NSColor(hex: 0x5C6370)
    static let text         = NSColor(hex: 0xABB2BF)
    static let keyword      = NSColor(hex: 0xC678DD) // Purple
    static let string       = NSColor(hex: 0x98C379) // Green
    static let number       = NSColor(hex: 0xD19A66) // Orange
    static let comment      = NSColor(hex: 0x5C6370) // Muted Gray
    static let function     = NSColor(hex: 0x61AFEF) // Blue
    static let typeOrTag    = NSColor(hex: 0xE5C07B) // Gold
    static let attribute    = NSColor(hex: 0xD19A66) // Orange
    static let selection    = NSColor(hex: 0x3E4451)
    static let findMatch    = NSColor(hex: 0xE5C07B, alpha: 0.28)
    static let activeMatch  = NSColor(hex: 0xD19A66, alpha: 0.55)
}

final class HandCursorButton: NSButton {
    private var cursorTrackingArea: NSTrackingArea?
    var onRightClick: (() -> Void)?

    override func rightMouseDown(with event: NSEvent) {
        if let onRightClick = onRightClick {
            onRightClick()
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }
}

extension NSButton {
    /// Applies native macOS 26 Liquid Glass styling when running on macOS 26+,
    /// falling back to a compact rounded bezel on earlier releases.
    func applyLiquidGlassStyle(
        controlSize: NSControl.ControlSize = .small,
        fontSize: CGFloat = 11,
        fixedHeight: CGFloat? = nil,
        circular: Bool = false
    ) {
        self.controlSize = controlSize
        self.font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        if #available(macOS 26.0, *) {
            self.bezelStyle = .glass
            self.borderShape = circular ? .circle : .capsule
            self.tintProminence = .none
            self.contentTintColor = nil
        } else {
            self.bezelStyle = .rounded
            self.contentTintColor = NSColor(white: 0.92, alpha: 1.0)
        }
        if let h = fixedHeight {
            let hc = heightAnchor.constraint(equalToConstant: h)
            hc.identifier = "liquidGlassHeight"
            hc.isActive = true
            if circular {
                let wc = widthAnchor.constraint(equalToConstant: h)
                wc.identifier = "liquidGlassWidth"
                wc.isActive = true
            }
        }
    }

    /// Updates the font, height/width constraints, and optional SF Symbol size for a scaled Liquid Glass button.
    func updateLiquidGlassSize(
        fontSize: CGFloat,
        fixedHeight: CGFloat,
        circular: Bool = false,
        symbolName: String? = nil,
        symbolPointSize: CGFloat? = nil
    ) {
        self.font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        for constraint in constraints {
            if constraint.identifier == "liquidGlassHeight" {
                constraint.constant = fixedHeight
            } else if circular && constraint.identifier == "liquidGlassWidth" {
                constraint.constant = fixedHeight
            }
        }
        if let symbolName = symbolName, let pointSize = symbolPointSize {
            self.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: self.toolTip)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium))
        }
    }
}

enum LiquidGlassChrome {
    /// Wraps a non-button accessory control (such as a drag grip) in a native macOS 26
    /// `NSGlassEffectView` capsule, falling back to a dark translucent pill on older macOS.
    static func wrapInGlassCapsule(_ child: NSView, width: CGFloat, height: CGFloat) -> NSView {
        child.translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = height / 2.0
            glass.contentView = child
            glass.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                glass.widthAnchor.constraint(equalToConstant: width),
                glass.heightAnchor.constraint(equalToConstant: height),
                child.centerXAnchor.constraint(equalTo: glass.centerXAnchor),
                child.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
                child.widthAnchor.constraint(equalToConstant: width - 4),
                child.heightAnchor.constraint(equalToConstant: height - 4)
            ])
            return glass
        } else {
            let box = NSView()
            box.wantsLayer = true
            box.layer?.backgroundColor = NSColor(white: 0.16, alpha: 0.78).cgColor
            box.layer?.cornerRadius = height / 2.0
            box.layer?.borderColor = NSColor(white: 1.0, alpha: 0.12).cgColor
            box.layer?.borderWidth = 0.5
            box.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(child)
            NSLayoutConstraint.activate([
                box.widthAnchor.constraint(equalToConstant: width),
                box.heightAnchor.constraint(equalToConstant: height),
                child.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                child.centerYAnchor.constraint(equalTo: box.centerYAnchor),
                child.widthAnchor.constraint(equalToConstant: width - 4),
                child.heightAnchor.constraint(equalToConstant: height - 4)
            ])
            return box
        }
    }

    /// Embeds a Liquid Glass surface (`NSGlassEffectView` on macOS 26+, `NSVisualEffectView` fallback
    /// on earlier releases) inside `host` and returns the content container view for subviews.
    static func embedInGlassSurface(_ host: NSView, cornerRadius: CGFloat = 16) -> NSView {
        let content = NSView()
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            glass.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(glass)
            NSLayoutConstraint.activate([
                glass.topAnchor.constraint(equalTo: host.topAnchor),
                glass.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                glass.bottomAnchor.constraint(equalTo: host.bottomAnchor)
            ])
        } else {
            let vibrancy = NSVisualEffectView()
            vibrancy.material = .popover
            vibrancy.blendingMode = .withinWindow
            vibrancy.state = .active
            vibrancy.wantsLayer = true
            vibrancy.layer?.cornerRadius = cornerRadius
            vibrancy.layer?.masksToBounds = true
            vibrancy.layer?.borderWidth = 1
            vibrancy.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
            vibrancy.translatesAutoresizingMaskIntoConstraints = false

            content.translatesAutoresizingMaskIntoConstraints = false
            vibrancy.addSubview(content)
            host.addSubview(vibrancy)
            NSLayoutConstraint.activate([
                vibrancy.topAnchor.constraint(equalTo: host.topAnchor),
                vibrancy.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                vibrancy.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                vibrancy.bottomAnchor.constraint(equalTo: host.bottomAnchor),

                content.topAnchor.constraint(equalTo: vibrancy.topAnchor),
                content.leadingAnchor.constraint(equalTo: vibrancy.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: vibrancy.trailingAnchor),
                content.bottomAnchor.constraint(equalTo: vibrancy.bottomAnchor)
            ])
        }
        return content
    }

    /// Creates a translucent search input well suited for placement inside a Liquid Glass panel.
    static func makeGlassSearchContainer(cornerRadius: CGFloat = 10) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        box.layer?.cornerRadius = cornerRadius
        box.layer?.borderWidth = 0.75
        box.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    /// Creates a subtle magnifying-glass icon for search fields inside Liquid Glass panels.
    static func makeSearchIcon() -> NSImageView {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium))
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .horizontal)
        return icon
    }

    /// Creates a 1pt hairline separator for dividing sections inside Liquid Glass surfaces.
    static func makeSeparator() -> NSView {
        let sep = NSView()
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.10).cgColor
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return sep
    }
}

final class SyntaxHighlighter {
    private struct Rule {
        let regex: NSRegularExpression
        let color: NSColor
        let group: Int
    }

    private struct LiteralCommentRule {
        let regex: NSRegularExpression
        let stringGroup: Int
        let commentGroup: Int
    }

    private static func makeRule(_ pattern: String, _ color: NSColor, options: NSRegularExpression.Options = [], group: Int = 0) -> Rule {
        let regex = try! NSRegularExpression(pattern: pattern, options: options)
        return Rule(regex: regex, color: color, group: group)
    }

    private static func makeLiteralCommentRule(_ pattern: String, stringGroup: Int, commentGroup: Int) -> LiteralCommentRule {
        let regex = try! NSRegularExpression(pattern: pattern)
        return LiteralCommentRule(regex: regex, stringGroup: stringGroup, commentGroup: commentGroup)
    }

    private static let hexColorRegex = try! NSRegularExpression(pattern: "#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{3})\\b")

    private static let jsRules: [Rule] = [
        makeRule("\\b(const|let|var|function|return|if|else|for|while|do|switch|case|break|continue|default|try|catch|finally|throw|new|class|extends|super|import|export|from|as|async|await|typeof|instanceof|in|of|this|null|undefined|true|false|delete|void|yield|debugger|with|static|get|set)\\b", Theme.keyword),
        makeRule("\\b(console|window|document|Array|Object|String|Number|Boolean|Promise|Map|Set|JSON|Math|Date|Error|RegExp|fetch|setTimeout|setInterval)\\b", Theme.typeOrTag),
        makeRule("\\b([A-Za-z_$][A-Za-z0-9_$]*)\\s*(?=\\()", Theme.function, group: 1),
        makeRule("\\b\\d+(\\.\\d+)?\\b", Theme.number),
        makeRule("`(?:\\\\.|[^`\\\\])*`|\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'", Theme.string),
        makeRule("//.*", Theme.comment),
        makeRule("/\\*[\\s\\S]*?\\*/", Theme.comment)
    ]

    private static let tsRules: [Rule] = [
        // PascalCase types, interfaces, classes, enums, and React components
        makeRule("\\b[A-Z][A-Za-z0-9_]*\\b", Theme.typeOrTag),
        // Built-in primitive & TypeScript utility types
        makeRule("\\b(string|number|boolean|any|unknown|never|void|object|symbol|bigint|console|window|document|Array|ReadonlyArray|Object|String|Number|Boolean|Promise|Map|Set|WeakMap|WeakSet|Record|Partial|Required|Readonly|Pick|Omit|Exclude|Extract|NonNullable|ReturnType|Parameters|InstanceType|Awaited|JSON|Math|Date|Error|RegExp|fetch|setTimeout|setInterval)\\b", Theme.typeOrTag),
        // Object / interface / type property names (e.g. `foo?: string`)
        makeRule("\\b([A-Za-z_$][A-Za-z0-9_$]*)\\s*\\??:(?!:)", Theme.attribute, group: 1),
        // Decorators (e.g. @Component, @Injectable)
        makeRule("@[A-Za-z_$][A-Za-z0-9_$]*", Theme.attribute),
        // TypeScript & JavaScript keywords
        makeRule("\\b(abstract|as|asserts|async|await|break|case|catch|class|const|continue|debugger|declare|default|delete|do|else|enum|export|extends|false|finally|for|from|function|get|if|implements|import|in|infer|instanceof|interface|is|keyof|let|module|namespace|new|null|of|override|package|private|protected|public|readonly|return|satisfies|set|static|super|switch|this|throw|true|try|type|typeof|undefined|unique|var|while|with|yield)\\b", Theme.keyword),
        // Function & generic function calls (e.g. useState<string>(...))
        makeRule("\\b([A-Za-z_$][A-Za-z0-9_$]*)\\s*(?:<[^<>\\n]+>)?\\s*(?=\\()", Theme.function, group: 1),
        // Numeric literals (hex, binary, octal, underscores, scientific, bigint)
        makeRule("\\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\\d[\\d_]*(?:\\.\\d[\\d_]*)?(?:[eE][+-]?\\d[\\d_]*)?)n?\\b", Theme.number),
        // Strings & template literals
        makeRule("`(?:\\\\.|[^`\\\\])*`|\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'", Theme.string),
        makeRule("//.*", Theme.comment),
        makeRule("/\\*[\\s\\S]*?\\*/", Theme.comment)
    ]

    private static let htmlRules: [Rule] = [
        makeRule("</?([A-Za-z][A-Za-z0-9-]*)", Theme.keyword, group: 1),
        makeRule("\\s([A-Za-z-:]+)(?=\\s*=)", Theme.attribute, group: 1),
        makeRule("\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'", Theme.string),
        makeRule("&[A-Za-z0-9#]+;", Theme.number),
        makeRule("<!DOCTYPE[^>]*>", Theme.typeOrTag, options: .caseInsensitive),
        makeRule("<!--[\\s\\S]*?-->", Theme.comment)
    ]

    private static let scriptBlockRegex = try! NSRegularExpression(
        pattern: "<script\\b[^>]*>([\\s\\S]*?)</script>",
        options: .caseInsensitive
    )
    private static let styleBlockRegex = try! NSRegularExpression(
        pattern: "<style\\b[^>]*>([\\s\\S]*?)</style>",
        options: .caseInsensitive
    )

    private static let cssRules: [Rule] = [
        makeRule("@[A-Za-z-]+", Theme.keyword),
        makeRule("([.#]?[A-Za-z_-][A-Za-z0-9_-]*)\\s*(?=\\{|,)", Theme.function, group: 1),
        makeRule("([A-Za-z-]+)\\s*(?=:)", Theme.typeOrTag, group: 1),
        makeRule("\\b\\d+(\\.\\d+)?(px|em|rem|%|vh|vw|s|ms|deg|fr)?\\b", Theme.number),
        makeRule("\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'", Theme.string),
        makeRule("/\\*[\\s\\S]*?\\*/", Theme.comment)
    ]

    private static let jsonRules: [Rule] = [
        makeRule("\"(?:\\\\.|[^\"\\\\])*\"\\s*(?=:)", Theme.typeOrTag),
        makeRule(":\\s*(\"(?:\\\\.|[^\"\\\\])*\")", Theme.string, group: 1),
        makeRule("\\b(true|false|null)\\b", Theme.keyword),
        makeRule("-?\\b\\d+(\\.\\d+)?([eE][+-]?\\d+)?\\b", Theme.number)
    ]

    private static let javaRules: [Rule] = [
        makeRule("\\b(abstract|assert|boolean|break|byte|case|catch|char|class|const|continue|default|do|double|else|enum|extends|final|finally|float|for|goto|if|implements|import|instanceof|int|interface|long|native|new|package|private|protected|public|record|return|sealed|short|static|strictfp|super|switch|synchronized|this|throw|throws|transient|try|var|void|volatile|while|yield|permits|non-sealed|true|false|null)\\b", Theme.keyword),
        makeRule("@[A-Za-z_][A-Za-z0-9_]*", Theme.attribute),
        makeRule("\\b(String|Object|Integer|Long|Double|Float|Boolean|Character|Byte|Short|Void|System|Math|List|ArrayList|Map|HashMap|Set|HashSet|Optional|Stream|Collections|Arrays|Exception|RuntimeException|Throwable|Thread|Runnable|Override|Deprecated|SuppressWarnings)\\b", Theme.typeOrTag),
        makeRule("\\b([A-Za-z_][A-Za-z0-9_]*)\\s*(?=\\()", Theme.function, group: 1),
        makeRule("\\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|\\d[\\d_]*(?:\\.\\d[\\d_]*)?(?:[eE][+-]?\\d+)?[fFdDlL]?)\\b", Theme.number),
        makeRule("\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'", Theme.string),
        makeRule("//.*", Theme.comment),
        makeRule("/\\*[\\s\\S]*?\\*/", Theme.comment)
    ]

    private static let swiftRules: [Rule] = [
        makeRule("\\b[A-Z][A-Za-z0-9_]*\\b", Theme.typeOrTag),
        makeRule("\\b(actor|any|as|associatedtype|async|await|break|case|catch|class|continue|convenience|default|defer|deinit|do|dynamic|else|enum|extension|fallthrough|false|fileprivate|final|for|func|get|guard|if|import|in|indirect|infix|init|inout|internal|is|isolated|lazy|let|mutating|nil|nonisolated|nonmutating|open|operator|optional|override|package|postfix|precedencegroup|prefix|private|protocol|public|repeat|required|rethrows|return|self|Self|set|some|static|struct|subscript|super|switch|throw|throws|true|try|typealias|unowned|var|weak|where|while)\\b", Theme.keyword),
        makeRule("[@#][A-Za-z_][A-Za-z0-9_]*", Theme.attribute),
        makeRule("\\b([A-Za-z_][A-Za-z0-9_]*)\\s*(?=\\()", Theme.function, group: 1),
        makeRule("\\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\\d[\\d_]*(?:\\.\\d[\\d_]*)?(?:[eE][+-]?\\d[\\d_]*)?)\\b", Theme.number),
        makeRule("\"\"\"[\\s\\S]*?\"\"\"|\"(?:\\\\.|[^\"\\\\])*\"", Theme.string),
        makeRule("//.*", Theme.comment),
        makeRule("/\\*[\\s\\S]*?\\*/", Theme.comment)
    ]

    private static let rustRules: [Rule] = [
        makeRule("\\b[A-Z][A-Za-z0-9_]*\\b", Theme.typeOrTag),
        makeRule("\\b(?:struct|enum|trait|type|union)\\s+([A-Za-z_][A-Za-z0-9_]*)", Theme.typeOrTag, group: 1),
        makeRule("\\b(i8|i16|i32|i64|i128|isize|u8|u16|u32|u64|u128|usize|f32|f64|bool|char|str)\\b", Theme.typeOrTag),
        makeRule("\\bfn\\s+([A-Za-z_][A-Za-z0-9_]*)", Theme.function, group: 1),
        makeRule("\\b([a-z_][A-Za-z0-9_]*)\\s*(?:::<[^<>\\n]*(?:<[^<>\\n]*>[^<>\\n]*)*>)?\\s*(?=\\()", Theme.function, group: 1),
        makeRule("\\b[A-Za-z_][A-Za-z0-9_]*!", Theme.function),
        makeRule("\\b(abstract|as|async|await|become|box|break|const|continue|crate|do|dyn|else|enum|extern|false|final|fn|for|gen|if|impl|in|let|loop|macro|macro_rules|match|mod|move|mut|override|priv|pub|ref|return|self|Self|static|struct|super|trait|true|try|type|typeof|union|unsafe|unsized|use|virtual|where|while|yield)\\b", Theme.keyword),
        makeRule("#!?\\[[A-Za-z_][A-Za-z0-9_:]*", Theme.attribute),
        makeRule("'[A-Za-z_][A-Za-z0-9_]*\\b(?!')", Theme.attribute),
        makeRule("\\b(?:0x[0-9a-fA-F_]+|0o[0-7_]+|0b[01_]+|\\d[\\d_]*(?:\\.\\d[\\d_]*)?(?:[eE][+-]?\\d[\\d_]*)?)(?:[iu](?:8|16|32|64|128|size)|f(?:32|64))?\\b", Theme.number)
    ]

    private static let rustLiteralCommentRule = makeLiteralCommentRule(
        "(\\b[bc]?r\"[^\"]*\"|\\b[bc]?r(#++)\"[\\s\\S]*?\"\\2|(?:\\b[bc])?\"(?:\\\\.|[^\"\\\\])*\"|(?:\\bb)?'(?:\\\\(?:x[0-9a-fA-F]{2}|u\\{[0-9a-fA-F_]+\\}|.)|[^'\\\\\\n])')|(//.*|/\\*[\\s\\S]*?\\*/)",
        stringGroup: 1,
        commentGroup: 3
    )

    private static let goRules: [Rule] = [
        makeRule("\\b[A-Z][A-Za-z0-9_]*\\b", Theme.typeOrTag),
        makeRule("\\btype\\s+([A-Za-z_][A-Za-z0-9_]*)", Theme.typeOrTag, group: 1),
        makeRule("\\b(any|bool|byte|comparable|complex64|complex128|error|float32|float64|int|int8|int16|int32|int64|rune|string|uint|uint8|uint16|uint32|uint64|uintptr)\\b", Theme.typeOrTag),
        makeRule("\\b([A-Za-z_][A-Za-z0-9_]*)\\s*(?:\\[[^\\[\\]\\n;{}\"]+\\])?\\s*(?=\\()", Theme.function, group: 1),
        makeRule("\\b(break|case|chan|const|continue|default|defer|else|fallthrough|for|func|go|goto|if|import|interface|map|package|range|return|select|struct|switch|type|var|true|false|nil|iota)\\b", Theme.keyword),
        makeRule("\\b(?:0[xX][0-9a-fA-F_]+(?:\\.[0-9a-fA-F_]+)?(?:[pP][+-]?[0-9_]+)?|0[oO][0-7_]+|0[bB][01_]+|\\d[\\d_]*(?:\\.\\d[\\d_]*)?(?:[eE][+-]?\\d[\\d_]*)?)i?\\b", Theme.number)
    ]

    private static let goLiteralCommentRule = makeLiteralCommentRule(
        "(`[^`]*`|\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\(?:x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8}|[0-7]{3}|.)|[^'\\\\\\n])')|(//.*|/\\*[\\s\\S]*?\\*/)",
        stringGroup: 1,
        commentGroup: 2
    )

    private static let markdownRules: [Rule] = [
        makeRule("^#{1,6}\\s+.*$", Theme.function, options: [.anchorsMatchLines]),
        makeRule("^>\\s+.*$", Theme.comment, options: [.anchorsMatchLines]),
        makeRule("^\\s*(?:---|\\*\\*\\*|___)\\s*$", Theme.comment, options: [.anchorsMatchLines]),
        makeRule("^\\s*(?:[-*+]|\\d+\\.)\\s+", Theme.keyword, options: [.anchorsMatchLines]),
        makeRule("\\*\\*[^*\\n]+\\*\\*|__[^_\\n]+__", Theme.typeOrTag),
        makeRule("(?<!\\*)\\*(?!\\*)[^*\\n]+\\*(?!\\*)|(?<!_)_(?!_)[^_\\n]+_(?!_)", Theme.attribute),
        makeRule("!?\\[[^\\]]*\\]\\([^)]+\\)", Theme.function),
        makeRule("`[^`\\n]+`", Theme.string),
        makeRule("```[\\s\\S]*?```", Theme.string)
    ]

    private static var cachedFont: NSFont?
    private static var cachedBaseAttrs: [NSAttributedString.Key: Any] = [:]

    static func highlight(textStorage: NSTextStorage, language: CodeLanguage, font: NSFont, range targetRange: NSRange? = nil) {
        let string = textStorage.string
        let totalLength = (string as NSString).length
        guard totalLength > 0 else { return }

        let range: NSRange
        if let targetRange = targetRange {
            let clampedLoc = max(0, min(targetRange.location, totalLength))
            let clampedLen = max(0, min(targetRange.length, totalLength - clampedLoc))
            range = NSRange(location: clampedLoc, length: clampedLen)
        } else {
            range = NSRange(location: 0, length: totalLength)
        }
        guard range.length > 0 else { return }

        if cachedFont !== font {
            cachedFont = font
            cachedBaseAttrs = [
                .foregroundColor: Theme.text,
                .font: font
            ]
        }

        textStorage.beginEditing()
        textStorage.setAttributes(cachedBaseAttrs, range: range)

        let rules: [Rule]
        let literalCommentRule: LiteralCommentRule?
        switch language {
        case .javascript: rules = jsRules; literalCommentRule = nil
        case .typescript: rules = tsRules; literalCommentRule = nil
        case .html: rules = htmlRules; literalCommentRule = nil
        case .css: rules = cssRules; literalCommentRule = nil
        case .json: rules = jsonRules; literalCommentRule = nil
        case .java: rules = javaRules; literalCommentRule = nil
        case .swift: rules = swiftRules; literalCommentRule = nil
        case .rust: rules = rustRules; literalCommentRule = rustLiteralCommentRule
        case .go: rules = goRules; literalCommentRule = goLiteralCommentRule
        case .markdown: rules = markdownRules; literalCommentRule = nil
        case .plainText: rules = []; literalCommentRule = nil
        }

        applyRules(rules, to: textStorage, string: string, range: range)
        if let literalCommentRule = literalCommentRule {
            applyLiteralsAndComments(literalCommentRule, to: textStorage, string: string, range: range)
        }

        // Highlight embedded <script> (JS) and <style> (CSS) blocks inside HTML
        if language == .html {
            scriptBlockRegex.enumerateMatches(in: string, options: [], range: range) { match, _, _ in
                guard let match = match, match.numberOfRanges > 1 else { return }
                let innerRange = match.range(at: 1)
                if innerRange.location != NSNotFound && innerRange.length > 0 {
                    textStorage.addAttribute(.foregroundColor, value: Theme.text, range: innerRange)
                    applyRules(jsRules, to: textStorage, string: string, range: innerRange)
                }
            }
            styleBlockRegex.enumerateMatches(in: string, options: [], range: range) { match, _, _ in
                guard let match = match, match.numberOfRanges > 1 else { return }
                let innerRange = match.range(at: 1)
                if innerRange.location != NSNotFound && innerRange.length > 0 {
                    textStorage.addAttribute(.foregroundColor, value: Theme.text, range: innerRange)
                    applyRules(cssRules, to: textStorage, string: string, range: innerRange)
                }
            }
        }

        // Visual color underline for hex color literals in web files
        if language == .css || language == .html || language == .javascript || language == .typescript {
            let nsString = string as NSString
            hexColorRegex.enumerateMatches(in: string, options: [], range: range) { match, _, _ in
                guard let match = match else { return }
                let hexStr = nsString.substring(with: match.range)
                if let swatchColor = NSColor.fromCSSHex(hexStr) {
                    textStorage.addAttributes([
                        .underlineStyle: NSUnderlineStyle.thick.rawValue,
                        .underlineColor: swatchColor
                    ], range: match.range)
                }
            }
        }

        textStorage.endEditing()
    }

    private static func applyRules(_ rules: [Rule], to textStorage: NSTextStorage, string: String, range: NSRange) {
        for rule in rules {
            rule.regex.enumerateMatches(in: string, options: [], range: range) { match, _, _ in
                guard let match = match, match.numberOfRanges > rule.group else { return }
                let matchRange = match.range(at: rule.group)
                if matchRange.location != NSNotFound {
                    textStorage.addAttribute(.foregroundColor, value: rule.color, range: matchRange)
                }
            }
        }
    }

    private static func applyLiteralsAndComments(_ rule: LiteralCommentRule, to textStorage: NSTextStorage, string: String, range: NSRange) {
        rule.regex.enumerateMatches(in: string, options: [], range: range) { match, _, _ in
            guard let match = match else { return }
            if match.numberOfRanges > rule.stringGroup {
                let stringRange = match.range(at: rule.stringGroup)
                if stringRange.location != NSNotFound {
                    textStorage.addAttribute(.foregroundColor, value: Theme.string, range: stringRange)
                    return
                }
            }
            if match.numberOfRanges > rule.commentGroup {
                let commentRange = match.range(at: rule.commentGroup)
                if commentRange.location != NSNotFound {
                    textStorage.addAttribute(.foregroundColor, value: Theme.comment, range: commentRange)
                }
            }
        }
    }
}
