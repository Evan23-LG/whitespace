import AppKit

/// Multi-line in-place editor for free text elements. Plain Return inserts a
/// newline (so pasted/typed prose can span lines); Escape or ⌘Return commits.
final class TextBoxView: NSTextView {
    var onCommit: (() -> Void)?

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
