import AppKit

enum HTMLBrowserTarget: String {
    case external = "external"
    case internalWebView = "internal"
}

final class ProjectBrowserTargetStore {
    static let shared = ProjectBrowserTargetStore()
    private let defaultsKey = "SubLite.ProjectHTMLBrowserTargets"
    private let globalFallbackKey = "SubLite.DefaultHTMLBrowserTarget"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func target(for folderURL: URL?) -> HTMLBrowserTarget {
        if let path = folderURL?.standardizedFileURL.path,
           let map = defaults.dictionary(forKey: defaultsKey) as? [String: String],
           let raw = map[path],
           let target = HTMLBrowserTarget(rawValue: raw) {
            return target
        }
        if let raw = defaults.string(forKey: globalFallbackKey),
           let target = HTMLBrowserTarget(rawValue: raw) {
            return target
        }
        return .external
    }

    func setTarget(_ target: HTMLBrowserTarget, for folderURL: URL?) {
        if let path = folderURL?.standardizedFileURL.path {
            var map = (defaults.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]
            map[path] = target.rawValue
            defaults.set(map, forKey: defaultsKey)
        } else {
            defaults.set(target.rawValue, forKey: globalFallbackKey)
        }
    }
}

final class DropContainerView: NSView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
              !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }
}

final class EditorTextView: NSTextView {
    var onDropURLs: (([URL]) -> Void)?
    var isCodeLanguageProvider: (() -> Bool)?
    var settingsStore: EditorSettingsStore = .shared

