import AppKit

final class LineNumberRulerView: NSView {
    private weak var textView: NSTextView?
    private weak var scrollView: NSScrollView?
    let ruleThickness: CGFloat = 46

    private var lineStarts: [Int] = [0]
    private var lineCacheDirty = true

    private let lineAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
        .foregroundColor: Theme.gutterText
    ]

    override var isFlipped: Bool { true }

    init(textView: NSTextView, scrollView: NSScrollView? = nil) {
        self.textView = textView
        self.scrollView = scrollView ?? textView.enclosingScrollView
        super.init(frame: NSRect(x: 0, y: 0, width: 46, height: 0))

        NotificationCenter.default.addObserver(
            self, selector: #selector(textDidChange),
            name: NSText.didChangeNotification, object: textView
        )
        if let clipView = self.scrollView?.contentView {
            clipView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(refresh),
                name: NSView.boundsDidChangeNotification, object: clipView
            )
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    @objc private func textDidChange() {
        invalidateLineCache()
    }

    func invalidateLineCache() {
        lineCacheDirty = true
        needsDisplay = true
    }

    @objc func refresh() {
        needsDisplay = true
    }

    private func ensureLineCache() {
        guard lineCacheDirty, let textView = textView else { return }
        lineCacheDirty = false
        var starts: [Int] = [0]
        var offset = 0
        for unit in textView.string.utf16 {
            offset += 1
            if unit == 0x0A { // '\n'
                starts.append(offset)
            }
        }
        lineStarts = starts
    }

    /// Returns 1-based line and column for a UTF-16 offset in O(log N) with zero allocations.
    func lineAndColumn(for utf16Offset: Int) -> (line: Int, column: Int) {
        ensureLineCache()
        let clamped = max(0, utf16Offset)
        let idx = lineIndex(for: clamped)
        return (idx + 1, clamped - lineStarts[idx] + 1)
    }

    private func lineIndex(for utf16Offset: Int) -> Int {
        var lo = 0
        var hi = lineStarts.count - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            if lineStarts[mid] <= utf16Offset {
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return max(0, hi)
    }

    override func draw(_ rect: NSRect) {
        Theme.gutterBg.setFill()
        rect.fill()

        // Subtle right divider line
        NSColor(white: 1.0, alpha: 0.08).setFill()
        NSRect(x: bounds.width - 1, y: rect.minY, width: 1, height: rect.height).fill()

        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        ensureLineCache()

        let visibleRect = scrollView?.contentView.bounds ?? textView.visibleRect
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        let totalGlyphs = layoutManager.numberOfGlyphs
        let originY = textView.textContainerOrigin.y
        let visibleMinY = visibleRect.minY
        let endChar = NSMaxRange(charRange)

        var lineIdx = lineIndex(for: charRange.location)
        while lineIdx < lineStarts.count {
            let lineStart = lineStarts[lineIdx]
            if lineStart > endChar && lineIdx > 0 { break }

            let glyphIndex = layoutManager.glyphIndexForCharacter(at: lineStart)
            let lineRect: NSRect = glyphIndex < totalGlyphs
                ? layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
                : layoutManager.extraLineFragmentRect

            let yPos = lineRect.minY + originY - visibleMinY + 1
            let label = "\(lineIdx + 1)" as NSString
            let size = label.size(withAttributes: lineAttrs)
            label.draw(at: NSPoint(x: ruleThickness - size.width - 10, y: yPos), withAttributes: lineAttrs)

            if lineStart >= endChar { break }
            lineIdx += 1
        }
    }
}
