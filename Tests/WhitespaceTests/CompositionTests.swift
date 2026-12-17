import AppKit
import XCTest
@testable import Whitespace

final class CompositionTests: XCTestCase {
    @MainActor func testReflowDuringComposition() throws {
        _ = NSApplication.shared
        registerTestFont()
        Fonts.registerBundled()
        let frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        var note = Element(type: "text", x: 10, y: 10, width: 480, height: 175)
        let prefix = "第一段\n拼音输入时在这里会"
        let suffix = "\n\n下面一段文字应该完整显示。这里换行时测试最后一行。"
        note.text = prefix + suffix
        note.originalText = note.text
        note.fontSize = 20
        note.fontFamily = 1
        note.autoResize = false
        let canvas = CanvasView(frame: frame, scene: Scene(elements: [note]), controller: CanvasController())
        window.contentView = canvas
        canvas.isEditing = true
        canvas.editBoardOpacity = 0.85
        canvas.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 30, y: 570),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 2, pressure: 1)!)
        let editor = try XCTUnwrap(window.firstResponder as? TextBoxView)
        let layout = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        editor.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
        func lastLine() -> CGFloat {
            layout.ensureLayout(for: container)
            let index = layout.glyphIndexForCharacter(at: editor.string.utf16.count - 1)
            let rect = layout.lineFragmentRect(forGlyphAt: index, effectiveRange: nil)
            XCTAssertLessThanOrEqual(rect.maxY + editor.textContainerOrigin.y, editor.bounds.height + 0.5)
            return rect.minY
        }
        func inputBaseline() -> CGFloat {
            let glyph = layout.glyphIndexForCharacter(at: prefix.utf16.count - 1)
            return layout.location(forGlyphAt: glyph).y
        }
        let lastY = lastLine()
        let originalBaseline = inputBaseline()
        editor.insertText("c", replacementRange: editor.selectedRange())
        XCTAssertEqual(lastLine(), lastY, accuracy: 0.5)
        editor.deleteBackward(nil)

        for spelling in ["c", "chu", "chu xian", "chu xian wen ti", "chu", "chu xian"] {
            let marked = NSAttributedString(string: spelling, attributes: [
                .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: NSColor.blue])
            editor.setMarkedText(marked, selectedRange: NSRange(location: spelling.utf16.count, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertEqual(inputBaseline(), originalBaseline, accuracy: 0.5, spelling)
            XCTAssertEqual(lastLine(), lastY, accuracy: 0.5, spelling)
        }
        editor.insertText("出现", replacementRange: editor.markedRange())
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(editor.string, prefix + "出现" + suffix)
        XCTAssertEqual(lastLine(), lastY, accuracy: 0.5)
        editor.deleteBackward(nil)
        XCTAssertEqual(editor.string, prefix + "出" + suffix)
        XCTAssertEqual(inputBaseline(), originalBaseline, accuracy: 0.5)
        XCTAssertEqual(lastLine(), lastY, accuracy: 0.5)

        // A genuine soft wrap should grow the editor. Replacing the marked
        // text with a single character should remove those extra lines.
        let longSpelling = String(repeating: "chu xian ", count: 12)
        for _ in 0..<20 {
            editor.setMarkedText(longSpelling, selectedRange: NSRange(location: longSpelling.utf16.count, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertGreaterThan(lastLine(), lastY)
            editor.insertText("现", replacementRange: editor.markedRange())
            XCTAssertEqual(lastLine(), lastY, accuracy: 0.5)
            XCTAssertEqual(editor.string, prefix + "出现" + suffix)
            editor.deleteBackward(nil)
        }
        XCTAssertEqual(lastLine(), lastY, accuracy: 0.5)
    }
}