    private func fileURLs(from sender: NSDraggingInfo) -> [URL]? {
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else { return nil }
        return urls
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if fileURLs(from: sender) != nil { return .copy }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if fileURLs(from: sender) != nil { return .copy }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = fileURLs(from: sender) {
            onDropURLs?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    private func isEventOverSelf(_ event: NSEvent) -> Bool {
        guard let hit = window?.contentView?.hitTest(event.locationInWindow) else { return true }
        return hit === self || hit.isDescendant(of: self)
    }

    private func linkURL(at event: NSEvent) -> URL? {
        guard let layoutManager = layoutManager, let textContainer = textContainer else { return nil }
        let localPoint = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: localPoint.x - origin.x, y: localPoint.y - origin.y)
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: textContainer)
        guard glyphRect.contains(containerPoint) else { return nil }
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        return LinkDetector.link(atUTF16Index: charIndex, in: string)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if let url = linkURL(at: event) {
            LinkDetector.prependLinkMenuItems(for: url, to: menu)
        }
        return menu
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let url = linkURL(at: event) {
            NSWorkspace.shared.open(url)
            return
        }
        super.mouseDown(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if isEventOverSelf(event) {
            if event.modifierFlags.contains(.command), linkURL(at: event) != nil {
                NSCursor.pointingHand.set()
            } else {
                super.cursorUpdate(with: event)
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if isEventOverSelf(event) {
            if event.modifierFlags.contains(.command), linkURL(at: event) != nil {
                NSCursor.pointingHand.set()
            } else {
                super.mouseMoved(with: event)
            }
        }
    }

    // MARK: - Current Line Highlight, Auto-Close Pairs, Auto-Indent & Multi-Line Tab/Backtab

    override func setSelectedRange(_ charRange: NSRange, affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRange(charRange, affinity: affinity, stillSelecting: stillSelectingFlag)
        if settingsStore.isHighlightCurrentLineEnabled {
            needsDisplay = true
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard settingsStore.isHighlightCurrentLineEnabled,
              let layoutManager = layoutManager,
              let textContainer = textContainer else { return }

        let nsText = string as NSString
        let sel = selectedRange()
        guard sel.location != NSNotFound, sel.location <= nsText.length else { return }

        let lineRect: NSRect
        if nsText.length == 0 {
            let lineHeight = font.map { layoutManager.defaultLineHeight(for: $0) } ?? 16
            lineRect = NSRect(x: 0, y: textContainerOrigin.y, width: bounds.width, height: lineHeight)
        } else {
            let clampedLoc = min(sel.location, nsText.length)
            let lineRange = nsText.lineRange(for: NSRange(location: clampedLoc, length: 0))
            if clampedLoc == nsText.length && (nsText.character(at: nsText.length - 1) == 0x0A || nsText.character(at: nsText.length - 1) == 0x0D) {
                let extra = layoutManager.extraLineFragmentRect
                lineRect = NSRect(x: 0, y: extra.minY + textContainerOrigin.y, width: bounds.width, height: extra.height)
            } else {
                let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
                var fragmentRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                if fragmentRect.height <= 0 {
                    fragmentRect.size.height = font.map { layoutManager.defaultLineHeight(for: $0) } ?? 16
                }
                lineRect = NSRect(x: 0, y: fragmentRect.minY + textContainerOrigin.y, width: bounds.width, height: fragmentRect.height)
            }
        }

        if lineRect.intersects(rect) {
            NSColor(white: 1.0, alpha: 0.045).setFill()
            lineRect.fill()
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if settingsStore.isAutoClosePairsEnabled,
           (isCodeLanguageProvider?() ?? false),
           replacementRange.location == NSNotFound,
           let str = string as? String,
           str.count == 1,
           let ch = str.first,
           handleAutoClosePair(character: ch) {
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    private func handleAutoClosePair(character ch: Character) -> Bool {
        let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'"]
        let closingChars: Set<Character> = [")", "]", "}", "\"", "'"]
        let nsText = self.string as NSString
        let sel = selectedRange()
        guard sel.location != NSNotFound, sel.location + sel.length <= nsText.length else { return false }

        if sel.length == 0, closingChars.contains(ch), sel.location < nsText.length {
            let nextStr = nsText.substring(with: NSRange(location: sel.location, length: 1))
            if nextStr.first == ch {
                setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                return true
            }
        }

        guard let closeChar = pairs[ch] else { return false }

        if sel.length > 0 {
            let selectedText = nsText.substring(with: sel)
            let wrapped = "\(ch)\(selectedText)\(closeChar)"
            return applyTextEdit(in: sel, replacement: wrapped, newSelection: NSRange(location: sel.location + 1, length: sel.length))
        }

        let insertion = "\(ch)\(closeChar)"
        return applyTextEdit(in: sel, replacement: insertion, newSelection: NSRange(location: sel.location + 1, length: 0))
    }

    private func handleAutoDeleteEmptyPair() -> Bool {
        let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'"]
        let nsText = string as NSString
        let sel = selectedRange()
        guard sel.location != NSNotFound, sel.length == 0, sel.location > 0, sel.location < nsText.length else {
            return false
        }
        let prevStr = nsText.substring(with: NSRange(location: sel.location - 1, length: 1))
        let nextStr = nsText.substring(with: NSRange(location: sel.location, length: 1))
        guard let prevChar = prevStr.first, let nextChar = nextStr.first, pairs[prevChar] == nextChar else {
            return false
        }
        let deleteRange = NSRange(location: sel.location - 1, length: 2)
        return applyTextEdit(in: deleteRange, replacement: "", newSelection: NSRange(location: sel.location - 1, length: 0))
    }

    override func doCommand(by selector: Selector) {
        if selector == #selector(NSResponder.insertNewline(_:)),
           settingsStore.isAutoIndentEnabled,
           (isCodeLanguageProvider?() ?? false),
           handleCodeAutoIndentOnNewline() {
            return
        }
        if selector == #selector(NSResponder.insertTab(_:)) {
            if settingsStore.isMultiLineTabIndentEnabled, handleMultiLineTabIndent() {
                return
            }
            if settingsStore.isIndentWithSpacesEnabled {
                let sel = selectedRange()
                let indent = settingsStore.indentUnit
                if applyTextEdit(in: sel, replacement: indent, newSelection: NSRange(location: sel.location + indent.utf16.count, length: 0)) {
                    return
                }
            }
        }
        if selector == #selector(NSResponder.insertBacktab(_:)),
           settingsStore.isMultiLineTabIndentEnabled,
           handleBacktabUnindent() {
            return
        }
        if selector == #selector(NSResponder.deleteBackward(_:)),
           settingsStore.isAutoClosePairsEnabled,
           (isCodeLanguageProvider?() ?? false),
           handleAutoDeleteEmptyPair() {
            return
        }
        super.doCommand(by: selector)
    }

    private func leadingHorizontalWhitespace(in line: String, maxUTF16Length: Int) -> String {
        var result = ""
        var count = 0
        for ch in line {
            guard ch == " " || ch == "\t" else { break }
            let charLen = String(ch).utf16.count
            if count + charLen > maxUTF16Length { break }
            result.append(ch)
            count += charLen
        }
        return result
    }

    private func handleCodeAutoIndentOnNewline() -> Bool {
        let nsText = string as NSString
        let sel = selectedRange()
        guard sel.location != NSNotFound, sel.location + sel.length <= nsText.length else {
            return false
        }

        let lineRange = nsText.lineRange(for: NSRange(location: sel.location, length: 0))
        let lineText = nsText.substring(with: lineRange)
        let cursorOffsetInLine = sel.location - lineRange.location
        let baseIndent = leadingHorizontalWhitespace(in: lineText, maxUTF16Length: cursorOffsetInLine)

        if sel.length == 0 {
            let beforeCursorInLine = nsText.substring(with: NSRange(location: lineRange.location, length: cursorOffsetInLine))
            var lineContentEnd = NSMaxRange(lineRange)
            while lineContentEnd > lineRange.location {
                let ch = nsText.character(at: lineContentEnd - 1)
                if ch == 0x0A || ch == 0x0D {
                    lineContentEnd -= 1
                } else {
                    break
                }
            }
            let afterLen = max(0, lineContentEnd - sel.location)
            let afterCursorInLine = nsText.substring(with: NSRange(location: sel.location, length: afterLen))

            let trimmedBefore = trimTrailingHorizontalWhitespace(beforeCursorInLine)
            let trimmedAfter = trimLeadingHorizontalWhitespace(afterCursorInLine)

            let bracketPairs: [Character: Character] = ["{": "}", "(": ")", "[": "]"]
            if let openChar = trimmedBefore.last,
               let expectedClose = bracketPairs[openChar],
               trimmedAfter.first == expectedClose {
                let trailingSpacesBefore = beforeCursorInLine.utf16.count - trimmedBefore.utf16.count
                let leadingSpacesAfter = afterCursorInLine.utf16.count - trimmedAfter.utf16.count
                let replaceRange = NSRange(
                    location: sel.location - trailingSpacesBefore,
                    length: trailingSpacesBefore + leadingSpacesAfter
                )
                let indentUnit = settingsStore.indentUnit
                let insertion = "\n\(baseIndent)\(indentUnit)\n\(baseIndent)"
                let newCursor = replaceRange.location + 1 + baseIndent.utf16.count + indentUnit.utf16.count
                return applyTextEdit(in: replaceRange, replacement: insertion, newSelection: NSRange(location: newCursor, length: 0))
            }

            if let lastBefore = trimmedBefore.last, bracketPairs[lastBefore] != nil {
                let insertion = "\n\(baseIndent)\(settingsStore.indentUnit)"
                let newCursor = sel.location + insertion.utf16.count
                return applyTextEdit(in: sel, replacement: insertion, newSelection: NSRange(location: newCursor, length: 0))
            }
        }

        let insertion = "\n\(baseIndent)"
        let newCursor = sel.location + insertion.utf16.count
        return applyTextEdit(in: sel, replacement: insertion, newSelection: NSRange(location: newCursor, length: 0))
    }

    private func trimTrailingHorizontalWhitespace(_ s: String) -> String {
        var result = s
        while let last = result.last, last == " " || last == "\t" {
            result.removeLast()
        }
        return result
    }

    private func trimLeadingHorizontalWhitespace(_ s: String) -> String {
        var result = s
        while let first = result.first, first == " " || first == "\t" {
            result.removeFirst()
        }
        return result
    }

    private func affectedLineRange(for selection: NSRange, in nsText: NSString) -> (lineRange: NSRange, isMultiLine: Bool) {
        guard selection.length > 0 else {
            return (nsText.lineRange(for: selection), false)
        }
        var effectiveEnd = NSMaxRange(selection)
        if effectiveEnd > selection.location {
            let lastChar = nsText.character(at: effectiveEnd - 1)
            if lastChar == 0x0A || lastChar == 0x0D {
                effectiveEnd -= 1
            }
        }
        let effectiveRange = NSRange(location: selection.location, length: max(0, effectiveEnd - selection.location))
        let lineRange = nsText.lineRange(for: effectiveRange)
        let selectedSub = nsText.substring(with: effectiveRange)
        let isMultiLine = selectedSub.contains("\n") || selectedSub.contains("\r")
        return (lineRange, isMultiLine)
    }

    private func handleMultiLineTabIndent() -> Bool {
        let nsText = string as NSString
        let sel = selectedRange()
        guard sel.location != NSNotFound, sel.length > 0, sel.location + sel.length <= nsText.length else {
            return false
        }
        let (lineRange, isMultiLine) = affectedLineRange(for: sel, in: nsText)
        guard isMultiLine else { return false }

        let indentUnit = settingsStore.indentUnit
        let indentLen = indentUnit.utf16.count
        var updated = ""
        var lineCount = 0
        var pos = lineRange.location
        let end = NSMaxRange(lineRange)

        while pos < end {
            let singleLine = nsText.lineRange(for: NSRange(location: pos, length: 0))
            updated.append(indentUnit)
            updated.append(nsText.substring(with: singleLine))
            lineCount += 1
            pos = NSMaxRange(singleLine)
        }

        let newSelLocation: Int
        let newSelLength: Int
        if sel.location == lineRange.location {
            newSelLocation = sel.location
            newSelLength = sel.length + (lineCount * indentLen)
        } else {
            newSelLocation = sel.location + indentLen
            newSelLength = sel.length + max(0, (lineCount - 1) * indentLen)
        }

        return applyTextEdit(in: lineRange, replacement: updated, newSelection: NSRange(location: newSelLocation, length: newSelLength))
    }

    private func handleBacktabUnindent() -> Bool {
        let nsText = string as NSString
        let sel = selectedRange()
        guard sel.location != NSNotFound, sel.location + sel.length <= nsText.length else {
            return false
        }
        let (lineRange, _) = affectedLineRange(for: sel, in: nsText)

        var updated = ""
        var totalRemoved = 0
        var removedOnFirstLine = 0
        var isFirstLine = true
        var pos = lineRange.location
        let end = NSMaxRange(lineRange)

        // Handle empty text or cursor at trailing empty line after final newline
        if pos == end {
            return true
        }

        while pos < end {
            let singleLine = nsText.lineRange(for: NSRange(location: pos, length: 0))
            let lineStr = nsText.substring(with: singleLine)
            var removeCount = 0
            if lineStr.hasPrefix("\t") {
                removeCount = 1
            } else {
                let maxSpaces = settingsStore.tabSize
                for ch in lineStr {
                    if ch == " " && removeCount < maxSpaces {
                        removeCount += 1
                    } else {
                        break
                    }
                }
            }
            if isFirstLine {
                removedOnFirstLine = removeCount
                isFirstLine = false
            }
            totalRemoved += removeCount
            updated.append(String(lineStr.dropFirst(removeCount)))
            pos = NSMaxRange(singleLine)
        }

        guard totalRemoved > 0 else { return true }

        let offsetInFirstLine = sel.location - lineRange.location
        let removedBeforeSelStart = min(offsetInFirstLine, removedOnFirstLine)
        let newSelLocation = max(lineRange.location, sel.location - removedBeforeSelStart)
        let removedInsideSelection = max(0, totalRemoved - removedBeforeSelStart)
        let newSelLength = sel.length == 0 ? 0 : max(0, sel.length - removedInsideSelection)

        return applyTextEdit(in: lineRange, replacement: updated, newSelection: NSRange(location: newSelLocation, length: newSelLength))
    }

    private func applyTextEdit(in range: NSRange, replacement: String, newSelection: NSRange) -> Bool {
        if shouldChangeText(in: range, replacementString: replacement) {
            textStorage?.replaceCharacters(in: range, with: replacement)
            didChangeText()
            setSelectedRange(newSelection)
        }
        return true
    }
}

final class EditorWindowController: NSWindowController, NSTextViewDelegate, NSSplitViewDelegate {
    private let splitView = PaneSplitView()
    private let rightSplitView = PaneSplitView()
    private let editorPreviewSplitView = PaneSplitView()
    private let fileTree = FileTreeController()
    private let editorScrollView = NSScrollView()
    let textView = EditorTextView(usingTextLayoutManager: false)
    let findBar = FindReplaceBar()
    private let markdownPreviewView = MarkdownPreviewView()
    private let terminalView = TerminalView()
    private var lineNumberView: LineNumberRulerView!

    private enum TerminalDockPosition: String {
        case bottom = "Bottom"
        case right = "Right"
        case left = "Left"
        case top = "Top"
    }

    // Bottom status bar controls
    private let statusBar = NSView()
    private var statusBarHeightConstraint: NSLayoutConstraint!
    private var pathLabelTrailingToPreviewConstraint: NSLayoutConstraint!
    private var pathLabelTrailingToSidebarConstraint: NSLayoutConstraint!
    private var encodingTrailingToTintConstraint: NSLayoutConstraint!
    private var encodingTrailingToHideBtnConstraint: NSLayoutConstraint!
    private let leftStatusStack = NSStackView()
    private let gitBranchView = NSStackView()
    private let gitBranchIcon = NSImageView()
    private let gitBranchLabel = NSTextField(labelWithString: "")
    private let hideBottomBarBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Hide Bottom Bar")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let settingsBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let pathLabel = NSTextField(labelWithString: "Untitled")
    private let cursorLabel = NSTextField(labelWithString: "Ln 1, Col 1")
    private let langPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let encodingLabel = NSTextField(labelWithString: "UTF-8")
    private let previewBtn = HandCursorButton(image: NSImage(), target: nil, action: nil)
    private let webViewBtn = HandCursorButton(image: NSImage(), target: nil, action: nil)
    private let terminalBtn = HandCursorButton(image: NSImage(), target: nil, action: nil)
    private let editorBtn = HandCursorButton(image: NSImage(), target: nil, action: nil)
    private let editorCloseBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Editor")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let terminalDockBtn = HandCursorButton(image: NSImage(), target: nil, action: nil)
    private let sidebarSideBtn = HandCursorButton(image: NSImage(), target: nil, action: nil)
    private let wrapBtn = HandCursorButton(image: NSImage(), target: nil, action: nil)
    private let openInBrowserBtn = HandCursorButton(title: "Open in Browser", target: nil, action: nil)
    private let htmlBrowserTargetBtn = HandCursorButton(image: NSImage(), target: nil, action: nil)
    private let topOpenFolderBtn = HandCursorButton(title: "Open Folder", target: nil, action: nil)
    private let topOpenFileBtn = HandCursorButton(title: "Open File", target: nil, action: nil)
    private let editorDragHandle = DragGripView(tooltip: "Drag Editor to Reposition")
    private let dropPreviewView = NSView()
    private let quickOpenPanel = QuickOpenPanel()
    private let globalSearchPanel = GlobalSearchPanel()
    private let projectManagerPanel = ProjectManagerPanel()
    private let recentProjectsView = RecentProjectsView()
    private let titlebarTintView = NSView()
    private let projectTintBtn = HandCursorButton(
        image: NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Project Tint Color")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)) ?? NSImage(),
        target: nil,
        action: nil
    )
    private let projectTintDot = TintIndicatorDotView()
    private var tintPopover: NSPopover?
    private var tintObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var lineNumberWidthConstraint: NSLayoutConstraint!
    private var extraTerminals: [TerminalView] = []
    private var webViewPanes: [WebViewPane] = []
    private weak var draggedPane: NSView?
    private var pendingHoveredRegion: TerminalDockPosition?
    private var isSidebarOnRight = false
    var isWordWrapEnabled: Bool {
        EditorSettingsStore.shared.isWordWrapEnabled
    }
    private var terminalDockPosition: TerminalDockPosition = .right

    var isAutoSaveEnabled: Bool {
        get { EditorSettingsStore.shared.isAutoSaveEnabled }
        set { EditorSettingsStore.shared.isAutoSaveEnabled = newValue }
    }
    var isBottomBarHidden: Bool {
        get { !EditorSettingsStore.shared.isBottomBarVisible }
        set { EditorSettingsStore.shared.isBottomBarVisible = !newValue }
    }
    private var autoSaveWorkItem: DispatchWorkItem?
    private var overlayEventMonitor: Any?

    // MARK: - Multi-Window State & Callbacks
    var onOpenFoldersInNewWindows: (([URL]) -> Void)?
    var onRestartWithProject: ((URL) -> Void)?

    var hasOpenFolder: Bool {
        return currentFolderURL != nil
    }

    private var hasOpenOrModifiedContent: Bool {
        return currentFileURL != nil || !textView.string.isEmpty
    }

    private var hasMarkdownFileOpen: Bool {
        guard recentProjectsView.isHidden else { return false }
        if currentLanguage == .markdown { return true }
        guard let url = currentFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "md" || ext == "markdown" || ext == "mdown"
    }

    private var hasMermaidFileOpen: Bool {
        guard recentProjectsView.isHidden else { return false }
        if currentLanguage == .mermaid { return true }
        guard let url = currentFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "mmd" || ext == "mermaid"
    }

    private var hasPreviewableFileOpen: Bool {
        return hasMarkdownFileOpen || hasMermaidFileOpen
    }

    private var canShowPreview: Bool {
        return hasPreviewableFileOpen && !editorPreviewSplitView.isHidden
    }

    private static let defaultEditorFontSize: CGFloat = EditorSettingsStore.defaultEditorFontSize

    private(set) var currentFileURL: URL?
    private(set) var currentFolderURL: URL?
    private(set) var currentLanguage: CodeLanguage = .plainText
    private(set) var isDirty = false
    private(set) var fontSize: CGFloat = EditorSettingsStore.shared.editorFontSize
    private var editorFont: NSFont {
        NSFont(name: "SF Mono", size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    private var highlightWorkItem: DispatchWorkItem?
    private var scrollHighlightWorkItem: DispatchWorkItem?
    private var highlightedLargeFileRange: NSRange?
    private var previewUpdateWorkItem: DispatchWorkItem?
    private var gitBranchRefreshWorkItem: DispatchWorkItem?
    private var watchedGitDirURL: URL?
    private var gitDirWatcher: DispatchSourceFileSystemObject?
    private var windowActiveObserver: NSObjectProtocol?
    private(set) var searchMatches: [NSRange] = []
    private(set) var currentMatchIndex = -1
    private var findBarHeightConstraint: NSLayoutConstraint!

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "SubLite"
        win.appearance = NSAppearance(named: .darkAqua)
        win.titlebarAppearsTransparent = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.minSize = NSSize(width: 600, height: 400)
        win.center()
        super.init(window: win)
        setupUI()
        wireFindBar()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.layoutIfNeeded()
        if fileTree.containerView.isHidden {
            splitView.adjustSubviews()
        } else {
            positionSidebar()
        }
        if recentProjectsView.isHidden && !terminalView.isHidden {
            redistributeRightSplit()
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
        }
        if isWordWrapEnabled {
            applyWordWrap()
        }
    }

    private func setupUI() {
        guard let window = window else { return }
        let root = DropContainerView(frame: window.contentView!.bounds)
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.statusBg.cgColor
        root.onDropURLs = { [weak self] urls in self?.handleIncomingURLs(urls) }
        window.contentView = root

        let titlebarVibrancy = NSVisualEffectView()
        titlebarVibrancy.material = .sidebar
        titlebarVibrancy.blendingMode = .behindWindow
        titlebarVibrancy.state = .active
        titlebarVibrancy.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titlebarVibrancy)

        titlebarTintView.wantsLayer = true
        titlebarTintView.layer?.backgroundColor = NSColor.clear.cgColor
        titlebarTintView.isHidden = true
        titlebarTintView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titlebarTintView)

        // Configure TextView
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.allowsUndo = true
        textView.font = editorFont
        textView.backgroundColor = Theme.background
        textView.textColor = Theme.text
        textView.insertionPointColor = .white
        textView.selectedTextAttributes = [.backgroundColor: Theme.selection]
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width, .height]
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        textView.delegate = self
        textView.onDropURLs = { [weak self] urls in self?.handleIncomingURLs(urls) }
        textView.isCodeLanguageProvider = { [weak self] in self?.currentLanguage.isCodeFile ?? false }

        editorScrollView.documentView = textView
        editorScrollView.hasVerticalScroller = true
        editorScrollView.hasHorizontalScroller = true
        editorScrollView.drawsBackground = true
        editorScrollView.backgroundColor = Theme.background
        editorScrollView.borderType = .noBorder

        // Gutter line numbers (placed beside scrollView so NSScrollView ruler insets don't clip TextView)
        lineNumberView = LineNumberRulerView(textView: textView, scrollView: editorScrollView)
        lineNumberView.translatesAutoresizingMaskIntoConstraints = false

        editorScrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(editorDidScroll),
            name: NSView.boundsDidChangeNotification,
            object: editorScrollView.contentView
        )

        // Right pane (Gutter + Editor + Find Bar)
        let rightPane = NSView()
        rightPane.wantsLayer = true
        rightPane.layer?.backgroundColor = Theme.background.cgColor
        LiquidGlassChrome.applyPaneStyle(rightPane, cornerRadius: 10)
        editorScrollView.translatesAutoresizingMaskIntoConstraints = false
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findBar.isHidden = true
        rightPane.addSubview(lineNumberView)
        rightPane.addSubview(editorScrollView)
        rightPane.addSubview(findBar)

        let configureNativeTopBtn: (HandCursorButton, String, Selector) -> Void = { btn, symbol, action in
            btn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 11.5, fixedHeight: 24)
            btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: btn.title)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
            btn.imagePosition = .imageLeading
            btn.target = self
            btn.action = action
            btn.translatesAutoresizingMaskIntoConstraints = false
            rightPane.addSubview(btn)
        }

        configureNativeTopBtn(openInBrowserBtn, "safari", #selector(openInBrowserButtonClicked))
        openInBrowserBtn.isHidden = true

        configureNativeTopBtn(topOpenFolderBtn, "folder", #selector(openFolderDialog))
        configureNativeTopBtn(topOpenFileBtn, "doc", #selector(openFileDialog))

        editorCloseBtn.applyLiquidGlassStyle(controlSize: .regular, fontSize: 11.5, fixedHeight: 24, circular: true)
        editorCloseBtn.imagePosition = .imageOnly
        editorCloseBtn.toolTip = "Close Editor"
        editorCloseBtn.target = self
        editorCloseBtn.action = #selector(editorButtonClicked)
        editorCloseBtn.translatesAutoresizingMaskIntoConstraints = false
        rightPane.addSubview(editorCloseBtn)

        editorDragHandle.onDragMoved = { [weak self] event in
            guard let self = self else { return }
            self.updateDropPreview(for: event, pane: self.editorPreviewSplitView)
        }
        editorDragHandle.onDragEnded = { [weak self] _ in
            self?.commitDropPreview()
        }
        let editorDragPill = LiquidGlassChrome.wrapInGlassCapsule(editorDragHandle, width: 24, height: 24)
        rightPane.addSubview(editorDragPill)

        findBarHeightConstraint = findBar.heightAnchor.constraint(equalToConstant: 0)
        let lineNumbersVisible = EditorSettingsStore.shared.isLineNumbersVisible
        lineNumberView.isHidden = !lineNumbersVisible
        lineNumberWidthConstraint = lineNumberView.widthAnchor.constraint(
            equalToConstant: lineNumbersVisible ? lineNumberView.ruleThickness : 0
        )
        NSLayoutConstraint.activate([
            editorCloseBtn.topAnchor.constraint(equalTo: rightPane.topAnchor, constant: 8),
            editorCloseBtn.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -14),

            editorDragPill.centerYAnchor.constraint(equalTo: editorCloseBtn.centerYAnchor),
            editorDragPill.trailingAnchor.constraint(equalTo: editorCloseBtn.leadingAnchor, constant: -6),

            lineNumberView.topAnchor.constraint(equalTo: rightPane.topAnchor),
            lineNumberView.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            lineNumberView.bottomAnchor.constraint(equalTo: findBar.topAnchor),
            lineNumberWidthConstraint,

            editorScrollView.topAnchor.constraint(equalTo: rightPane.topAnchor),
            editorScrollView.leadingAnchor.constraint(equalTo: lineNumberView.trailingAnchor),
            editorScrollView.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            editorScrollView.bottomAnchor.constraint(equalTo: findBar.topAnchor),

            findBar.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            findBar.bottomAnchor.constraint(equalTo: rightPane.bottomAnchor),
            findBarHeightConstraint,

            openInBrowserBtn.centerYAnchor.constraint(equalTo: editorCloseBtn.centerYAnchor),
            openInBrowserBtn.trailingAnchor.constraint(equalTo: editorDragPill.leadingAnchor, constant: -6),

            topOpenFolderBtn.centerYAnchor.constraint(equalTo: editorCloseBtn.centerYAnchor),
            topOpenFolderBtn.trailingAnchor.constraint(equalTo: editorDragPill.leadingAnchor, constant: -6),

            topOpenFileBtn.centerYAnchor.constraint(equalTo: editorCloseBtn.centerYAnchor),
            topOpenFileBtn.trailingAnchor.constraint(equalTo: topOpenFolderBtn.leadingAnchor, constant: -6)
        ])

        // Editor + Markdown Preview split
        markdownPreviewView.isHidden = true
        LiquidGlassChrome.applyPaneStyle(markdownPreviewView, cornerRadius: 10)
        editorPreviewSplitView.wantsLayer = true
        editorPreviewSplitView.layer?.backgroundColor = NSColor.clear.cgColor
        editorPreviewSplitView.isVertical = true
        editorPreviewSplitView.dividerStyle = .thin
        editorPreviewSplitView.delegate = self
        editorPreviewSplitView.addArrangedSubview(rightPane)
        editorPreviewSplitView.addArrangedSubview(markdownPreviewView)
        editorPreviewSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        editorPreviewSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        // Right split: Editor/Preview Area + Integrated Terminal(s) (Bottom, Right, Left, or Top)
        terminalView.onClose = { [weak self] in self?.toggleTerminal() }
        terminalView.onSplitPane = { [weak self] in
            guard let self = self else { return }
            self.addSplitTerminalPane(after: self.terminalView)
        }
        terminalView.onDragMoved = { [weak self] event in
            guard let self = self else { return }
            self.updateDropPreview(for: event, pane: self.terminalView)
        }
        terminalView.onDragEnded = { [weak self] _ in
            self?.commitDropPreview()
        }
        terminalView.isHidden = false

        rightSplitView.wantsLayer = true
        rightSplitView.layer?.backgroundColor = NSColor.clear.cgColor
        rightSplitView.isVertical = true
        rightSplitView.dividerStyle = .thin
        rightSplitView.delegate = self
        rightSplitView.addArrangedSubview(editorPreviewSplitView)
        rightSplitView.addArrangedSubview(terminalView)
        rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        // Sidebar + SplitView
        fileTree.onSelectFile = { [weak self] url in self?.openFile(url) }
        fileTree.onOpenFolderRequested = { [weak self] in self?.openFolderDialog() }
        fileTree.onShowGlobalSearch = { [weak self] in self?.showGlobalSearch() }
        fileTree.onShowProjectManager = { [weak self] in self?.showProjectManager() }
        fileTree.onConfigureTint = { [weak self] in self?.showProjectTintPicker() }
        fileTree.onDidCreateItem = { [weak self] in
            guard let self = self, let folderURL = self.currentFolderURL else { return }
            self.quickOpenPanel.indexFolder(folderURL)
        }
        fileTree.onDropURLs = { [weak self] urls in self?.handleIncomingURLs(urls) }
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addArrangedSubview(fileTree.containerView)
        splitView.addArrangedSubview(rightSplitView)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        splitView.translatesAutoresizingMaskIntoConstraints = false

        // Bottom Status Bar
        statusBar.wantsLayer = true
        statusBar.layer?.backgroundColor = Theme.statusBg.cgColor
        statusBar.translatesAutoresizingMaskIntoConstraints = false

        let statusTopBorder = NSView()
        statusTopBorder.wantsLayer = true
        statusTopBorder.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        statusTopBorder.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(statusTopBorder)

        for lbl in [cursorLabel, encodingLabel] {
            lbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            lbl.textColor = NSColor(white: 0.68, alpha: 1.0)
            lbl.translatesAutoresizingMaskIntoConstraints = false
            statusBar.addSubview(lbl)
        }
        pathLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = NSColor(white: 0.78, alpha: 1.0)
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        gitBranchIcon.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Git Branch")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
        gitBranchIcon.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
        gitBranchIcon.setContentHuggingPriority(.required, for: .horizontal)
        gitBranchIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        gitBranchLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        gitBranchLabel.textColor = NSColor(white: 0.78, alpha: 1.0)
        gitBranchLabel.lineBreakMode = .byTruncatingTail
        gitBranchLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        gitBranchView.orientation = .horizontal
        gitBranchView.alignment = .centerY
        gitBranchView.spacing = 4
        gitBranchView.addArrangedSubview(gitBranchIcon)
        gitBranchView.addArrangedSubview(gitBranchLabel)
        gitBranchView.isHidden = true

        leftStatusStack.orientation = .horizontal
        leftStatusStack.alignment = .centerY
        leftStatusStack.spacing = 10
        leftStatusStack.translatesAutoresizingMaskIntoConstraints = false
        leftStatusStack.addArrangedSubview(pathLabel)
        leftStatusStack.addArrangedSubview(gitBranchView)
        leftStatusStack.addArrangedSubview(htmlBrowserTargetBtn)
        statusBar.addSubview(leftStatusStack)

        for btn in [previewBtn, sidebarSideBtn, wrapBtn, editorBtn, webViewBtn, terminalBtn, terminalDockBtn] {
            btn.isBordered = false
            btn.imagePosition = .imageOnly
            btn.imageScaling = .scaleProportionallyDown
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 5
            btn.layer?.cornerCurve = .continuous
            btn.layer?.backgroundColor = NSColor.clear.cgColor
            btn.contentTintColor = NSColor(white: 0.68, alpha: 1.0)
            btn.target = self
            btn.translatesAutoresizingMaskIntoConstraints = false
            statusBar.addSubview(btn)
        }
        previewBtn.action = #selector(previewButtonClicked)
        sidebarSideBtn.action = #selector(sidebarSideButtonClicked)
        wrapBtn.action = #selector(wordWrapButtonClicked)
        editorBtn.action = #selector(editorButtonClicked)
        webViewBtn.action = #selector(webViewButtonClicked)
        webViewBtn.onRightClick = { [weak self] in self?.addWebViewPane() }
        webViewBtn.toolTip = "Toggle WebView (Right-click to launch another)"
        terminalBtn.action = #selector(terminalButtonClicked)
        terminalDockBtn.action = #selector(terminalDockButtonClicked)

        func makeStatusDivider() -> NSView {
            let div = NSView()
            div.wantsLayer = true
            div.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.10).cgColor
            div.translatesAutoresizingMaskIntoConstraints = false
            statusBar.addSubview(div)
            NSLayoutConstraint.activate([
                div.widthAnchor.constraint(equalToConstant: 1),
                div.heightAnchor.constraint(equalToConstant: 12),
                div.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
            ])
            return div
        }
        let toolsPaneDivider = makeStatusDivider()
        let paneInfoDivider = makeStatusDivider()
        let langEncodingDivider = makeStatusDivider()

        langPopup.isBordered = false
        langPopup.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        langPopup.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
        langPopup.translatesAutoresizingMaskIntoConstraints = false
        for lang in CodeLanguage.allCases {
            langPopup.addItem(withTitle: lang.rawValue)
        }
        langPopup.selectItem(withTitle: currentLanguage.rawValue)
        langPopup.target = self
        langPopup.action = #selector(languageChanged(_:))
        statusBar.addSubview(langPopup)

        hideBottomBarBtn.isBordered = false
        hideBottomBarBtn.imagePosition = .imageOnly
        hideBottomBarBtn.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
        hideBottomBarBtn.toolTip = "Hide Bottom Bar (⌥⌘B)"
        hideBottomBarBtn.target = self
        hideBottomBarBtn.action = #selector(hideBottomBarButtonClicked)
        hideBottomBarBtn.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(hideBottomBarBtn)

        settingsBtn.isBordered = false
        settingsBtn.imagePosition = .imageOnly
        settingsBtn.contentTintColor = NSColor(white: 0.68, alpha: 1.0)
        settingsBtn.toolTip = "Settings (⌘,)"
        settingsBtn.target = self
        settingsBtn.action = #selector(settingsButtonClicked)
        settingsBtn.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(settingsBtn)

        htmlBrowserTargetBtn.isBordered = false
        htmlBrowserTargetBtn.imagePosition = .imageOnly
        htmlBrowserTargetBtn.imageScaling = .scaleProportionallyDown
        htmlBrowserTargetBtn.wantsLayer = true
        htmlBrowserTargetBtn.layer?.cornerRadius = 5
        htmlBrowserTargetBtn.layer?.cornerCurve = .continuous
        htmlBrowserTargetBtn.target = self
        htmlBrowserTargetBtn.action = #selector(htmlBrowserTargetButtonClicked)
        htmlBrowserTargetBtn.isHidden = true
        htmlBrowserTargetBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            htmlBrowserTargetBtn.widthAnchor.constraint(equalToConstant: 24),
            htmlBrowserTargetBtn.heightAnchor.constraint(equalToConstant: 20)
        ])

        projectTintBtn.isBordered = false
        projectTintBtn.imagePosition = .imageOnly
        projectTintBtn.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
        projectTintBtn.toolTip = "Project Tint Color"
        projectTintBtn.target = self
        projectTintBtn.action = #selector(projectTintButtonClicked)
        projectTintBtn.isHidden = true
        projectTintBtn.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(projectTintBtn)

        projectTintDot.wantsLayer = true
        projectTintDot.layer?.cornerRadius = 3.0
        projectTintDot.layer?.borderWidth = 0.75
        projectTintDot.layer?.borderColor = NSColor(white: 1.0, alpha: 0.75).cgColor
        projectTintDot.isHidden = true
        projectTintDot.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(projectTintDot)

        pathLabelTrailingToPreviewConstraint = leftStatusStack.trailingAnchor.constraint(lessThanOrEqualTo: previewBtn.leadingAnchor, constant: -12)
        pathLabelTrailingToSidebarConstraint = leftStatusStack.trailingAnchor.constraint(lessThanOrEqualTo: sidebarSideBtn.leadingAnchor, constant: -12)
        encodingTrailingToTintConstraint = encodingLabel.trailingAnchor.constraint(equalTo: projectTintBtn.leadingAnchor, constant: -8)
        encodingTrailingToHideBtnConstraint = encodingLabel.trailingAnchor.constraint(equalTo: settingsBtn.leadingAnchor, constant: -8)

        NSLayoutConstraint.activate([
            statusTopBorder.topAnchor.constraint(equalTo: statusBar.topAnchor),
            statusTopBorder.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            statusTopBorder.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),
            statusTopBorder.heightAnchor.constraint(equalToConstant: 1),

            leftStatusStack.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            leftStatusStack.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            pathLabelTrailingToSidebarConstraint,
            gitBranchLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 180),

            hideBottomBarBtn.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -10),
            hideBottomBarBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            hideBottomBarBtn.widthAnchor.constraint(equalToConstant: 20),
            hideBottomBarBtn.heightAnchor.constraint(equalToConstant: 20),

