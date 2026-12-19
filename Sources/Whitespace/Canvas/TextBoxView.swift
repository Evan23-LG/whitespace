import AppKit

/// Multi-line in-place editor for free text elements. Plain Return inserts a
/// newline (so pasted/typed prose can span lines); Escape or ⌘Return commits.
final class TextBoxView: NSTextView {
    var onCommit: (() -> Void)?

    /// Excalifont and its CJK fallback have different vertical metrics. A
    /// temporary Latin syllable must not move every line below the insertion.
    private var metrics: HandDrawnMetrics?

    func setCanvasFont(family: Int, size: CGFloat, lineHeight: Double) {
        metrics = family == 1 ? HandDrawnMetrics(height: size * lineHeight, baseline: size) : nil
        layoutManager?.delegate = metrics
        font = Fonts.font(family: family, size: size)
    }

    // Marked text can change without a normal text edit. Redraw the visible
    // editor so the previous spelling and underline cannot survive a rewrap.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        setNeedsDisplay(visibleRect)
    }

    override func unmarkText() {
        super.unmarkText()
        setNeedsDisplay(visibleRect)
    }

    override func didChangeText() {
        super.didChangeText()
        setNeedsDisplay(visibleRect)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "\r" {
            onCommit?(); return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, !hasMarkedText() { onCommit?(); return }   // Escape commits
        super.keyDown(with: event)
    }
}

private final class HandDrawnMetrics: NSObject, NSLayoutManagerDelegate {
    let height: CGFloat
    let baselineOffset: CGFloat

    init(height: CGFloat, baseline: CGFloat) {
        self.height = height
        self.baselineOffset = baseline
    }

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldSetLineFragmentRect fragment: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                       baselineOffset baseline: UnsafeMutablePointer<CGFloat>,
                       in container: NSTextContainer, forGlyphRange range: NSRange) -> Bool {
        fragment.pointee.size.height = height
        used.pointee.size.height = height
        baseline.pointee = baselineOffset
        return true
    }
}
