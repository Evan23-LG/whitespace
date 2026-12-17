import XCTest
import AppKit
@testable import Whitespace

private final class DelayedFocusWindow: NSWindow {
    var rejectOnce = false
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if rejectOnce, responder is TextBoxView {
            rejectOnce = false
            return false
        }
        return super.makeFirstResponder(responder)
    }
}

final class EditingTests: XCTestCase {
    func testLanguageResources() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/Translations.json"))
        let strings = try JSONDecoder().decode([String: [String: String]].self, from: data)
        for (key, values) in strings {
            XCTAssertEqual(Localization.text(key, in: .english), key)
            for language in AppLanguage.allCases where language != .english {
                let translated = try XCTUnwrap(values[language.rawValue], key)
                XCTAssertFalse(translated.isEmpty)
                XCTAssertEqual(Localization.text(key, in: language), translated)
                XCTAssertEqual(key.components(separatedBy: "%@").count, translated.components(separatedBy: "%@").count)
            }
        }
    }

    func testCJKFallback() {
        Fonts.registerBundled()
        let font = Fonts.font(family: 1, size: 20)
        XCTAssertEqual(font.familyName, "Excalifont")
        for sample in ["汉", "あ", "한"] {
            let resolved = CTFontCreateForString(font, sample as CFString, CFRange(location: 0, length: 1))
            XCTAssertEqual(CTFontCopyPostScriptName(resolved) as String, "Xiaolai")
        }
    }

    @MainActor func testLongTextAndDelayedFocus() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 600, height: 350)
        let window = DelayedFocusWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        let body = Array(repeating: "中文输入 Whitespace", count: 30).joined(separator: "\n")
        var old = Element(type: "text", x: 10, y: 10, width: 400, height: 25)
        old.text = body
        old.originalText = body
        old.fontSize = 20
        let scene = Scene(elements: [old])
        XCTAssertEqual(scene.hitTest(CGPoint(x: 25, y: 220), tolerance: 0)?.id, old.id)
        XCTAssertEqual(old.boundingRect.height, 750)
        let canvas = CanvasView(frame: frame, scene: scene, controller: CanvasController())
        window.contentView = canvas
        canvas.isEditing = true
        func doubleClick(x: CGFloat) {
            canvas.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: x, y: 325),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 2, pressure: 1)!)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        doubleClick(x: 25)
        let editor = try XCTUnwrap(window.firstResponder as? TextBoxView)
        XCTAssertLessThan(editor.selectedRange().location, 20)
        editor.onCommit?()
        window.rejectOnce = true
        doubleClick(x: 450)
        let blank = try XCTUnwrap(window.firstResponder as? TextBoxView)
        blank.insertText("新", replacementRange: blank.selectedRange())
        XCTAssertEqual(blank.string, "新")
        blank.onCommit?()
    }

    @MainActor func testMultilineEditing() throws {
        _ = NSApplication.shared
        Fonts.registerBundled()
        let scene = Scene(), controller = CanvasController()
        let frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        let canvas = CanvasView(frame: frame, scene: scene, controller: controller)
        window.contentView = canvas
        canvas.isEditing = true
        func edit() throws -> TextBoxView {
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: .init(x: 30, y: 370),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 2, pressure: 1)!
            autoreleasepool { canvas.mouseDown(with: event) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            return try XCTUnwrap(window.firstResponder as? TextBoxView)
        }
        let first = try edit()
        _ = try XCTUnwrap(first.textStorage)
        first.insertText("你好\n日本語\n한글", replacementRange: first.selectedRange())
        XCTAssertEqual(first.string, "你好\n日本語\n한글")
        first.onCommit?()
        let before = try XCTUnwrap(scene.elements.first)
        controller.style.strokeColor = "#e03131"
        controller.applyStyleToSelection?(false)
        let after = try XCTUnwrap(scene.element(before.id))
        XCTAssertEqual(after.height, before.height)
        XCTAssertEqual(after.width, before.width)
        XCTAssertEqual(after.strokeColor, "#e03131")
        let second = try edit()
        // Only the editor should paint text, even on a transparent board.
        canvas.editBoardOpacity = 0
        canvas.boardPattern = "none"
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 500, pixelsHigh: 400,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        canvas.draw(frame)
        NSGraphicsContext.restoreGraphicsState()
        let hasOldInk = (0..<400).contains { y in
            (0..<500).contains { x in
                guard let c = bitmap.colorAt(x: x, y: y) else { return false }
                return c.alphaComponent > 0.5 && c.redComponent > 0.8 && c.greenComponent < 0.3
            }
        }
        XCTAssertFalse(hasOldInk)
        second.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(second.hasMarkedText())
        second.insertText("拼", replacementRange: second.markedRange())
        XCTAssertEqual(second.string, first.string + "拼")
        second.deleteBackward(nil)
        XCTAssertEqual(second.string, first.string)
        // Simulate focus moving to the canvas during a palette action.
        window.makeFirstResponder(canvas)
        controller.style.strokeColor = "#1971c2"
        controller.applyStyleToSelection?(false)
        XCTAssertTrue(window.firstResponder === second)
        second.onCommit?()
        scene.update(id: before.id) { e in
            e.width = 50
            e.autoResize = false
        }
        controller.style.fontSize = 30
        controller.applyStyleToSelection?(true)
        let resized = try XCTUnwrap(scene.element(before.id))
        XCTAssertEqual(resized.width, 50)
        XCTAssertEqual(resized.originalText, first.string)
        XCTAssertGreaterThan(resized.height, 3 * 30 * 1.25)
        for _ in 0..<20 {
            let editor = try edit()
            XCTAssertEqual(canvas.subviews.compactMap { $0 as? TextBoxView }.count, 1)
            editor.insertText("字", replacementRange: editor.selectedRange())
            XCTAssertEqual(editor.string, first.string + "字")
            editor.deleteBackward(nil)
            editor.onCommit?()
        }
    }
}