            settingsBtn.trailingAnchor.constraint(equalTo: hideBottomBarBtn.leadingAnchor, constant: -4),
            settingsBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            settingsBtn.widthAnchor.constraint(equalToConstant: 20),
            settingsBtn.heightAnchor.constraint(equalToConstant: 20),

            projectTintBtn.trailingAnchor.constraint(equalTo: settingsBtn.leadingAnchor, constant: -4),
            projectTintBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            projectTintBtn.widthAnchor.constraint(equalToConstant: 20),
            projectTintBtn.heightAnchor.constraint(equalToConstant: 20),

            projectTintDot.widthAnchor.constraint(equalToConstant: 6),
            projectTintDot.heightAnchor.constraint(equalToConstant: 6),
            projectTintDot.trailingAnchor.constraint(equalTo: projectTintBtn.trailingAnchor),
            projectTintDot.bottomAnchor.constraint(equalTo: projectTintBtn.bottomAnchor),

            encodingTrailingToHideBtnConstraint,
            encodingLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            langEncodingDivider.trailingAnchor.constraint(equalTo: encodingLabel.leadingAnchor, constant: -8),

            langPopup.trailingAnchor.constraint(equalTo: langEncodingDivider.leadingAnchor, constant: -4),
            langPopup.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            cursorLabel.trailingAnchor.constraint(equalTo: langPopup.leadingAnchor, constant: -10),
            cursorLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            paneInfoDivider.trailingAnchor.constraint(equalTo: cursorLabel.leadingAnchor, constant: -10),

