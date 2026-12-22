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
    case mermaid = "Mermaid"

    var isCodeFile: Bool {
        switch self {
        case .plainText, .markdown, .mermaid:
            return false
        case .html, .css, .javascript, .typescript, .json, .java, .swift, .rust, .go:
            return true
        }
    }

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
        case "mmd", "mermaid": return .mermaid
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

    /// Applies subtle Liquid UI continuous rounded corners and a crisp hairline border to a workspace pane.
    static func applyPaneStyle(_ view: NSView, cornerRadius: CGFloat = 10) {
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 0.75
        view.layer?.borderColor = NSColor(white: 1.0, alpha: 0.08).cgColor
    }
}

/// Custom split view with a clean, uniform gap between rounded workspace panes instead of a harsh 1pt divider line.
final class PaneSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 6 }
    override var dividerColor: NSColor { .clear }

    override func drawDivider(in rect: NSRect) {
        // Transparent divider so the underlying workspace canvas separates rounded cards cleanly.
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

    private struct LanguageProfile {
        let keywords: Set<String>
        let builtins: Set<String>
        let highlightPascalCase: Bool
        let allowDollarIdent: Bool
        let supportsBacktickString: Bool
        let supportsSingleQuoteString: Bool
        let supportsTripleQuoteString: Bool
        let supportsAtAttribute: Bool
        let supportsHashAttribute: Bool
        let supportsPropertyColon: Bool
        let supportsRustExtras: Bool
    }

    private static let jsProfile = LanguageProfile(
        keywords: ["const", "let", "var", "function", "return", "if", "else", "for", "while", "do", "switch", "case", "break", "continue", "default", "try", "catch", "finally", "throw", "new", "class", "extends", "super", "import", "export", "from", "as", "async", "await", "typeof", "instanceof", "in", "of", "this", "null", "undefined", "true", "false", "delete", "void", "yield", "debugger", "with", "static", "get", "set"],
        builtins: ["console", "window", "document", "Array", "Object", "String", "Number", "Boolean", "Promise", "Map", "Set", "JSON", "Math", "Date", "Error", "RegExp", "fetch", "setTimeout", "setInterval"],
        highlightPascalCase: false,
        allowDollarIdent: true,
        supportsBacktickString: true,
        supportsSingleQuoteString: true,
        supportsTripleQuoteString: false,
        supportsAtAttribute: false,
        supportsHashAttribute: false,
        supportsPropertyColon: false,
        supportsRustExtras: false
    )

    private static let tsProfile = LanguageProfile(
        keywords: ["abstract", "as", "asserts", "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "declare", "default", "delete", "do", "else", "enum", "export", "extends", "false", "finally", "for", "from", "function", "get", "if", "implements", "import", "in", "infer", "instanceof", "interface", "is", "keyof", "let", "module", "namespace", "new", "null", "of", "override", "package", "private", "protected", "public", "readonly", "return", "satisfies", "set", "static", "super", "switch", "this", "throw", "true", "type", "typeof", "undefined", "unique", "var", "while", "with", "yield"],
        builtins: ["string", "number", "boolean", "any", "unknown", "never", "void", "object", "symbol", "bigint", "console", "window", "document", "Array", "ReadonlyArray", "Object", "String", "Number", "Boolean", "Promise", "Map", "Set", "WeakMap", "WeakSet", "Record", "Partial", "Required", "Readonly", "Pick", "Omit", "Exclude", "Extract", "NonNullable", "ReturnType", "Parameters", "InstanceType", "Awaited", "JSON", "Math", "Date", "Error", "RegExp", "fetch", "setTimeout", "setInterval"],
        highlightPascalCase: true,
        allowDollarIdent: true,
        supportsBacktickString: true,
        supportsSingleQuoteString: true,
        supportsTripleQuoteString: false,
        supportsAtAttribute: true,
        supportsHashAttribute: false,
        supportsPropertyColon: true,
        supportsRustExtras: false
    )

    private static let javaProfile = LanguageProfile(
        keywords: ["abstract", "assert", "boolean", "break", "byte", "case", "catch", "char", "class", "const", "continue", "default", "do", "double", "else", "enum", "extends", "final", "finally", "float", "for", "goto", "if", "implements", "import", "instanceof", "int", "interface", "long", "native", "new", "package", "private", "protected", "public", "record", "return", "sealed", "short", "static", "strictfp", "super", "switch", "synchronized", "this", "throw", "throws", "transient", "try", "var", "void", "volatile", "while", "yield", "permits", "non-sealed", "true", "false", "null"],
        builtins: ["String", "Object", "Integer", "Long", "Double", "Float", "Boolean", "Character", "Byte", "Short", "Void", "System", "Math", "List", "ArrayList", "Map", "HashMap", "Set", "HashSet", "Optional", "Stream", "Collections", "Arrays", "Exception", "RuntimeException", "Throwable", "Thread", "Runnable", "Override", "Deprecated", "SuppressWarnings"],
        highlightPascalCase: false,
        allowDollarIdent: false,
        supportsBacktickString: false,
        supportsSingleQuoteString: true,
        supportsTripleQuoteString: false,
        supportsAtAttribute: true,
        supportsHashAttribute: false,
        supportsPropertyColon: false,
        supportsRustExtras: false
    )

    private static let swiftProfile = LanguageProfile(
        keywords: ["actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch", "class", "continue", "convenience", "default", "defer", "deinit", "do", "dynamic", "else", "enum", "extension", "fallthrough", "false", "fileprivate", "final", "for", "func", "get", "guard", "if", "import", "in", "indirect", "infix", "init", "inout", "internal", "is", "isolated", "lazy", "let", "mutating", "nil", "nonisolated", "nonmutating", "open", "operator", "optional", "override", "package", "postfix", "precedencegroup", "prefix", "private", "protocol", "public", "repeat", "required", "rethrows", "return", "self", "Self", "set", "some", "static", "struct", "subscript", "super", "switch", "throw", "throws", "true", "try", "typealias", "unowned", "var", "weak", "where", "while"],
        builtins: [],
        highlightPascalCase: true,
        allowDollarIdent: false,
        supportsBacktickString: false,
        supportsSingleQuoteString: false,
        supportsTripleQuoteString: true,
        supportsAtAttribute: true,
        supportsHashAttribute: true,
        supportsPropertyColon: false,
        supportsRustExtras: false
    )

    private static let rustProfile = LanguageProfile(
        keywords: ["abstract", "as", "async", "await", "become", "box", "break", "const", "continue", "crate", "do", "dyn", "else", "enum", "extern", "false", "final", "fn", "for", "gen", "if", "impl", "in", "let", "loop", "macro", "macro_rules", "match", "mod", "move", "mut", "override", "priv", "pub", "ref", "return", "self", "Self", "static", "struct", "super", "trait", "true", "try", "type", "typeof", "union", "unsafe", "unsized", "use", "virtual", "where", "while", "yield"],
        builtins: ["i8", "i16", "i32", "i64", "i128", "isize", "u8", "u16", "u32", "u64", "u128", "usize", "f32", "f64", "bool", "char", "str"],
        highlightPascalCase: true,
        allowDollarIdent: false,
        supportsBacktickString: false,
        supportsSingleQuoteString: false,
        supportsTripleQuoteString: false,
        supportsAtAttribute: false,
        supportsHashAttribute: false,
        supportsPropertyColon: false,
        supportsRustExtras: true
    )

    private static let goProfile = LanguageProfile(
        keywords: ["break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "for", "func", "go", "goto", "if", "import", "interface", "map", "package", "range", "return", "select", "struct", "switch", "type", "var", "true", "false", "nil", "iota"],
        builtins: ["any", "bool", "byte", "comparable", "complex64", "complex128", "error", "float32", "float64", "int", "int8", "int16", "int32", "int64", "rune", "string", "uint", "uint8", "uint16", "uint32", "uint64", "uintptr"],
        highlightPascalCase: true,
        allowDollarIdent: false,
        supportsBacktickString: true,
        supportsSingleQuoteString: true,
        supportsTripleQuoteString: false,
        supportsAtAttribute: false,
        supportsHashAttribute: false,
        supportsPropertyColon: false,
        supportsRustExtras: false
    )

    private static let jsLiteralCommentRule = makeLiteralCommentRule(
        "(`(?:\\\\.|[^`\\\\])*`|\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*')|(//.*|/\\*[\\s\\S]*?\\*/)",
        stringGroup: 1,
        commentGroup: 2
    )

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

    private static let htmlEntityRegex = try! NSRegularExpression(pattern: "&[A-Za-z0-9#]+;")

    private static let cssRules: [Rule] = [
        makeRule("@[A-Za-z-]+|!important\\b", Theme.keyword),
        makeRule("([A-Za-z-]+)\\s*(?=\\()", Theme.function, group: 1),
        makeRule("(?<![0-9])\\.[A-Za-z_-][A-Za-z0-9_-]*", Theme.function),
        makeRule("(#[A-Za-z_-][A-Za-z0-9_-]*|[A-Za-z_-][A-Za-z0-9_-]*)\\s*(?=\\{)", Theme.function, group: 1),
        makeRule("(?<![A-Za-z0-9_])::?[A-Za-z-]+", Theme.function),
        makeRule("(?:^|[{;(])\\s*([A-Za-z-][A-Za-z0-9_-]*)\\s*(?=:(?!:|//))", Theme.typeOrTag, options: [.anchorsMatchLines], group: 1),
        makeRule("(?<![A-Za-z0-9_#-])(?:\\d+(?:\\.\\d+)?|\\.\\d+)(?:%|px|em|rem|vh|vw|vmin|vmax|ch|ex|s|ms|deg|rad|turn|fr)?(?![A-Za-z0-9_-])", Theme.number)
    ]

    private static let cssLiteralCommentRule = makeLiteralCommentRule(
        "(\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*')|(/\\*[\\s\\S]*?\\*/)",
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

    private static let mermaidRules: [Rule] = [
        makeRule("%%.*$", Theme.comment, options: [.anchorsMatchLines]),
        makeRule("\"[^\"]*\"", Theme.string),
        makeRule("\\b(?:flowchart|graph|sequenceDiagram|classDiagram|stateDiagram|stateDiagram-v2|erDiagram|journey|gantt|pie|quadrantChart|requirementDiagram|gitGraph|mindmap|timeline|sankey-beta|xychart-beta|block-beta|subgraph|end|direction|participant|actor|activate|deactivate|note|loop|alt|else|opt|par|and|critical|option|break|rect|style|classDef|class|linkStyle|click|title|section|dateFormat|axisFormat|excludes|includes|LR|RL|TD|TB|BT)\\b", Theme.keyword),
        makeRule("-->|---|-.->|-.-|==>|===|--x|--o|<-->|x--x|o--o|:::", Theme.function)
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

        switch language {
        case .javascript:
            highlightCStyle(textStorage: textStorage, string: string, range: range, profile: jsProfile)
        case .typescript:
            highlightCStyle(textStorage: textStorage, string: string, range: range, profile: tsProfile)
        case .java:
            highlightCStyle(textStorage: textStorage, string: string, range: range, profile: javaProfile)
        case .swift:
            highlightCStyle(textStorage: textStorage, string: string, range: range, profile: swiftProfile)
        case .rust:
            highlightCStyle(textStorage: textStorage, string: string, range: range, profile: rustProfile)
        case .go:
            highlightCStyle(textStorage: textStorage, string: string, range: range, profile: goProfile)
        case .json:
            highlightJSON(textStorage: textStorage, string: string, range: range)
        case .html:
            highlightHTML(to: textStorage, string: string, range: range)
        case .css:
            applyRules(cssRules, to: textStorage, string: string, range: range)
            applyLiteralsAndComments(cssLiteralCommentRule, to: textStorage, string: string, range: range)
        case .markdown:
            applyRules(markdownRules, to: textStorage, string: string, range: range)
        case .mermaid:
            applyRules(mermaidRules, to: textStorage, string: string, range: range)
        case .plainText:
            break
        }

        let nsString = string as NSString
        // Visual color underline for hex color literals in web files
        if (language == .css || language == .html || language == .javascript || language == .typescript),
           nsString.range(of: "#", options: .literal, range: range).location != NSNotFound {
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

        // Visual underline for recognized HTTP/HTTPS links
        if nsString.range(of: "http", options: .literal, range: range).location != NSNotFound {
            for linkMatch in LinkDetector.matches(in: string, range: range) {
                textStorage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: linkMatch.range)
            }
        }

        textStorage.endEditing()
    }

    private static func applyRules(_ rules: [Rule], to textStorage: NSTextStorage, string: String, range: NSRange, clipRange: NSRange? = nil) {
        for rule in rules {
            rule.regex.enumerateMatches(in: string, options: [], range: range) { match, _, _ in
                guard let match = match, match.numberOfRanges > rule.group else { return }
                let matchRange = match.range(at: rule.group)
                guard matchRange.location != NSNotFound else { return }
                let target = clipRange.map { NSIntersectionRange(matchRange, $0) } ?? matchRange
                if target.length > 0 {
                    textStorage.addAttribute(.foregroundColor, value: rule.color, range: target)
                }
            }
        }
    }

    private static func applyLiteralsAndComments(_ rule: LiteralCommentRule, to textStorage: NSTextStorage, string: String, range: NSRange, clipRange: NSRange? = nil) {
        rule.regex.enumerateMatches(in: string, options: [], range: range) { match, _, _ in
            guard let match = match else { return }
            if match.numberOfRanges > rule.stringGroup {
                let stringRange = match.range(at: rule.stringGroup)
                if stringRange.location != NSNotFound {
                    let target = clipRange.map { NSIntersectionRange(stringRange, $0) } ?? stringRange
                    if target.length > 0 {
                        textStorage.addAttribute(.foregroundColor, value: Theme.string, range: target)
                    }
                    return
                }
            }
            if match.numberOfRanges > rule.commentGroup {
                let commentRange = match.range(at: rule.commentGroup)
                if commentRange.location != NSNotFound {
                    let target = clipRange.map { NSIntersectionRange(commentRange, $0) } ?? commentRange
                    if target.length > 0 {
                        textStorage.addAttribute(.foregroundColor, value: Theme.comment, range: target)
                    }
                }
            }
        }
    }

    private static func isIdentStart(_ ch: unichar, allowDollar: Bool) -> Bool {
        (ch >= 0x41 && ch <= 0x5A) || (ch >= 0x61 && ch <= 0x7A) || ch == 0x5F || (allowDollar && ch == 0x24)
    }

    private static func isIdentContinue(_ ch: unichar, allowDollar: Bool) -> Bool {
        isIdentStart(ch, allowDollar: allowDollar) || (ch >= 0x30 && ch <= 0x39)
    }

    private static func isDigit(_ ch: unichar) -> Bool {
        ch >= 0x30 && ch <= 0x39
    }

    private static func isHexDigit(_ ch: unichar) -> Bool {
        (ch >= 0x30 && ch <= 0x39) || (ch >= 0x41 && ch <= 0x46) || (ch >= 0x61 && ch <= 0x66)
    }

    private static func addColor(_ color: NSColor, to textStorage: NSTextStorage, range: NSRange, clipRange: NSRange?) {
        let target = clipRange.map { NSIntersectionRange(range, $0) } ?? range
        if target.length > 0 {
            textStorage.addAttribute(.foregroundColor, value: color, range: target)
        }
    }

    private static func highlightJSON(textStorage: NSTextStorage, string: String, range: NSRange) {
        let ns = string as NSString
        let end = NSMaxRange(range)
        var pos = range.location

        while pos < end {
            let ch = ns.character(at: pos)
            if ch == 0x22 /* '"' */ {
                let start = pos
                pos += 1
                while pos < end {
                    let c = ns.character(at: pos)
                    if c == 0x5C /* '\\' */ && pos + 1 < end {
                        pos += 2
                        continue
                    }
                    pos += 1
                    if c == 0x22 { break }
                }
                var look = pos
                while look < end && isHTMLWhitespace(ns.character(at: look)) { look += 1 }
                let isKey = look < end && ns.character(at: look) == 0x3A /* ':' */
                textStorage.addAttribute(.foregroundColor, value: isKey ? Theme.typeOrTag : Theme.string, range: NSRange(location: start, length: pos - start))
                continue
            }

            if ch == 0x2D /* '-' */ || isDigit(ch) {
                let start = pos
                if ch == 0x2D {
                    guard pos + 1 < end && isDigit(ns.character(at: pos + 1)) else {
                        pos += 1
                        continue
                    }
                    pos += 1
                }
                while pos < end && isDigit(ns.character(at: pos)) { pos += 1 }
                if pos < end && ns.character(at: pos) == 0x2E /* '.' */ && pos + 1 < end && isDigit(ns.character(at: pos + 1)) {
                    pos += 1
                    while pos < end && isDigit(ns.character(at: pos)) { pos += 1 }
                }
                if pos < end && (ns.character(at: pos) == 0x65 || ns.character(at: pos) == 0x45) {
                    var exp = pos + 1
                    if exp < end && (ns.character(at: exp) == 0x2B || ns.character(at: exp) == 0x2D) { exp += 1 }
                    if exp < end && isDigit(ns.character(at: exp)) {
                        pos = exp + 1
                        while pos < end && isDigit(ns.character(at: pos)) { pos += 1 }
                    }
                }
                textStorage.addAttribute(.foregroundColor, value: Theme.number, range: NSRange(location: start, length: pos - start))
                continue
            }

            if isASCIILetter(ch) {
                let start = pos
                pos += 1
                while pos < end && isASCIILetter(ns.character(at: pos)) { pos += 1 }
                let word = ns.substring(with: NSRange(location: start, length: pos - start))
                if word == "true" || word == "false" || word == "null" {
                    textStorage.addAttribute(.foregroundColor, value: Theme.keyword, range: NSRange(location: start, length: pos - start))
                }
                continue
            }

            pos += 1
        }
    }

    private static func highlightCStyle(textStorage: NSTextStorage, string: String, range: NSRange, clipRange: NSRange? = nil, profile: LanguageProfile) {
        let ns = string as NSString
        let end = NSMaxRange(range)
        var pos = range.location

        while pos < end {
            let ch = ns.character(at: pos)

            // Line and block comments
            if ch == 0x2F /* '/' */ && pos + 1 < end {
                let next = ns.character(at: pos + 1)
                if next == 0x2F /* '//' */ {
                    let start = pos
                    pos += 2
                    while pos < end && ns.character(at: pos) != 0x0A && ns.character(at: pos) != 0x0D {
                        pos += 1
                    }
                    addColor(Theme.comment, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                    continue
                } else if next == 0x2A /* block comment */ {
                    let start = pos
                    pos += 2
                    while pos + 1 < end {
                        if ns.character(at: pos) == 0x2A && ns.character(at: pos + 1) == 0x2F {
                            pos += 2
                            break
                        }
                        pos += 1
                    }
                    if pos + 1 == end { pos = end }
                    addColor(Theme.comment, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                    continue
                }
            }

            // Double-quoted strings (and Swift """...""" multiline strings)
            if ch == 0x22 /* '"' */ {
                let start = pos
                if profile.supportsTripleQuoteString && pos + 2 < end && ns.character(at: pos + 1) == 0x22 && ns.character(at: pos + 2) == 0x22 {
                    pos += 3
                    while pos + 2 < end {
                        if ns.character(at: pos) == 0x5C && pos + 1 < end {
                            pos += 2
                            continue
                        }
                        if ns.character(at: pos) == 0x22 && ns.character(at: pos + 1) == 0x22 && ns.character(at: pos + 2) == 0x22 {
                            pos += 3
                            break
                        }
                        pos += 1
                    }
                    if pos + 2 >= end && !(pos >= 3 && ns.character(at: pos - 1) == 0x22 && ns.character(at: pos - 2) == 0x22 && ns.character(at: pos - 3) == 0x22) {
                        pos = end
                    }
                } else {
                    pos += 1
                    while pos < end {
                        let c = ns.character(at: pos)
                        if c == 0x5C && pos + 1 < end {
                            pos += 2
                            continue
                        }
                        pos += 1
                        if c == 0x22 || c == 0x0A { break }
                    }
                }
                addColor(Theme.string, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                continue
            }

            // Backtick strings (JS, TS, Go)
            if ch == 0x60 /* '`' */ && profile.supportsBacktickString {
                let start = pos
                pos += 1
                while pos < end {
                    let c = ns.character(at: pos)
                    if c == 0x5C && pos + 1 < end {
                        pos += 2
                        continue
                    }
                    pos += 1
                    if c == 0x60 { break }
                }
                addColor(Theme.string, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                continue
            }

            // Single-quoted strings / char literals / Rust lifetimes
            if ch == 0x27 /* '\'' */ {
                if profile.supportsSingleQuoteString {
                    let start = pos
                    pos += 1
                    while pos < end {
                        let c = ns.character(at: pos)
                        if c == 0x5C && pos + 1 < end {
                            pos += 2
                            continue
                        }
                        pos += 1
                        if c == 0x27 || c == 0x0A { break }
                    }
                    addColor(Theme.string, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                    continue
                } else if profile.supportsRustExtras {
                    if pos + 1 < end {
                        let next = ns.character(at: pos + 1)
                        if next == 0x5C /* '\\' */ {
                            let start = pos
                            pos += 2
                            while pos < end && ns.character(at: pos) != 0x27 && ns.character(at: pos) != 0x0A { pos += 1 }
                            if pos < end && ns.character(at: pos) == 0x27 { pos += 1 }
                            addColor(Theme.string, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                            continue
                        } else if pos + 2 < end && ns.character(at: pos + 2) == 0x27 {
                            addColor(Theme.string, to: textStorage, range: NSRange(location: pos, length: 3), clipRange: clipRange)
                            pos += 3
                            continue
                        } else if isIdentStart(next, allowDollar: false) {
                            let start = pos
                            pos += 2
                            while pos < end && isIdentContinue(ns.character(at: pos), allowDollar: false) { pos += 1 }
                            addColor(Theme.attribute, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                            continue
                        }
                    }
                }
            }

            // Attributes / decorators (@foo, #foo, #[...])
            if (ch == 0x40 /* '@' */ && profile.supportsAtAttribute) || (ch == 0x23 /* '#' */ && profile.supportsHashAttribute) {
                if pos + 1 < end && isIdentStart(ns.character(at: pos + 1), allowDollar: profile.allowDollarIdent) {
                    let start = pos
                    pos += 2
                    while pos < end && isIdentContinue(ns.character(at: pos), allowDollar: profile.allowDollarIdent) { pos += 1 }
                    addColor(Theme.attribute, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                    continue
                }
            }

            if ch == 0x23 /* '#' */ && profile.supportsRustExtras {
                var check = pos + 1
                if check < end && ns.character(at: check) == 0x21 { check += 1 }
                if check < end && ns.character(at: check) == 0x5B /* '[' */ {
                    let start = pos
                    var scan = check + 1
                    if scan < end && isIdentStart(ns.character(at: scan), allowDollar: false) {
                        scan += 1
                        while scan < end {
                            let c = ns.character(at: scan)
                            if isIdentContinue(c, allowDollar: false) || c == 0x3A {
                                scan += 1
                            } else {
                                break
                            }
                        }
                        addColor(Theme.attribute, to: textStorage, range: NSRange(location: start, length: scan - start), clipRange: clipRange)
                        pos = scan
                        continue
                    }
                }
            }

            // Numeric literals
            if isDigit(ch) {
                let start = pos
                if ch == 0x30 /* '0' */ && pos + 1 < end {
                    let prefix = ns.character(at: pos + 1)
                    if prefix == 0x78 || prefix == 0x58 /* x/X */ {
                        pos += 2
                        while pos < end && (isHexDigit(ns.character(at: pos)) || ns.character(at: pos) == 0x5F) { pos += 1 }
                    } else if prefix == 0x62 || prefix == 0x42 /* b/B */ {
                        pos += 2
                        while pos < end && (ns.character(at: pos) == 0x30 || ns.character(at: pos) == 0x31 || ns.character(at: pos) == 0x5F) { pos += 1 }
                    } else if prefix == 0x6F || prefix == 0x4F /* o/O */ {
                        pos += 2
                        while pos < end && ((ns.character(at: pos) >= 0x30 && ns.character(at: pos) <= 0x37) || ns.character(at: pos) == 0x5F) { pos += 1 }
                    } else {
                        pos += 1
                        while pos < end && (isDigit(ns.character(at: pos)) || ns.character(at: pos) == 0x5F) { pos += 1 }
                    }
                } else {
                    pos += 1
                    while pos < end && (isDigit(ns.character(at: pos)) || ns.character(at: pos) == 0x5F) { pos += 1 }
                }
                if pos < end && ns.character(at: pos) == 0x2E /* '.' */ && pos + 1 < end && isDigit(ns.character(at: pos + 1)) {
                    pos += 1
                    while pos < end && (isDigit(ns.character(at: pos)) || ns.character(at: pos) == 0x5F) { pos += 1 }
                }
                if pos < end && (ns.character(at: pos) == 0x65 || ns.character(at: pos) == 0x45 || ns.character(at: pos) == 0x70 || ns.character(at: pos) == 0x50) {
                    var exp = pos + 1
                    if exp < end && (ns.character(at: exp) == 0x2B || ns.character(at: exp) == 0x2D) { exp += 1 }
                    if exp < end && isDigit(ns.character(at: exp)) {
                        pos = exp + 1
                        while pos < end && (isDigit(ns.character(at: pos)) || ns.character(at: pos) == 0x5F) { pos += 1 }
                    }
                }
                while pos < end && isIdentStart(ns.character(at: pos), allowDollar: false) { pos += 1 }
                addColor(Theme.number, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                continue
            }

            // Identifiers, keywords, builtins, types, functions, and Rust raw strings
            if isIdentStart(ch, allowDollar: profile.allowDollarIdent) {
                let start = pos
                pos += 1
                while pos < end && isIdentContinue(ns.character(at: pos), allowDollar: profile.allowDollarIdent) {
                    pos += 1
                }
                let identRange = NSRange(location: start, length: pos - start)
                let word = ns.substring(with: identRange)

                // Rust raw strings: r"...", r#"..."#, br#"..."#, cr"..."
                if profile.supportsRustExtras && (word == "r" || word == "br" || word == "cr") && pos < end {
                    var hashCount = 0
                    var scan = pos
                    while scan < end && ns.character(at: scan) == 0x23 {
                        hashCount += 1
                        scan += 1
                    }
                    if scan < end && ns.character(at: scan) == 0x22 {
                        scan += 1
                        while scan < end {
                            if ns.character(at: scan) == 0x22 {
                                var matchedHashes = 0
                                while matchedHashes < hashCount && scan + 1 + matchedHashes < end && ns.character(at: scan + 1 + matchedHashes) == 0x23 {
                                    matchedHashes += 1
                                }
                                if matchedHashes == hashCount {
                                    scan += 1 + hashCount
                                    break
                                }
                            }
                            scan += 1
                        }
                        addColor(Theme.string, to: textStorage, range: NSRange(location: start, length: scan - start), clipRange: clipRange)
                        pos = scan
                        continue
                    }
                }

                if profile.keywords.contains(word) {
                    addColor(Theme.keyword, to: textStorage, range: identRange, clipRange: clipRange)
                } else if profile.builtins.contains(word) {
                    addColor(Theme.typeOrTag, to: textStorage, range: identRange, clipRange: clipRange)
                } else if profile.supportsRustExtras && pos < end && ns.character(at: pos) == 0x21 /* '!' */ {
                    pos += 1
                    addColor(Theme.function, to: textStorage, range: NSRange(location: start, length: pos - start), clipRange: clipRange)
                } else {
                    var look = pos
                    while look < end && (ns.character(at: look) == 0x20 || ns.character(at: look) == 0x09) { look += 1 }
                    if look < end && ns.character(at: look) == 0x28 /* '(' */ {
                        addColor(Theme.function, to: textStorage, range: identRange, clipRange: clipRange)
                    } else if profile.supportsPropertyColon && look < end && (ns.character(at: look) == 0x3A || (ns.character(at: look) == 0x3F && look + 1 < end && ns.character(at: look + 1) == 0x3A)) {
                        let colonPos = ns.character(at: look) == 0x3F ? look + 1 : look
                        let isDoubleColon = colonPos + 1 < end && ns.character(at: colonPos + 1) == 0x3A
                        if !isDoubleColon {
                            addColor(Theme.attribute, to: textStorage, range: identRange, clipRange: clipRange)
                        } else if profile.highlightPascalCase && ch >= 0x41 && ch <= 0x5A {
                            addColor(Theme.typeOrTag, to: textStorage, range: identRange, clipRange: clipRange)
                        }
                    } else if profile.highlightPascalCase && ch >= 0x41 && ch <= 0x5A {
                        addColor(Theme.typeOrTag, to: textStorage, range: identRange, clipRange: clipRange)
                    }
                }
                continue
            }

            pos += 1
        }
    }

    private static func isASCIILetter(_ ch: unichar) -> Bool {
        (ch >= 0x41 && ch <= 0x5A) || (ch >= 0x61 && ch <= 0x7A)
    }

    private static func isHTMLTagNameChar(_ ch: unichar) -> Bool {
        isASCIILetter(ch) || (ch >= 0x30 && ch <= 0x39) || ch == 0x2D || ch == 0x3A // 0-9, -, :
    }

    private static func isHTMLAttrChar(_ ch: unichar) -> Bool {
        isASCIILetter(ch) || (ch >= 0x30 && ch <= 0x39) || ch == 0x2D || ch == 0x3A || ch == 0x5F || ch == 0x2E // -, :, _, .
    }

    private static func isHTMLWhitespace(_ ch: unichar) -> Bool {
        ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D
    }

    /// Scans HTML from offset 0 through `NSMaxRange(range)` so embedded `<style>`/`<script>`
    /// blocks and HTML tags/strings are highlighted accurately even on partial viewport ranges.
    private static func highlightHTML(to textStorage: NSTextStorage, string: String, range: NSRange) {
        let ns = string as NSString
        let totalLength = ns.length
        let rangeEnd = NSMaxRange(range)
        var pos = 0

        let addClippedColor: (NSColor, NSRange) -> Void = { color, span in
            let clipped = NSIntersectionRange(span, range)
            if clipped.length > 0 {
                textStorage.addAttribute(.foregroundColor, value: color, range: clipped)
            }
        }

        while pos < rangeEnd {
            let searchRange = NSRange(location: pos, length: rangeEnd - pos)
            let ltRange = ns.range(of: "<", options: .literal, range: searchRange)
            if ltRange.location == NSNotFound {
                highlightHTMLEntities(to: textStorage, string: string, span: searchRange, range: range)
                break
            }

            let ltLoc = ltRange.location
            if ltLoc > pos {
                highlightHTMLEntities(
                    to: textStorage,
                    string: string,
                    span: NSRange(location: pos, length: ltLoc - pos),
                    range: range
                )
            }

            guard ltLoc + 1 < totalLength else { break }
            let c1 = ns.character(at: ltLoc + 1)

            // HTML comment: <!-- ... -->
            if c1 == 0x21 /* '!' */,
               ltLoc + 4 <= totalLength,
               ns.character(at: ltLoc + 2) == 0x2D /* '-' */,
               ns.character(at: ltLoc + 3) == 0x2D /* '-' */ {
                let close = ns.range(of: "-->", options: .literal, range: NSRange(location: ltLoc + 4, length: totalLength - (ltLoc + 4)))
                let endLoc = close.location != NSNotFound ? NSMaxRange(close) : totalLength
                addClippedColor(Theme.comment, NSRange(location: ltLoc, length: endLoc - ltLoc))
                pos = endLoc
                continue
            }

            // Declaration or processing instruction: <!DOCTYPE ...>, <?xml ...?>
            if c1 == 0x21 /* '!' */ || c1 == 0x3F /* '?' */ {
                let gt = ns.range(of: ">", options: .literal, range: NSRange(location: ltLoc + 2, length: totalLength - (ltLoc + 2)))
                let endLoc = gt.location != NSNotFound ? NSMaxRange(gt) : totalLength
                addClippedColor(Theme.typeOrTag, NSRange(location: ltLoc, length: endLoc - ltLoc))
                pos = endLoc
                continue
            }

            // Opening or closing tag: <tag ...> or </tag>
            let isClosing = (c1 == 0x2F /* '/' */)
            let nameStart = ltLoc + (isClosing ? 2 : 1)
            guard nameStart < totalLength, isASCIILetter(ns.character(at: nameStart)) else {
                pos = ltLoc + 1
                continue
            }

            var nameEnd = nameStart + 1
            while nameEnd < totalLength && isHTMLTagNameChar(ns.character(at: nameEnd)) {
                nameEnd += 1
            }
            addClippedColor(Theme.keyword, NSRange(location: nameStart, length: nameEnd - nameStart))

            // Scan attributes inside the tag up to unquoted '>'
            var scan = nameEnd
            var tagEnd = totalLength
            var isSelfClosing = false
            while scan < totalLength {
                let ch = ns.character(at: scan)
                if ch == 0x3E /* '>' */ {
                    if scan > nameEnd && ns.character(at: scan - 1) == 0x2F /* '/' */ {
                        isSelfClosing = true
                    }
                    tagEnd = scan + 1
                    break
                } else if ch == 0x22 /* '"' */ || ch == 0x27 /* '\'' */ {
                    let quoteChar = ch
                    let qStart = scan
                    scan += 1
                    while scan < totalLength {
                        let qch = ns.character(at: scan)
                        if qch == 0x5C /* '\\' */ && scan + 1 < totalLength {
                            scan += 2
                            continue
                        }
                        if qch == quoteChar {
                            scan += 1
                            break
                        }
                        scan += 1
                    }
                    addClippedColor(Theme.string, NSRange(location: qStart, length: scan - qStart))
                    continue
                } else if !isClosing && isHTMLWhitespace(ch) {
                    var attrStart = scan + 1
                    while attrStart < totalLength && isHTMLWhitespace(ns.character(at: attrStart)) {
                        attrStart += 1
                    }
                    if attrStart < totalLength && (isASCIILetter(ns.character(at: attrStart)) || ns.character(at: attrStart) == 0x5F || ns.character(at: attrStart) == 0x3A) {
                        var attrEnd = attrStart + 1
                        while attrEnd < totalLength && isHTMLAttrChar(ns.character(at: attrEnd)) {
                            attrEnd += 1
                        }
                        var eqCheck = attrEnd
                        while eqCheck < totalLength && isHTMLWhitespace(ns.character(at: eqCheck)) {
                            eqCheck += 1
                        }
                        if eqCheck < totalLength && ns.character(at: eqCheck) == 0x3D /* '=' */ {
                            addClippedColor(Theme.attribute, NSRange(location: attrStart, length: attrEnd - attrStart))
                            scan = eqCheck + 1
                            continue
                        }
                    }
                }
                scan += 1
            }

            // Embedded <style> (CSS) and <script> (JS) body
            if !isClosing && !isSelfClosing && tagEnd < totalLength {
                let tagName = ns.substring(with: NSRange(location: nameStart, length: nameEnd - nameStart)).lowercased()
                if tagName == "style" || tagName == "script" {
                    let closingPrefix = tagName == "style" ? "</style" : "</script"
                    let closeLoc = findClosingHTMLTag(prefix: closingPrefix, in: ns, from: tagEnd, totalLength: totalLength)
                    let innerRange = NSRange(location: tagEnd, length: closeLoc - tagEnd)
                    let intersectedInner = NSIntersectionRange(innerRange, range)
                    if intersectedInner.length > 0 {
                        let pad = 4096
                        let evalStart = max(innerRange.location, intersectedInner.location - pad)
                        let evalEnd = min(NSMaxRange(innerRange), NSMaxRange(intersectedInner) + pad)
                        let evalRange = NSRange(location: evalStart, length: evalEnd - evalStart)
                        if tagName == "style" {
                            applyRules(cssRules, to: textStorage, string: string, range: evalRange, clipRange: intersectedInner)
                            applyLiteralsAndComments(cssLiteralCommentRule, to: textStorage, string: string, range: evalRange, clipRange: intersectedInner)
                        } else {
                            highlightCStyle(textStorage: textStorage, string: string, range: evalRange, clipRange: intersectedInner, profile: jsProfile)
                        }
                    }
                    pos = closeLoc
                    continue
                }
            }

            pos = tagEnd
        }
    }

    private static func findClosingHTMLTag(prefix: String, in ns: NSString, from start: Int, totalLength: Int) -> Int {
        let prefixLen = (prefix as NSString).length
        var searchStart = start
        while searchStart < totalLength {
            let match = ns.range(of: prefix, options: [.caseInsensitive, .literal], range: NSRange(location: searchStart, length: totalLength - searchStart))
            if match.location == NSNotFound { return totalLength }
            var after = NSMaxRange(match)
            while after < totalLength && isHTMLWhitespace(ns.character(at: after)) {
                after += 1
            }
            if after < totalLength && ns.character(at: after) == 0x3E /* '>' */ {
                return match.location
            }
            searchStart = match.location + prefixLen
        }
        return totalLength
    }

    private static func highlightHTMLEntities(to textStorage: NSTextStorage, string: String, span: NSRange, range: NSRange) {
        let target = NSIntersectionRange(span, range)
        guard target.length > 0 else { return }
        htmlEntityRegex.enumerateMatches(in: string, options: [], range: target) { match, _, _ in
            guard let match = match else { return }
            textStorage.addAttribute(.foregroundColor, value: Theme.number, range: match.range)
        }
    }
}

enum LinkDetector {
    struct Match {
        let range: NSRange
        let url: URL
    }

    private static let regex = try! NSRegularExpression(pattern: #"https?://[^\s<>"'`]+"#, options: [])

    private final class MenuTarget: NSObject {
        static let shared = MenuTarget()

        @objc func openLink(_ sender: NSMenuItem) {
            guard let url = sender.representedObject as? URL else { return }
            NSWorkspace.shared.open(url)
        }

        @objc func copyLink(_ sender: NSMenuItem) {
            guard let url = sender.representedObject as? URL else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
        }
    }

    static func matches(in string: String, range targetRange: NSRange? = nil) -> [Match] {
        let nsString = string as NSString
        let searchRange = targetRange ?? NSRange(location: 0, length: nsString.length)
        guard searchRange.length > 0 else { return [] }

        var results: [Match] = []
        regex.enumerateMatches(in: string, options: [], range: searchRange) { match, _, _ in
            guard let match = match else { return }
            var trimmed = nsString.substring(with: match.range)
            var len = match.range.length

            // Strip trailing punctuation and unmatched closing brackets
            while let last = trimmed.last {
                if ".,;:!?".contains(last) {
                    trimmed.removeLast()
                    len -= (String(last) as NSString).length
                } else if last == ")" || last == "]" || last == "}" {
                    let open: Character = last == ")" ? "(" : (last == "]" ? "[" : "{")
                    let opens = trimmed.filter { $0 == open }.count
                    let closes = trimmed.filter { $0 == last }.count
                    if closes > opens {
                        trimmed.removeLast()
                        len -= 1
                    } else {
                        break
                    }
                } else {
                    break
                }
            }

            guard len > 0, let url = URL(string: trimmed), url.host != nil else { return }
            results.append(Match(range: NSRange(location: match.range.location, length: len), url: url))
        }
        return results
    }

    static func link(atUTF16Index index: Int, in string: String) -> URL? {
        let nsString = string as NSString
        guard index >= 0, index < nsString.length else { return nil }
        let lineRange = nsString.lineRange(for: NSRange(location: index, length: 0))
        return matches(in: string, range: lineRange)
            .first(where: { NSLocationInRange(index, $0.range) })?
            .url
    }

    static func link(atCharOffset offset: Int, in line: String) -> URL? {
        guard offset >= 0, offset < line.count else { return nil }
        let strIdx = line.index(line.startIndex, offsetBy: offset)
        let utf16Offset = strIdx.utf16Offset(in: line)
        return matches(in: line)
            .first(where: { NSLocationInRange(utf16Offset, $0.range) })?
            .url
    }

    static func prependLinkMenuItems(for url: URL, to menu: NSMenu) {
        let openItem = NSMenuItem(title: "Open Link", action: #selector(MenuTarget.openLink(_:)), keyEquivalent: "")
        openItem.target = MenuTarget.shared
        openItem.representedObject = url

        let copyItem = NSMenuItem(title: "Copy Link", action: #selector(MenuTarget.copyLink(_:)), keyEquivalent: "")
        copyItem.target = MenuTarget.shared
        copyItem.representedObject = url

        menu.insertItem(NSMenuItem.separator(), at: 0)
        menu.insertItem(copyItem, at: 0)
        menu.insertItem(openItem, at: 0)
    }
}