            terminalDockBtn.trailingAnchor.constraint(equalTo: paneInfoDivider.leadingAnchor, constant: -8),
            terminalDockBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            terminalDockBtn.widthAnchor.constraint(equalToConstant: 24),
            terminalDockBtn.heightAnchor.constraint(equalToConstant: 20),

            terminalBtn.trailingAnchor.constraint(equalTo: terminalDockBtn.leadingAnchor, constant: -4),
            terminalBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            terminalBtn.widthAnchor.constraint(equalToConstant: 24),
            terminalBtn.heightAnchor.constraint(equalToConstant: 20),

            webViewBtn.trailingAnchor.constraint(equalTo: terminalBtn.leadingAnchor, constant: -4),
            webViewBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            webViewBtn.widthAnchor.constraint(equalToConstant: 24),
            webViewBtn.heightAnchor.constraint(equalToConstant: 20),

            editorBtn.trailingAnchor.constraint(equalTo: webViewBtn.leadingAnchor, constant: -4),
            editorBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            editorBtn.widthAnchor.constraint(equalToConstant: 24),
            editorBtn.heightAnchor.constraint(equalToConstant: 20),

            toolsPaneDivider.trailingAnchor.constraint(equalTo: editorBtn.leadingAnchor, constant: -8),

            wrapBtn.trailingAnchor.constraint(equalTo: toolsPaneDivider.leadingAnchor, constant: -8),
            wrapBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            wrapBtn.widthAnchor.constraint(equalToConstant: 24),
            wrapBtn.heightAnchor.constraint(equalToConstant: 20),

            sidebarSideBtn.trailingAnchor.constraint(equalTo: wrapBtn.leadingAnchor, constant: -4),
            sidebarSideBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            sidebarSideBtn.widthAnchor.constraint(equalToConstant: 24),
            sidebarSideBtn.heightAnchor.constraint(equalToConstant: 20),

            previewBtn.trailingAnchor.constraint(equalTo: sidebarSideBtn.leadingAnchor, constant: -4),
            previewBtn.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            previewBtn.widthAnchor.constraint(equalToConstant: 24),
            previewBtn.heightAnchor.constraint(equalToConstant: 20)
        ])

        root.addSubview(splitView)

        recentProjectsView.translatesAutoresizingMaskIntoConstraints = false
        recentProjectsView.onOpenProject = { [weak self] url in self?.openFolder(url) }
        recentProjectsView.onOpenInNewWindow = { [weak self] url in self?.onOpenFoldersInNewWindows?([url]) }
        recentProjectsView.onOpenFolderRequested = { [weak self] in self?.openFolderDialog() }
        recentProjectsView.onOpenFileRequested = { [weak self] in self?.openFileDialog() }
        recentProjectsView.onNewFileRequested = { [weak self] in self?.newFile() }
        root.addSubview(recentProjectsView)

        root.addSubview(statusBar)

        dropPreviewView.wantsLayer = true
        dropPreviewView.layer?.backgroundColor = NSColor(hex: 0x61AFEF, alpha: 0.22).cgColor
        dropPreviewView.layer?.borderColor = NSColor(hex: 0x61AFEF).cgColor
        dropPreviewView.layer?.borderWidth = 2
        dropPreviewView.layer?.cornerRadius = 6
        dropPreviewView.isHidden = true
        root.addSubview(dropPreviewView)

        quickOpenPanel.translatesAutoresizingMaskIntoConstraints = false
        quickOpenPanel.isHidden = true
        quickOpenPanel.onSelectFile = { [weak self] url in self?.openFile(url) }
        quickOpenPanel.onClose = { [weak self] in
            guard let self = self else { return }
            if self.recentProjectsView.isHidden {
                self.window?.makeFirstResponder(self.textView)
            }
        }
        root.addSubview(quickOpenPanel)

        globalSearchPanel.translatesAutoresizingMaskIntoConstraints = false
        globalSearchPanel.isHidden = true
        globalSearchPanel.onSelectResult = { [weak self] result in
            self?.openFile(
                result.url,
                line: result.lineNumber,
                column: result.column,
                matchLength: result.matchLength
            )
        }
        globalSearchPanel.onClose = { [weak self] in
            guard let self = self else { return }
            if self.recentProjectsView.isHidden {
                self.window?.makeFirstResponder(self.textView)
            }
        }
        root.addSubview(globalSearchPanel)

        projectManagerPanel.translatesAutoresizingMaskIntoConstraints = false
        projectManagerPanel.isHidden = true
        projectManagerPanel.onSelectProject = { [weak self] url, inNewWindow in
            guard let self = self else { return }
            if inNewWindow {
                self.onOpenFoldersInNewWindows?([url])
            } else {
                self.promptProjectManagerOpenBehavior(for: url)
            }
        }
        projectManagerPanel.onOpenNewFolderRequested = { [weak self] in self?.openFolderDialog() }
        projectManagerPanel.onClose = { [weak self] in
            guard let self = self else { return }
            if self.recentProjectsView.isHidden {
                self.window?.makeFirstResponder(self.textView)
            }
        }
        root.addSubview(projectManagerPanel)

        let quickOpenWidth = quickOpenPanel.widthAnchor.constraint(equalToConstant: 560)
        quickOpenWidth.priority = .defaultHigh
        let globalSearchWidth = globalSearchPanel.widthAnchor.constraint(equalToConstant: 640)
        globalSearchWidth.priority = .defaultHigh
        let projectManagerWidth = projectManagerPanel.widthAnchor.constraint(equalToConstant: 560)
        projectManagerWidth.priority = .defaultHigh

        let topContentAnchor = (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor
        statusBarHeightConstraint = statusBar.heightAnchor.constraint(equalToConstant: 28)
        NSLayoutConstraint.activate([
            titlebarVibrancy.topAnchor.constraint(equalTo: root.topAnchor),
            titlebarVibrancy.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            titlebarVibrancy.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            titlebarVibrancy.bottomAnchor.constraint(equalTo: topContentAnchor),

            titlebarTintView.topAnchor.constraint(equalTo: titlebarVibrancy.topAnchor),
            titlebarTintView.leadingAnchor.constraint(equalTo: titlebarVibrancy.leadingAnchor),
            titlebarTintView.trailingAnchor.constraint(equalTo: titlebarVibrancy.trailingAnchor),
            titlebarTintView.bottomAnchor.constraint(equalTo: titlebarVibrancy.bottomAnchor),

            quickOpenPanel.topAnchor.constraint(equalTo: topContentAnchor, constant: 12),
            quickOpenPanel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            quickOpenWidth,
            quickOpenPanel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -40),
            quickOpenPanel.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),

            globalSearchPanel.topAnchor.constraint(equalTo: topContentAnchor, constant: 12),
            globalSearchPanel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            globalSearchWidth,
            globalSearchPanel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -40),
            globalSearchPanel.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),

            projectManagerPanel.topAnchor.constraint(equalTo: topContentAnchor, constant: 12),
            projectManagerPanel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            projectManagerWidth,
            projectManagerPanel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -40),
            projectManagerPanel.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),

            splitView.topAnchor.constraint(equalTo: topContentAnchor, constant: 4),
            splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            splitView.bottomAnchor.constraint(equalTo: statusBar.topAnchor, constant: -4),

            recentProjectsView.topAnchor.constraint(equalTo: topContentAnchor),
            recentProjectsView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            recentProjectsView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            recentProjectsView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBarHeightConstraint
        ])

        // Collapse sidebar initially until a folder is opened (before layout so splitView starts full-width)
        fileTree.containerView.isHidden = true
        applyBottomBarVisibility()
        applyWordWrap()
        splitView.adjustSubviews()
        redistributeRightSplit()
        applyProjectTint()
        updateChrome()
        setupOverlayEventMonitor()
        tintObserver = NotificationCenter.default.addObserver(
            forName: ProjectTintStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self, let folder = self.currentFolderURL else { return }
            if let path = note.userInfo?["path"] as? String,
               path != folder.standardizedFileURL.path {
                return
            }
            self.applyProjectTint()
        }
        windowActiveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeMainNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.updateGitBranch()
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: EditorSettingsStore.didChangeNotification,
            object: EditorSettingsStore.shared,
            queue: .main
        ) { [weak self] _ in
            self?.applySettingsChanges()
        }
    }

    deinit {
        stopWatchingGitDir()
        NotificationCenter.default.removeObserver(self)
        if let tintObserver = tintObserver {
            NotificationCenter.default.removeObserver(tintObserver)
        }
        if let windowActiveObserver = windowActiveObserver {
            NotificationCenter.default.removeObserver(windowActiveObserver)
        }
        if let settingsObserver = settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
        ProjectTintColorPanelCoordinator.shared.detach(owner: self)
        if let monitor = overlayEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func setupOverlayEventMonitor() {
        overlayEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self = self, let win = self.window, event.window === win else { return event }
            let quickOpenVisible = !self.quickOpenPanel.isHidden
            let globalSearchVisible = !self.globalSearchPanel.isHidden
            let projectManagerVisible = !self.projectManagerPanel.isHidden
            guard quickOpenVisible || globalSearchVisible || projectManagerVisible else { return event }

            if event.type == .keyDown {
                if event.keyCode == 53 { // Escape closes active overlay regardless of focus
                    if projectManagerVisible {
                        self.projectManagerPanel.closeManager()
                    }
                    if globalSearchVisible {
                        self.globalSearchPanel.closePanel()
                    }
                    if quickOpenVisible {
                        self.quickOpenPanel.closePalette()
                    }
                    return nil
                }
                return event
            }

            let point = event.locationInWindow
            if projectManagerVisible {
                let panelRect = self.projectManagerPanel.convert(self.projectManagerPanel.bounds, to: nil)
                if !panelRect.contains(point) {
                    let hitSidebarProjects = !self.fileTree.containerView.isHidden &&
                        self.fileTree.isPointInProjectsButton(point)
                    // Let left-click on a toggle button close via its own action instead of closing and re-opening.
                    if !(event.type == .leftMouseDown && hitSidebarProjects) {
                        self.projectManagerPanel.closeManager()
                    }
                }
            }
            if globalSearchVisible {
                let panelRect = self.globalSearchPanel.convert(self.globalSearchPanel.bounds, to: nil)
                if !panelRect.contains(point) {
                    let hitSidebarSearch = !self.fileTree.containerView.isHidden &&
                        self.fileTree.isPointInSearchButton(point)
                    if !(event.type == .leftMouseDown && hitSidebarSearch) {
                        self.globalSearchPanel.closePanel()
                    }
                }
            }
            if quickOpenVisible {
                let panelRect = self.quickOpenPanel.convert(self.quickOpenPanel.bounds, to: nil)
                if !panelRect.contains(point) {
                    self.quickOpenPanel.closePalette()
                }
            }
            return event
        }
    }

    // MARK: - Lifecycle Cleanup
    func prepareForClose() {
        saveCurrentFolderSessionState()
        tintPopover?.close()
        tintPopover = nil
        ProjectTintColorPanelCoordinator.shared.detach(owner: self)
        if let monitor = overlayEventMonitor {
            NSEvent.removeMonitor(monitor)
            overlayEventMonitor = nil
        }
        autoSaveWorkItem?.cancel()
        performAutoSave()
        terminalView.stopAllSessions()
        for t in extraTerminals {
            t.stopAllSessions()
        }
        for pane in webViewPanes {
            pane.cleanup()
        }
    }

    func showQuickOpen() {
        if !projectManagerPanel.isHidden {
            projectManagerPanel.closeManager()
        }
        if !globalSearchPanel.isHidden {
            globalSearchPanel.closePanel()
        }
        if !quickOpenPanel.isHidden {
            quickOpenPanel.closePalette()
            return
        }
        if currentFolderURL == nil, let dir = currentFileURL?.deletingLastPathComponent() {
            quickOpenPanel.indexFolder(dir)
        }
        quickOpenPanel.openPalette()
    }

    func showGlobalSearch() {
        if !projectManagerPanel.isHidden {
            projectManagerPanel.closeManager()
        }
        if !quickOpenPanel.isHidden {
            quickOpenPanel.closePalette()
        }
        if !globalSearchPanel.isHidden {
            globalSearchPanel.closePanel()
            return
        }
        let targetFolder = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
        let selected = (textView.string as NSString).substring(with: textView.selectedRange())
        let initialQuery = (!selected.isEmpty && !selected.contains("\n")) ? selected : nil
        globalSearchPanel.openPanel(folderURL: targetFolder, initialQuery: initialQuery)
    }

    func showProjectManager() {
        if !quickOpenPanel.isHidden {
            quickOpenPanel.closePalette()
        }
        if !globalSearchPanel.isHidden {
            globalSearchPanel.closePanel()
        }
        if !projectManagerPanel.isHidden {
            projectManagerPanel.closeManager()
            return
        }
        projectManagerPanel.openManager(currentFolder: currentFolderURL)
    }

    @objc private func projectTintButtonClicked() {
        showProjectTintPicker()
    }

    func showProjectTintPicker() {
        guard let folderURL = currentFolderURL else { return }
        if !quickOpenPanel.isHidden { quickOpenPanel.closePalette() }
        if !globalSearchPanel.isHidden { globalSearchPanel.closePanel() }
        if !projectManagerPanel.isHidden { projectManagerPanel.closeManager() }

        if let popover = tintPopover, popover.isShown {
            popover.close()
            return
        }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = ProjectTintPopoverController(
            folderURL: folderURL,
            colorPanelOwner: self
        )
        tintPopover = popover

        if !statusBar.isHidden, !projectTintBtn.isHidden, projectTintBtn.window != nil {
            popover.show(relativeTo: projectTintBtn.bounds, of: projectTintBtn, preferredEdge: .maxY)
        } else if !fileTree.containerView.isHidden {
            popover.show(relativeTo: fileTree.containerView.bounds, of: fileTree.containerView, preferredEdge: .maxX)
        } else if let contentView = window?.contentView {
            let anchor = NSRect(x: contentView.bounds.midX - 1, y: contentView.bounds.maxY - 2, width: 2, height: 2)
            popover.show(relativeTo: anchor, of: contentView, preferredEdge: .minY)
        }
    }

    private func applyProjectTint() {
        let hasFolder = (currentFolderURL != nil)
        projectTintBtn.isHidden = !hasFolder
        if hasFolder {
            encodingTrailingToHideBtnConstraint.isActive = false
            encodingTrailingToTintConstraint.isActive = true
        } else {
            encodingTrailingToTintConstraint.isActive = false
            encodingTrailingToHideBtnConstraint.isActive = true
        }

        let tint = ProjectTintStore.shared.tint(for: currentFolderURL)
        if let tint = tint {
            titlebarTintView.layer?.backgroundColor = tint.blendedColor.cgColor
            titlebarTintView.isHidden = false
            projectTintDot.layer?.backgroundColor = tint.baseColor.cgColor
            projectTintDot.isHidden = !hasFolder
            projectTintBtn.contentTintColor = tint.baseColor
        } else {
            titlebarTintView.layer?.backgroundColor = NSColor.clear.cgColor
            titlebarTintView.isHidden = true
            projectTintDot.isHidden = true
            projectTintBtn.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
        }
        fileTree.setTint(tint)
    }

    private func enterWorkspaceIfNeeded() {
        guard !recentProjectsView.isHidden else { return }
        recentProjectsView.isHidden = true
        if !terminalView.isHidden {
            redistributeRightSplit()
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
        }
    }

    func toggleAutoSave() {
        isAutoSaveEnabled.toggle()
        if isAutoSaveEnabled {
            performAutoSave()
        } else {
            autoSaveWorkItem?.cancel()
        }
    }

    private func scheduleAutoSave() {
        guard isAutoSaveEnabled, currentFileURL != nil else { return }
        autoSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.performAutoSave()
        }
        autoSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    private func formattedTextBeforeSaving() -> String {
        let formatted = EditorSettingsStore.shared.formattedTextForSave(textView.string)
        if formatted != textView.string {
            let previousSel = textView.selectedRange()
            textView.string = formatted
            let maxLen = (formatted as NSString).length
            let clampedLoc = min(previousSel.location, maxLen)
            let clampedLen = min(previousSel.length, maxLen - clampedLoc)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
            applyHighlighting(resetFullBaseAttributes: true)
            lineNumberView.invalidateLineCache()
        }
        return formatted
    }

    private func performAutoSave() {
        guard isAutoSaveEnabled, isDirty, let url = currentFileURL else { return }
        do {
            let content = formattedTextBeforeSaving()
            try content.write(to: url, atomically: true, encoding: .utf8)
            isDirty = false
            updateChrome()
        } catch {
            // Ignore transient auto-save errors; user can still save manually
        }
    }

    // MARK: - File & Folder Operations
    func handleIncomingURLs(_ urls: [URL]) {
        var folders: [URL] = []
        var files: [URL] = []

        for url in urls {
            let standardized = url.standardizedFileURL
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    folders.append(standardized)
                } else {
                    files.append(standardized)
                }
            }
        }

        for fileURL in files {
            openFile(fileURL)
        }

        if !folders.isEmpty {
            handleIncomingFolders(folders)
        }
    }

    func handleIncomingFolders(_ folders: [URL]) {
        guard !folders.isEmpty else { return }

        // Single folder dropped onto an empty window loads directly
        if !hasOpenFolder && folders.count == 1 {
            openFolder(folders[0])
            return
        }

        promptForFolderOpenBehavior(folders)
    }

    private func promptForFolderOpenBehavior(_ folders: [URL]) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "Open Folder")

        if folders.count == 1 {
            let folderName = folders[0].lastPathComponent
            alert.messageText = "Open \"\(folderName)\"?"
            alert.informativeText = "This window already has a folder open. Choose whether to open it in a new window or replace the current workspace."
        } else {
            alert.messageText = "Open \(folders.count) Folders?"
            alert.informativeText = "Open each folder in its own new window, or open \"\(folders[0].lastPathComponent)\" in the current window and the remaining \(folders.count - 1) in new windows."
        }

        alert.addButton(withTitle: "Open in New Window")      // .alertFirstButtonReturn
        alert.addButton(withTitle: "Open in Current Window")  // .alertSecondButtonReturn
        alert.addButton(withTitle: "Cancel")                  // .alertThirdButtonReturn

        let applyChoice: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self else { return }
            switch response {
            case .alertFirstButtonReturn:
                if !self.hasOpenFolder && !self.hasOpenOrModifiedContent {
                    self.openFolder(folders[0])
                    if folders.count > 1 {
                        self.onOpenFoldersInNewWindows?(Array(folders.dropFirst()))
                    }
                } else {
                    self.onOpenFoldersInNewWindows?(folders)
                }
            case .alertSecondButtonReturn:
                self.openFolder(folders[0])
                if folders.count > 1 {
                    self.onOpenFoldersInNewWindows?(Array(folders.dropFirst()))
                }
            default:
                break
            }
        }

        if let window = self.window {
            alert.beginSheetModal(for: window, completionHandler: applyChoice)
        } else {
            applyChoice(alert.runModal())
        }
    }

    private func promptProjectManagerOpenBehavior(for url: URL) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "Open Project")
        alert.messageText = "Open \"\(url.lastPathComponent)\"?"
        alert.informativeText = "Choose whether to open this project in the existing window (restarts SubLite to this project) or in a new window."

        alert.addButton(withTitle: "Open in Existing Window") // .alertFirstButtonReturn (default)
        alert.addButton(withTitle: "Open in New Window")      // .alertSecondButtonReturn
        alert.addButton(withTitle: "Cancel")                  // .alertThirdButtonReturn

        let applyChoice: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self else { return }
            switch response {
            case .alertFirstButtonReturn:
                self.onRestartWithProject?(url)
            case .alertSecondButtonReturn:
                self.onOpenFoldersInNewWindows?([url])
            default:
                break
            }
        }

        if let window = self.window {
            alert.beginSheetModal(for: window, completionHandler: applyChoice)
        } else {
            applyChoice(alert.runModal())
        }
    }

    func newFile() {
        enterWorkspaceIfNeeded()
        if editorPreviewSplitView.isHidden {
            editorPreviewSplitView.isHidden = false
            redistributeRightSplit()
        }
        currentFileURL = nil
        currentLanguage = .plainText
        isDirty = false
        highlightWorkItem?.cancel()
        scrollHighlightWorkItem?.cancel()
        highlightedLargeFileRange = nil
        textView.string = ""
        lineNumberView.invalidateLineCache()
        saveCurrentFolderSessionState()
        updateChrome()
        window?.makeFirstResponder(textView)
    }

    func openFile(_ url: URL, line: Int? = nil, column: Int? = nil, matchLength: Int? = nil) {
        ensureEditorVisible()
        do {
            let content: String
            if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
                content = utf8
            } else {
                var enc = String.Encoding.utf8
                content = try String(contentsOf: url, usedEncoding: &enc)
            }
            currentFileURL = url
            currentLanguage = CodeLanguage.detect(from: url)
            isDirty = false
            autoSaveWorkItem?.cancel()
            quickOpenPanel.recordRecentFile(url)
            scrollHighlightWorkItem?.cancel()
            highlightedLargeFileRange = nil
            textView.typingAttributes = [
                .foregroundColor: Theme.text,
                .font: editorFont
            ]
            textView.string = content
            lineNumberView.invalidateLineCache()
            if let tc = textView.textContainer {
                textView.layoutManager?.ensureLayout(for: tc)
            }
            if let line = line {
                selectLocation(line: line, column: column ?? 0, length: matchLength ?? 0)
            } else {
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scrollToBeginningOfDocument(nil)
            }
            applyHighlighting(resetFullBaseAttributes: true)
            textView.needsDisplay = true
            saveCurrentFolderSessionState()
            updateChrome()
            if hasPreviewableFileOpen && !markdownPreviewView.isHidden {
                updatePreview(resetScroll: true)
            }
            window?.makeFirstResponder(textView)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    func selectLocation(line: Int, column: Int, length: Int) {
        let nsString = textView.string as NSString
        let totalLength = nsString.length
        var currentLine = 1
        var lineStart = 0

        while currentLine < line && lineStart < totalLength {
            let lineRange = nsString.lineRange(for: NSRange(location: lineStart, length: 0))
            lineStart = NSMaxRange(lineRange)
            currentLine += 1
        }

        let targetLineRange = nsString.lineRange(for: NSRange(location: min(lineStart, totalLength), length: 0))
        let clampedCol = min(max(0, column), targetLineRange.length)
        let loc = min(targetLineRange.location + clampedCol, totalLength)
        let len = min(max(0, length), totalLength - loc)
        let selection = NSRange(location: loc, length: len)

        textView.setSelectedRange(selection)
        textView.scrollRangeToVisible(selection)
        if len > 0 {
            textView.showFindIndicator(for: selection)
        }
    }

    func openFolder(_ url: URL) {
        let standardized = url.standardizedFileURL
        let isSwitchingFolder = (currentFolderURL != nil && currentFolderURL != standardized)
        let isNewOrSwitchedFolder = (currentFolderURL == nil || isSwitchingFolder)
        if isSwitchingFolder {
            saveCurrentFolderSessionState()
            tintPopover?.close()
            ProjectTintColorPanelCoordinator.shared.detach(owner: self)
            autoSaveWorkItem?.cancel()
            performAutoSave()
            currentFileURL = nil
            currentLanguage = .plainText
            isDirty = false
            highlightWorkItem?.cancel()
            scrollHighlightWorkItem?.cancel()
            highlightedLargeFileRange = nil
            textView.string = ""
            lineNumberView.invalidateLineCache()
            if !findBar.isHidden {
                hideFindBar()
            }
        }
        currentFolderURL = standardized
        RecentProjectsStore.shared.record(standardized)
        let startedFromWelcome = !recentProjectsView.isHidden
        enterWorkspaceIfNeeded()
        fileTree.containerView.isHidden = false
        fileTree.loadFolder(standardized)
        quickOpenPanel.indexFolder(standardized)
        positionSidebar()
        if !terminalView.isHidden && !startedFromWelcome {
            terminalView.setWorkingDirectory(standardized)
        }
        applyProjectTint()
        if isNewOrSwitchedFolder {
            restoreFolderSessionState(for: standardized)
        }
        updateChrome()
    }

    private func saveCurrentFolderSessionState() {
        guard let folderURL = currentFolderURL else { return }
        let state = FolderSessionState(
            lastFilePath: currentFileURL?.standardizedFileURL.path,
            isEditorHidden: editorPreviewSplitView.isHidden
        )
        FolderSessionStore.shared.setState(state, for: folderURL)
    }

    private func restoreFolderSessionState(for folderURL: URL) {
        let savedState = FolderSessionStore.shared.state(for: folderURL)
        if let savedState = savedState,
           !savedState.isEditorHidden,
           let filePath = savedState.lastFilePath {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: filePath, isDirectory: &isDir), !isDir.boolValue {
                openFile(URL(fileURLWithPath: filePath))
                return
            }
        }

        editorPreviewSplitView.isHidden = true
        if terminalView.isHidden && extraTerminals.isEmpty && webViewPanes.isEmpty {
            terminalView.isHidden = false
        }
        redistributeRightSplit()
        if !terminalView.isHidden {
            terminalView.ensureStarted(in: folderURL)
            terminalView.focusTerminal()
        }
    }

    @objc func openFileDialog() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                openFile(url)
            }
        }
    }

    @objc func openFolderDialog() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let urls = panel.urls
            if hasOpenFolder || hasOpenOrModifiedContent {
                onOpenFoldersInNewWindows?(urls)
            } else {
                openFolder(urls[0])
                if urls.count > 1 {
                    onOpenFoldersInNewWindows?(Array(urls.dropFirst()))
                }
            }
        }
    }

    func toggleSidebar() {
        fileTree.containerView.isHidden.toggle()
        if !fileTree.containerView.isHidden {
            positionSidebar()
        } else {
            splitView.adjustSubviews()
            splitView.needsLayout = true
            splitView.layoutSubtreeIfNeeded()
            splitView.needsDisplay = true
        }
    }

    @objc private func sidebarSideButtonClicked() {
        toggleSidebarSide()
    }

    func toggleSidebarSide() {
        isSidebarOnRight.toggle()
        updateStatusBarButtons()
        splitView.removeArrangedSubview(fileTree.containerView)
        splitView.removeArrangedSubview(rightSplitView)
        if isSidebarOnRight {
            splitView.addArrangedSubview(rightSplitView)
            splitView.addArrangedSubview(fileTree.containerView)
        } else {
            splitView.addArrangedSubview(fileTree.containerView)
            splitView.addArrangedSubview(rightSplitView)
        }
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        if !fileTree.containerView.isHidden {
            positionSidebar()
        } else {
            splitView.adjustSubviews()
        }
    }

    private func positionSidebar() {
        splitView.adjustSubviews()
        if isSidebarOnRight {
            let pos = max(240, splitView.bounds.width - 220)
            splitView.setPosition(pos, ofDividerAt: 0)
        } else {
            splitView.setPosition(220, ofDividerAt: 0)
        }
    }

    @objc private func previewButtonClicked() {
        toggleMarkdownPreview()
    }

    func toggleMarkdownPreview() {
        if markdownPreviewView.isHidden {
            guard canShowPreview else { return }
            markdownPreviewView.isHidden = false
            refreshEditorPreviewSplitLayout()
            let total = editorPreviewSplitView.bounds.width
            if total > 0 {
                editorPreviewSplitView.setPosition(floor(total * 0.5), ofDividerAt: 0)
            }
            editorPreviewSplitView.layoutSubtreeIfNeeded()
            updatePreview(resetScroll: true)
        } else {
            closeMarkdownPreview()
        }
        updatePreviewButtonAppearance()
    }

    private func closeMarkdownPreview() {
        previewUpdateWorkItem?.cancel()
        guard !markdownPreviewView.isHidden else { return }
        markdownPreviewView.isHidden = true
        refreshEditorPreviewSplitLayout()
        if isWordWrapEnabled, let tc = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: tc)
        }
        lineNumberView.refresh()
    }

    private func refreshEditorPreviewSplitLayout() {
        editorPreviewSplitView.adjustSubviews()
        editorPreviewSplitView.needsLayout = true
        editorPreviewSplitView.layoutSubtreeIfNeeded()
        editorPreviewSplitView.needsDisplay = true
        if !markdownPreviewView.isHidden {
            markdownPreviewView.needsLayout = true
            markdownPreviewView.layoutSubtreeIfNeeded()
        }
    }

    private func updatePreviewButtonAppearance() {
        updateStatusBarButtons()
    }

    private func updatePreview(resetScroll: Bool = false) {
        guard !markdownPreviewView.isHidden, hasPreviewableFileOpen else { return }
        let baseURL = currentFileURL?.deletingLastPathComponent()
        if hasMermaidFileOpen {
            markdownPreviewView.update(
                mermaid: textView.string,
                baseURL: baseURL,
                resetScroll: resetScroll
            )
        } else {
            markdownPreviewView.update(
                markdown: textView.string,
                baseURL: baseURL,
                resetScroll: resetScroll
            )
        }
    }

    private func schedulePreviewUpdate() {
        guard !markdownPreviewView.isHidden, hasPreviewableFileOpen else { return }
        previewUpdateWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.updatePreview(resetScroll: false)
        }
        previewUpdateWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    @objc private func editorButtonClicked() {
        toggleEditor()
    }

    private func ensureEditorVisible() {
        enterWorkspaceIfNeeded()
        let wasHidden = editorPreviewSplitView.isHidden
        if wasHidden {
            editorPreviewSplitView.isHidden = false
        }
        if let rightPane = editorPreviewSplitView.arrangedSubviews.first, rightPane.isHidden {
            rightPane.isHidden = false
        }
        let isCollapsed = rightSplitView.isSubviewCollapsed(editorPreviewSplitView)
            || editorPreviewSplitView.bounds.width < 40
            || editorPreviewSplitView.bounds.height < 40
        if wasHidden || isCollapsed {
            redistributeRightSplit()
        } else {
            refreshEditorPreviewSplitLayout()
        }
    }

    func toggleEditor() {
        if !recentProjectsView.isHidden {
            ensureEditorVisible()
            window?.makeFirstResponder(textView)
            saveCurrentFolderSessionState()
            updateChrome()
            return
        }
        editorPreviewSplitView.isHidden.toggle()
        if editorPreviewSplitView.isHidden {
            if terminalView.isHidden && extraTerminals.isEmpty && webViewPanes.isEmpty {
                terminalView.isHidden = false
                let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
                terminalView.ensureStarted(in: dir)
            }
            redistributeRightSplit()
            if !terminalView.isHidden {
                terminalView.focusTerminal()
            } else if let firstExtra = extraTerminals.first(where: { !$0.isHidden }) {
                firstExtra.focusTerminal()
            }
        } else {
            if let rightPane = editorPreviewSplitView.arrangedSubviews.first, rightPane.isHidden {
                rightPane.isHidden = false
            }
            redistributeRightSplit()
            window?.makeFirstResponder(textView)
        }
        saveCurrentFolderSessionState()
        updateChrome()
    }

    @objc private func terminalButtonClicked() {
        toggleTerminal()
    }

    @objc private func terminalDockButtonClicked() {
        toggleTerminalDock()
    }

    func toggleTerminal() {
        let wasWelcome = !recentProjectsView.isHidden
        if wasWelcome {
            recentProjectsView.isHidden = true
            terminalView.isHidden = false
            redistributeRightSplit()
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
            terminalView.focusTerminal()
            updateChrome()
            return
        }
        terminalView.isHidden.toggle()
        if !terminalView.isHidden {
            redistributeRightSplit()
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
            terminalView.focusTerminal()
            updateChrome()
        } else {
            if editorPreviewSplitView.isHidden && extraTerminals.isEmpty && webViewPanes.isEmpty {
                editorPreviewSplitView.isHidden = false
                saveCurrentFolderSessionState()
            }
            redistributeRightSplit()
            updateChrome()
            if !editorPreviewSplitView.isHidden {
                window?.makeFirstResponder(textView)
            }
        }
    }

    func openTerminal(in directory: URL) {
        if !recentProjectsView.isHidden {
            recentProjectsView.isHidden = true
            terminalView.isHidden = false
            redistributeRightSplit()
        } else if terminalView.isHidden {
            terminalView.isHidden = false
            redistributeRightSplit()
        }
        terminalView.openSession(in: directory)
        terminalView.focusTerminal()
    }

    func triggerVoiceDictate() {
        if terminalView.isHidden {
            toggleTerminal()
        } else {
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
            terminalView.focusTerminal()
        }
        terminalView.triggerMicShortcut()
    }

    func toggleTerminalDock() {
        let next: TerminalDockPosition
        switch terminalDockPosition {
        case .bottom: next = .right
        case .right: next = .left
        case .left: next = .top
        case .top: next = .bottom
        }
        applyTerminalDock(next)
    }

    func addSplitTerminalPane(after sourcePane: TerminalView? = nil) {
        if !recentProjectsView.isHidden {
            recentProjectsView.isHidden = true
        }
        let pane = TerminalView()
        pane.onClose = { [weak self, weak pane] in
            guard let self = self, let pane = pane else { return }
            pane.stopAllSessions()
            self.rightSplitView.removeArrangedSubview(pane)
            pane.removeFromSuperview()
            self.extraTerminals.removeAll { $0 === pane }
            if self.editorPreviewSplitView.isHidden && self.terminalView.isHidden && self.extraTerminals.isEmpty && self.webViewPanes.isEmpty {
                self.editorPreviewSplitView.isHidden = false
                self.saveCurrentFolderSessionState()
            }
            self.redistributeRightSplit()
            self.updateChrome()
        }
        pane.onSplitPane = { [weak self, weak pane] in
            self?.addSplitTerminalPane(after: pane)
        }
        pane.onDragMoved = { [weak self, weak pane] event in
            guard let self = self, let pane = pane else { return }
            self.updateDropPreview(for: event, pane: pane)
        }
        pane.onDragEnded = { [weak self] _ in
            self?.commitDropPreview()
        }
        extraTerminals.append(pane)
        if let sourcePane = sourcePane,
           let idx = rightSplitView.arrangedSubviews.firstIndex(where: { $0 === sourcePane }) {
            rightSplitView.insertArrangedSubview(pane, at: idx + 1)
            rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: idx + 1)
        } else {
            rightSplitView.addArrangedSubview(pane)
            rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: rightSplitView.arrangedSubviews.count - 1)
        }
        let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
        pane.ensureStarted(in: dir)
        redistributeRightSplit()
        pane.focusTerminal()
    }

    @objc private func webViewButtonClicked() {
        if webViewPanes.isEmpty {
            addWebViewPane()
        } else {
            closeAllWebViewPanes()
        }
    }

    func addWebViewPane(urlString: String? = nil, after sourcePane: WebViewPane? = nil) {
        if !recentProjectsView.isHidden {
            recentProjectsView.isHidden = true
        }
        let pane = WebViewPane()
        pane.onClose = { [weak self, weak pane] in
            guard let self = self, let pane = pane else { return }
            pane.cleanup()
            self.rightSplitView.removeArrangedSubview(pane)
            pane.removeFromSuperview()
            self.webViewPanes.removeAll { $0 === pane }
            if self.editorPreviewSplitView.isHidden && self.terminalView.isHidden && self.extraTerminals.isEmpty && self.webViewPanes.isEmpty {
                self.editorPreviewSplitView.isHidden = false
                self.saveCurrentFolderSessionState()
            }
            self.redistributeRightSplit()
            self.updateChrome()
        }
        pane.onSplitPane = { [weak self, weak pane] in
            self?.addWebViewPane(after: pane)
        }
        pane.onDragMoved = { [weak self, weak pane] event in
            guard let self = self, let pane = pane else { return }
            self.updateDropPreview(for: event, pane: pane)
        }
        pane.onDragEnded = { [weak self] _ in
            self?.commitDropPreview()
        }
        webViewPanes.append(pane)
        if let sourcePane = sourcePane,
           let idx = rightSplitView.arrangedSubviews.firstIndex(where: { $0 === sourcePane }) {
            rightSplitView.insertArrangedSubview(pane, at: idx + 1)
            rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: idx + 1)
        } else {
            rightSplitView.addArrangedSubview(pane)
            rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: rightSplitView.arrangedSubviews.count - 1)
        }
        redistributeRightSplit()
        updateChrome()
        if let urlString = urlString {
            pane.loadURLString(urlString)
            pane.focusWebView()
        } else {
            pane.focusURLBar()
        }
    }

    private func closeAllWebViewPanes() {
        for pane in webViewPanes {
            pane.cleanup()
            rightSplitView.removeArrangedSubview(pane)
            pane.removeFromSuperview()
        }
        webViewPanes.removeAll()
        if editorPreviewSplitView.isHidden && terminalView.isHidden && extraTerminals.isEmpty {
            editorPreviewSplitView.isHidden = false
            saveCurrentFolderSessionState()
        }
        redistributeRightSplit()
        updateChrome()
    }

    private func redistributeRightSplit() {
        rightSplitView.layoutSubtreeIfNeeded()
        let arranged = rightSplitView.arrangedSubviews
        let visible = arranged.filter { !$0.isHidden }
        let visibleCount = visible.count
        guard visibleCount > 0 else {
            refreshRightSplitLayout()
            return
        }
        if visibleCount == 1 {
            if let onlyView = visible.first, rightSplitView.bounds.width > 0, rightSplitView.bounds.height > 0 {
                if rightSplitView.isSubviewCollapsed(onlyView) || onlyView.frame.width < 10 || onlyView.frame.height < 10 {
                    onlyView.frame = rightSplitView.bounds
                }
            }
            refreshRightSplitLayout()
            return
        }
        let total = rightSplitView.isVertical ? rightSplitView.bounds.width : rightSplitView.bounds.height
        guard total > 0 else {
            refreshRightSplitLayout()
            return
        }
        let dividerGap = rightSplitView.dividerThickness
        let available = max(0, total - dividerGap * CGFloat(visibleCount - 1))
        let step = floor(available / CGFloat(visibleCount))
        var visibleSoFar = 0
        for i in 0..<(arranged.count - 1) {
            if !arranged[i].isHidden {
                visibleSoFar += 1
            }
            let pos = visibleSoFar == 0
                ? 0
                : step * CGFloat(visibleSoFar) + dividerGap * CGFloat(visibleSoFar - 1)
            rightSplitView.setPosition(pos, ofDividerAt: i)
        }
        rightSplitView.layoutSubtreeIfNeeded()
        rightSplitView.needsDisplay = true
        refreshEditorPreviewSplitLayout()
    }

    private func applyTerminalDock(_ position: TerminalDockPosition) {
        terminalDockPosition = position
        let isVertical = (position == .left || position == .right)
        rightSplitView.isVertical = isVertical

        let terminalFirst = (position == .left || position == .top)
        let allTerms: [NSView] = [terminalView] + extraTerminals
        let ordered: [NSView] = terminalFirst
            ? (allTerms + [editorPreviewSplitView] + webViewPanes)
            : ([editorPreviewSplitView] + allTerms + webViewPanes)

        for v in rightSplitView.arrangedSubviews {
            rightSplitView.removeArrangedSubview(v)
        }
        for (idx, v) in ordered.enumerated() {
            rightSplitView.addArrangedSubview(v)
            rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: idx)
        }

        updateStatusBarButtons()

        if !terminalView.isHidden || !extraTerminals.isEmpty || !webViewPanes.isEmpty {
            redistributeRightSplit()
            if !terminalView.isHidden {
                terminalView.focusTerminal()
            }
        } else {
            refreshRightSplitLayout()
        }
    }

    private func refreshRightSplitLayout() {
        rightSplitView.adjustSubviews()
        rightSplitView.needsLayout = true
        rightSplitView.layoutSubtreeIfNeeded()
        rightSplitView.needsDisplay = true
        refreshEditorPreviewSplitLayout()
    }

    private func positionTerminalHalf() {
        redistributeRightSplit()
    }

    private func updateDropPreview(for event: NSEvent, pane: NSView) {
        guard let root = window?.contentView else { return }
        let ptInRight = rightSplitView.convert(event.locationInWindow, from: nil)
        let b = rightSplitView.bounds
        guard b.width > 0 && b.height > 0 else { return }

        // rightSplitView is flipped (y = 0 is TOP, y = b.height is BOTTOM)
        let nx = max(0, min(1, ptInRight.x / b.width))
        let ny = max(0, min(1, ptInRight.y / b.height))

        let distLeft = nx
        let distRight = 1 - nx
        let distTop = ny
        let distBottom = 1 - ny
        let minDist = min(distLeft, distRight, distTop, distBottom)

        let hoveredRegion: TerminalDockPosition
        if minDist == distLeft { hoveredRegion = .left }
        else if minDist == distRight { hoveredRegion = .right }
        else if minDist == distTop { hoveredRegion = .top }
        else { hoveredRegion = .bottom }

        let previewRectInRight: NSRect
        switch hoveredRegion {
        case .left:   previewRectInRight = NSRect(x: 0, y: 0, width: b.width * 0.5, height: b.height)
        case .right:  previewRectInRight = NSRect(x: b.width * 0.5, y: 0, width: b.width * 0.5, height: b.height)
        case .top:    previewRectInRight = NSRect(x: 0, y: 0, width: b.width, height: b.height * 0.5)
        case .bottom: previewRectInRight = NSRect(x: 0, y: b.height * 0.5, width: b.width, height: b.height * 0.5)
        }

        draggedPane = pane
        pendingHoveredRegion = hoveredRegion
        dropPreviewView.frame = root.convert(previewRectInRight, from: rightSplitView)
        dropPreviewView.isHidden = false
    }

    private func commitDropPreview() {
        dropPreviewView.isHidden = true
        guard let region = pendingHoveredRegion, let pane = draggedPane else {
            pendingHoveredRegion = nil
            draggedPane = nil
            return
        }
        pendingHoveredRegion = nil
        draggedPane = nil

        if terminalView.isHidden && pane === terminalView {
            terminalView.isHidden = false
            let dir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
            terminalView.ensureStarted(in: dir)
        }

        let isVertical = (region == .left || region == .right)
        rightSplitView.isVertical = isVertical

        var arranged = rightSplitView.arrangedSubviews
        arranged.removeAll { $0 === pane }
        if region == .left || region == .top {
            arranged.insert(pane, at: 0)
        } else {
            arranged.append(pane)
        }

        for v in rightSplitView.arrangedSubviews {
            rightSplitView.removeArrangedSubview(v)
        }
        for (idx, v) in arranged.enumerated() {
            rightSplitView.addArrangedSubview(v)
            rightSplitView.setHoldingPriority(.defaultLow, forSubviewAt: idx)
        }

        // Keep terminalDockPosition label synced when primary terminal moves
        if pane === terminalView {
            terminalDockPosition = region
        } else if pane === editorPreviewSplitView {
            switch region {
            case .left: terminalDockPosition = .right
            case .right: terminalDockPosition = .left
            case .top: terminalDockPosition = .bottom
            case .bottom: terminalDockPosition = .top
            }
        }
        updateStatusBarButtons()

        redistributeRightSplit()
    }

    @objc private func wordWrapButtonClicked() {
        toggleWordWrap()
    }

    @objc private func hideBottomBarButtonClicked() {
        toggleBottomBar()
    }

    @objc private func settingsButtonClicked() {
        SettingsWindowController.shared.showSettings()
    }

    func toggleBottomBar() {
        isBottomBarHidden.toggle()
        applyBottomBarVisibility()
    }

    private func applyBottomBarVisibility() {
        let hidden = isBottomBarHidden
        statusBar.isHidden = hidden
        statusBarHeightConstraint.constant = hidden ? 0 : 28
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func applyLineNumbersVisibility() {
        let visible = EditorSettingsStore.shared.isLineNumbersVisible
        lineNumberView.isHidden = !visible
        lineNumberWidthConstraint?.constant = visible ? lineNumberView.ruleThickness : 0
        window?.contentView?.layoutSubtreeIfNeeded()
        if visible {
            lineNumberView.refresh()
        }
    }

    private func applySettingsChanges() {
        applyWordWrap()
        applyBottomBarVisibility()
        applyLineNumbersVisibility()
        applyFontSize(EditorSettingsStore.shared.editorFontSize, persist: false)
        textView.needsDisplay = true
        if isAutoSaveEnabled {
            performAutoSave()
        } else {
            autoSaveWorkItem?.cancel()
        }
    }

    func toggleWordWrap() {
        EditorSettingsStore.shared.isWordWrapEnabled.toggle()
        applyWordWrap()
    }

    private func applyWordWrap() {
        updateStatusBarButtons()

        if isWordWrapEnabled {
            let contentWidth = editorScrollView.contentSize.width
            textView.isHorizontallyResizable = false
            textView.textContainer?.widthTracksTextView = true
            if contentWidth > 0 {
                let targetWidth = max(200, contentWidth)
                textView.textContainer?.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
                textView.frame.size.width = contentWidth
            }
            editorScrollView.hasHorizontalScroller = false
        } else {
            textView.isHorizontallyResizable = true
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            editorScrollView.hasHorizontalScroller = true
        }
        if let tc = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: tc)
        }
        lineNumberView.refresh()
    }

    // MARK: - NSSplitViewDelegate
    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        if splitView === self.editorPreviewSplitView {
            return markdownPreviewView.isHidden
        }
        if splitView === self.splitView {
            return fileTree.containerView.isHidden
        }
        let arranged = splitView.arrangedSubviews
        guard dividerIndex >= 0 && dividerIndex < arranged.count - 1 else { return true }
        let hasVisibleBefore = arranged[0...dividerIndex].contains { !$0.isHidden }
        let hasVisibleAfter = arranged[(dividerIndex + 1)...].contains { !$0.isHidden }
        if !hasVisibleBefore || !hasVisibleAfter {
            return true
        }
        if arranged[dividerIndex].isHidden {
            return true
        }
        return false
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === self.splitView {
            return isSidebarOnRight ? 240 : 140
        }
        if splitView === self.editorPreviewSplitView {
            return min(200, max(120, floor(splitView.bounds.width * 0.35)))
        }
        let arranged = rightSplitView.arrangedSubviews
        guard dividerIndex >= 0 && dividerIndex < arranged.count - 1 else { return proposedMinimumPosition }
        let visibleBefore = arranged[0...dividerIndex].filter { !$0.isHidden }.count
        if visibleBefore == 0 {
            return 0
        }
        let total = rightSplitView.isVertical ? rightSplitView.bounds.width : rightSplitView.bounds.height
        let visibleTotal = max(2, arranged.filter { !$0.isHidden }.count)
        let baseMin: CGFloat = rightSplitView.isVertical ? 200 : 100
        let effectiveMin = total > 0 ? min(baseMin, floor((total / CGFloat(visibleTotal)) * 0.8)) : baseMin
        return effectiveMin * CGFloat(visibleBefore)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === self.splitView {
            return isSidebarOnRight
                ? max(240, splitView.bounds.width - 140)
                : max(160, splitView.bounds.width - 240)
        }
        if splitView === self.editorPreviewSplitView {
            let total = splitView.bounds.width
            let minPane = min(200, max(120, floor(total * 0.35)))
            return max(minPane, total - minPane)
        }
        let arranged = rightSplitView.arrangedSubviews
        let total = rightSplitView.isVertical ? rightSplitView.bounds.width : rightSplitView.bounds.height
        guard dividerIndex >= 0 && dividerIndex < arranged.count - 1 else { return total }
        let visibleAfter = arranged[(dividerIndex + 1)...].filter { !$0.isHidden }.count
        if visibleAfter == 0 {
            return total
        }
        let visibleTotal = max(2, arranged.filter { !$0.isHidden }.count)
        let baseMin: CGFloat = rightSplitView.isVertical ? 200 : 100
        let effectiveMin = total > 0 ? min(baseMin, floor((total / CGFloat(visibleTotal)) * 0.8)) : baseMin
        let minCoord = self.splitView(splitView, constrainMinCoordinate: 0, ofSubviewAt: dividerIndex)
        return max(minCoord, total - effectiveMin * CGFloat(visibleAfter))
    }

    private enum FocusedArea {
        case terminal(TerminalView)
        case webView(WebViewPane)
        case sidebar
        case editor
    }

    private func focusedArea() -> FocusedArea {
        if let responderView = window?.firstResponder as? NSView {
            for term in [terminalView] + extraTerminals {
                if !term.isHidden, responderView.isDescendant(of: term) {
                    return .terminal(term)
                }
            }
            for pane in webViewPanes {
                if !pane.isHidden, responderView.isDescendant(of: pane) {
                    return .webView(pane)
                }
            }
            if !fileTree.containerView.isHidden, responderView.isDescendant(of: fileTree.containerView) {
                return .sidebar
            }
        }
        return .editor
    }

    func zoomIn() {
        switch focusedArea() {
        case .terminal(let term):
            term.zoomIn()
        case .webView(let pane):
            pane.zoomIn()
        case .sidebar:
            fileTree.zoomIn()
        case .editor:
            setFontSize(fontSize + 1)
        }
    }

    func zoomOut() {
        switch focusedArea() {
        case .terminal(let term):
            term.zoomOut()
        case .webView(let pane):
            pane.zoomOut()
        case .sidebar:
            fileTree.zoomOut()
        case .editor:
            setFontSize(fontSize - 1)
        }
    }

    func resetZoom() {
        switch focusedArea() {
        case .terminal(let term):
            term.resetZoom()
        case .webView(let pane):
            pane.resetZoom()
        case .sidebar:
            fileTree.resetZoom()
        case .editor:
            setFontSize(Self.defaultEditorFontSize)
        }
    }

    private func setFontSize(_ newSize: CGFloat) {
        applyFontSize(newSize, persist: true)
    }

    private func applyFontSize(_ newSize: CGFloat, persist: Bool) {
        let clamped = min(36, max(9, newSize))
        guard clamped != fontSize else { return }
        fontSize = clamped
        if persist {
            EditorSettingsStore.shared.editorFontSize = clamped
        }
        let font = editorFont
        textView.font = font
        applyHighlighting(resetFullBaseAttributes: true)
        lineNumberView.refresh()
    }

    func saveFile() {
        guard let url = currentFileURL else {
            saveFileAs()
            return
        }
        do {
            let content = formattedTextBeforeSaving()
            try content.write(to: url, atomically: true, encoding: .utf8)
            isDirty = false
            updateChrome()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func saveFileAs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = currentFileURL?.lastPathComponent ?? "untitled.txt"
        if panel.runModal() == .OK, let url = panel.url {
            currentFileURL = url
            currentLanguage = CodeLanguage.detect(from: url)
            saveFile()
            applyHighlighting(resetFullBaseAttributes: true)
        }
    }

    // MARK: - Syntax Highlighting & Status
    func textDidChange(_ notification: Notification) {
        isDirty = true
        highlightedLargeFileRange = nil
        updateChrome()
        scheduleHighlighting()
        schedulePreviewUpdate()
        scheduleAutoSave()
        if !findBar.isHidden {
            performSearch(query: findBar.findField.stringValue, caseSensitive: findBar.isCaseSensitive)
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        updateCursorPosition()
    }

    private func scheduleHighlighting(delay: TimeInterval = 0.05) {
        highlightWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.applyHighlighting() }
        highlightWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    @objc private func editorDidScroll(_ notification: Notification) {
        guard let storage = textView.textStorage, storage.length > 100_000,
              let lm = textView.layoutManager,
              let tc = textView.textContainer else { return }
        let visibleRect = editorScrollView.contentView.bounds
        let glyphRange = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        if let covered = highlightedLargeFileRange,
           charRange.location >= covered.location,
           NSMaxRange(charRange) <= NSMaxRange(covered) {
            return
        }
        scrollHighlightWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.applyHighlighting() }
        scrollHighlightWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: item)
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        guard let title = sender.selectedItem?.title,
              let lang = CodeLanguage(rawValue: title) else { return }
        currentLanguage = lang
        applyHighlighting(resetFullBaseAttributes: true)
        updateChrome()
        if hasPreviewableFileOpen && !markdownPreviewView.isHidden {
            updatePreview(resetScroll: true)
        }
    }

    private func applyHighlighting(resetFullBaseAttributes: Bool = false) {
        guard let storage = textView.textStorage else { return }
        let length = storage.length
        guard length > 0 else {
            highlightedLargeFileRange = nil
            return
        }
        if length > 100_000,
           let lm = textView.layoutManager,
           let tc = textView.textContainer {
            if resetFullBaseAttributes {
                storage.beginEditing()
                storage.setAttributes([
                    .foregroundColor: Theme.text,
                    .font: editorFont
                ], range: NSRange(location: 0, length: length))
                storage.endEditing()
            }
            let visibleRect = editorScrollView.contentView.bounds
            let glyphRange = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
            let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let start = max(0, charRange.location - 4000)
            let end = min(length, NSMaxRange(charRange) + 4000)
            let highlightRange = NSRange(location: start, length: end - start)
            SyntaxHighlighter.highlight(
                textStorage: storage,
                language: currentLanguage,
                font: editorFont,
                range: highlightRange
            )
            highlightedLargeFileRange = highlightRange
        } else {
            highlightedLargeFileRange = nil
            SyntaxHighlighter.highlight(textStorage: storage, language: currentLanguage, font: editorFont)
        }
    }

    @objc private func openInBrowserButtonClicked() {
        guard let url = currentFileURL else { return }
        switch ProjectBrowserTargetStore.shared.target(for: currentFolderURL) {
        case .external:
            NSWorkspace.shared.open(url)
        case .internalWebView:
            if let existingPane = webViewPanes.last {
                existingPane.loadURLString(url.absoluteString)
                existingPane.focusWebView()
            } else {
                addWebViewPane(urlString: url.absoluteString)
            }
        }
    }

    @objc private func htmlBrowserTargetButtonClicked() {
        let current = ProjectBrowserTargetStore.shared.target(for: currentFolderURL)
        let next: HTMLBrowserTarget = (current == .external) ? .internalWebView : .external
        ProjectBrowserTargetStore.shared.setTarget(next, for: currentFolderURL)
        updateHTMLBrowserTargetAppearance()
    }

    private func updateHTMLBrowserTargetAppearance() {
        let target = ProjectBrowserTargetStore.shared.target(for: currentFolderURL)
        let isInternal = (target == .internalWebView)
        let symbolName = isInternal ? "macwindow" : "safari"
        let symConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        htmlBrowserTargetBtn.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "HTML Browser Target")?.withSymbolConfiguration(symConfig)
        htmlBrowserTargetBtn.contentTintColor = isInternal ? NSColor.controlAccentColor : NSColor(white: 0.68, alpha: 1.0)
        htmlBrowserTargetBtn.layer?.backgroundColor = isInternal ? NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor : NSColor.clear.cgColor
        htmlBrowserTargetBtn.toolTip = isInternal
            ? "HTML opens in In-App WebView (Click to switch to Default Browser)"
            : "HTML opens in Default Browser (Click to switch to In-App WebView)"
        openInBrowserBtn.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Open in Browser")?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        openInBrowserBtn.toolTip = isInternal ? "Open in In-App WebView" : "Open in Default Browser"
    }

    private func updateChrome() {
        let name = currentFileURL?.lastPathComponent ?? currentFolderURL?.lastPathComponent ?? "Untitled"
        let dot = isDirty ? " ●" : ""
        window?.title = "\(name)\(dot) — SubLite"
        pathLabel.stringValue = name + dot
        pathLabel.toolTip = currentFileURL?.path ?? currentFolderURL?.path
        langPopup.selectItem(withTitle: currentLanguage.rawValue)
        let ext = currentFileURL?.pathExtension.lowercased()
        let isHTMLFile = (ext == "html" || ext == "htm")
        let showHTMLBrowserControls = isHTMLFile && currentFileURL != nil
        openInBrowserBtn.isHidden = !showHTMLBrowserControls
        htmlBrowserTargetBtn.isHidden = !showHTMLBrowserControls
        if showHTMLBrowserControls {
            updateHTMLBrowserTargetAppearance()
        }

        if !hasPreviewableFileOpen && !markdownPreviewView.isHidden {
            closeMarkdownPreview()
        }
        let showPreviewBtn = canShowPreview
        previewBtn.isHidden = !showPreviewBtn
        pathLabelTrailingToPreviewConstraint.isActive = showPreviewBtn
        pathLabelTrailingToSidebarConstraint.isActive = !showPreviewBtn
        updatePreviewButtonAppearance()

        updateTopOpenButtons()
        updateCursorPosition()
        updateGitBranch()
        updateStatusBarButtons()
    }

    private func setStatusIconButton(
        _ button: NSButton,
        symbolName: String,
        active: Bool,
        toolTip: String
    ) {
        let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: active ? .semibold : .medium)
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(config)
        button.toolTip = toolTip
        button.contentTintColor = active
            ? NSColor(hex: 0x61AFEF)
            : NSColor(white: 0.68, alpha: 1.0)
        button.layer?.backgroundColor = active
            ? NSColor(hex: 0x61AFEF, alpha: 0.14).cgColor
            : NSColor.clear.cgColor
    }

    private func updateStatusBarButtons() {
        let isPreviewOpen = !markdownPreviewView.isHidden
        setStatusIconButton(
            previewBtn,
            symbolName: isPreviewOpen ? "eye.fill" : "eye",
            active: isPreviewOpen,
            toolTip: isPreviewOpen ? "Hide Preview" : "Show Preview"
        )

        setStatusIconButton(
            sidebarSideBtn,
            symbolName: isSidebarOnRight ? "sidebar.right" : "sidebar.left",
            active: false,
            toolTip: isSidebarOnRight ? "Sidebar: Right (Click to move Left)" : "Sidebar: Left (Click to move Right)"
        )

        setStatusIconButton(
            wrapBtn,
            symbolName: "arrow.turn.down.left",
            active: isWordWrapEnabled,
            toolTip: isWordWrapEnabled ? "Word Wrap: On" : "Word Wrap: Off"
        )

        let isEditorOpen = recentProjectsView.isHidden && !editorPreviewSplitView.isHidden
        setStatusIconButton(
            editorBtn,
            symbolName: "chevron.left.forwardslash.chevron.right",
            active: isEditorOpen,
            toolTip: isEditorOpen ? "Hide Editor" : "Show Editor"
        )

        let isWebViewOpen = !webViewPanes.isEmpty
        setStatusIconButton(
            webViewBtn,
            symbolName: "globe",
            active: isWebViewOpen,
            toolTip: "Toggle WebView (Right-click to launch another)"
        )

        let isTerminalOpen = recentProjectsView.isHidden && (!terminalView.isHidden || !extraTerminals.isEmpty)
        setStatusIconButton(
            terminalBtn,
            symbolName: "terminal",
            active: isTerminalOpen,
            toolTip: "Toggle Terminal (⌘J)"
        )

        let dockSymbol: String
        switch terminalDockPosition {
        case .bottom: dockSymbol = "rectangle.bottomthird.inset.filled"
        case .right:  dockSymbol = "rectangle.rightthird.inset.filled"
        case .left:   dockSymbol = "rectangle.leftthird.inset.filled"
        case .top:    dockSymbol = "rectangle.topthird.inset.filled"
        }
        setStatusIconButton(
            terminalDockBtn,
            symbolName: dockSymbol,
            active: false,
            toolTip: "Terminal Dock: \(terminalDockPosition.rawValue) (Click to cycle)"
        )
    }

    struct GitRepoInfo: Equatable {
        let gitDirURL: URL
        let branchName: String
        let isDetached: Bool
    }

    static func resolveGitInfo(for directoryURL: URL) -> GitRepoInfo? {
        let fm = FileManager.default
        var dir = directoryURL.standardizedFileURL
        while true {
            let dotGitURL = dir.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: dotGitURL.path, isDirectory: &isDirectory) {
                let gitDir: URL?
                if isDirectory.boolValue {
                    gitDir = dotGitURL
                } else if let content = try? String(contentsOf: dotGitURL, encoding: .utf8) {
                    let line = content
                        .components(separatedBy: .newlines)
                        .first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("gitdir:") }
                    if let rawPath = line?.split(separator: ":", maxSplits: 1).last?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !rawPath.isEmpty {
                        if rawPath.hasPrefix("/") {
                            gitDir = URL(fileURLWithPath: rawPath).standardizedFileURL
                        } else {
                            gitDir = dir.appendingPathComponent(rawPath).standardizedFileURL
                        }
                    } else {
                        gitDir = nil
                    }
                } else {
                    gitDir = nil
                }

                if let gitDir = gitDir,
                   let headContent = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) {
                    let trimmed = headContent.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix("ref: ") {
                        let ref = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                        let branch = ref.hasPrefix("refs/heads/")
                            ? String(ref.dropFirst("refs/heads/".count))
                            : (ref as NSString).lastPathComponent
                        if !branch.isEmpty {
                            return GitRepoInfo(gitDirURL: gitDir, branchName: branch, isDetached: false)
                        }
                    } else if !trimmed.isEmpty {
                        let shortSHA = String(trimmed.prefix(7))
                        return GitRepoInfo(gitDirURL: gitDir, branchName: shortSHA, isDetached: true)
                    }
                }
                return nil
            }

            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path {
                return nil
            }
            dir = parent
        }
    }

    private func startWatchingGitDir(_ gitDirURL: URL?) {
        if watchedGitDirURL == gitDirURL, gitDirWatcher != nil {
            return
        }
        stopWatchingGitDir()
        guard let gitDirURL = gitDirURL else { return }

        let fd = open(gitDirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        watchedGitDirURL = gitDirURL

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleGitBranchRefresh()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        gitDirWatcher = source
        source.resume()
    }

    private func stopWatchingGitDir() {
        gitBranchRefreshWorkItem?.cancel()
        gitBranchRefreshWorkItem = nil
        gitDirWatcher?.cancel()
        gitDirWatcher = nil
        watchedGitDirURL = nil
    }

    private func scheduleGitBranchRefresh() {
        gitBranchRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.updateGitBranch()
        }
        gitBranchRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    private func updateGitBranch() {
        let targetDir = currentFolderURL ?? currentFileURL?.deletingLastPathComponent()
        if let targetDir = targetDir, let info = Self.resolveGitInfo(for: targetDir) {
            gitBranchLabel.stringValue = info.branchName
            gitBranchView.toolTip = info.isDetached
                ? "Detached HEAD at \(info.branchName)"
                : "Git Branch: \(info.branchName)"
            gitBranchView.isHidden = false
            startWatchingGitDir(info.gitDirURL)
        } else {
            gitBranchLabel.stringValue = ""
            gitBranchView.toolTip = nil
            gitBranchView.isHidden = true
            stopWatchingGitDir()
        }
    }

    private func updateTopOpenButtons() {
        let noFolder = (currentFolderURL == nil)
        let noFile = (currentFileURL == nil)
        topOpenFolderBtn.isHidden = !noFolder || !openInBrowserBtn.isHidden
        topOpenFileBtn.isHidden = !(noFolder && noFile) || !openInBrowserBtn.isHidden
    }

    private func updateCursorPosition() {
        let sel = textView.selectedRange()
        let pos = lineNumberView.lineAndColumn(for: sel.location)
        cursorLabel.stringValue = "Ln \(pos.line), Col \(pos.column)"
    }

    // MARK: - Find & Replace
    func showFindBar(focusReplace: Bool = false) {
        findBar.isHidden = false
        findBarHeightConstraint.constant = 64
        let selected = (textView.string as NSString).substring(with: textView.selectedRange())
        findBar.focusFind(initialQuery: selected.contains("\n") ? nil : selected)
        if focusReplace { findBar.focusReplace() }
    }

    func hideFindBar() {
        findBar.isHidden = true
        findBarHeightConstraint.constant = 0
        clearSearchHighlights()
        window?.makeFirstResponder(textView)
    }

    private func wireFindBar() {
        findBar.onSearchChanged = { [weak self] q, cs in self?.performSearch(query: q, caseSensitive: cs) }
        findBar.onFindNext = { [weak self] in self?.stepMatch(delta: 1) }
        findBar.onFindPrevious = { [weak self] in self?.stepMatch(delta: -1) }
        findBar.onReplaceOne = { [weak self] replacement in self?.replaceCurrent(with: replacement) }
        findBar.onReplaceAll = { [weak self] q, r, cs in self?.replaceAll(query: q, replacement: r, caseSensitive: cs) }
        findBar.onClose = { [weak self] in self?.hideFindBar() }
    }

    private func clearSearchHighlights() {
        guard let lm = textView.layoutManager else { return }
        let full = NSRange(location: 0, length: (textView.string as NSString).length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        searchMatches = []
        currentMatchIndex = -1
    }

    func performSearch(query: String, caseSensitive: Bool) {
        clearSearchHighlights()
        guard !query.isEmpty, let lm = textView.layoutManager else {
            findBar.updateCount(current: 0, total: 0)
            return
        }

        let nsText = textView.string as NSString
        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var searchRange = NSRange(location: 0, length: nsText.length)

        while searchRange.location < nsText.length {
            let found = nsText.range(of: query, options: options, range: searchRange)
            if found.location == NSNotFound { break }
            searchMatches.append(found)
            lm.addTemporaryAttribute(.backgroundColor, value: Theme.findMatch, forCharacterRange: found)
            searchRange.location = NSMaxRange(found)
            searchRange.length = nsText.length - searchRange.location
        }

        if !searchMatches.isEmpty {
            currentMatchIndex = 0
            highlightActiveMatch()
        } else {
            findBar.updateCount(current: 0, total: 0)
        }
    }

    func stepMatch(delta: Int) {
        guard !searchMatches.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex + delta + searchMatches.count) % searchMatches.count
        highlightActiveMatch()
    }

    private func highlightActiveMatch() {
        guard let lm = textView.layoutManager, currentMatchIndex >= 0, currentMatchIndex < searchMatches.count else { return }
        for r in searchMatches {
            lm.addTemporaryAttribute(.backgroundColor, value: Theme.findMatch, forCharacterRange: r)
        }
        let active = searchMatches[currentMatchIndex]
        lm.addTemporaryAttribute(.backgroundColor, value: Theme.activeMatch, forCharacterRange: active)
        textView.scrollRangeToVisible(active)
        textView.setSelectedRange(active)
        findBar.updateCount(current: currentMatchIndex + 1, total: searchMatches.count)
    }

    func replaceCurrent(with replacement: String) {
        guard currentMatchIndex >= 0, currentMatchIndex < searchMatches.count else { return }
        let range = searchMatches[currentMatchIndex]
        if textView.shouldChangeText(in: range, replacementString: replacement) {
            textView.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            performSearch(query: findBar.findField.stringValue, caseSensitive: findBar.isCaseSensitive)
        }
    }

    func replaceAll(query: String, replacement: String, caseSensitive: Bool) {
        guard !query.isEmpty else { return }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        let updated = textView.string.replacingOccurrences(of: query, with: replacement, options: options)
        let full = NSRange(location: 0, length: (textView.string as NSString).length)
        if textView.shouldChangeText(in: full, replacementString: updated) {
            textView.replaceCharacters(in: full, with: updated)
            textView.didChangeText()
            performSearch(query: query, caseSensitive: caseSensitive)
        }
    }
}
