import XCTest
import AppKit
@testable import Whitespace

final class EditingTests: XCTestCase {
    @MainActor func testMultilineEditing() throws {
        _ = NSApplication.shared
        Fonts.registerBundled()
        let scene = Scene(), controller = CanvasController()
        let frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        var old = Element(type: "text", x: 10, y: 10, width: 400, height: 25)
        old.text = Array(repeating: "line", count: 30).joined(separator: "\n")
        old.fontSize = 20
        XCTAssertEqual(old.boundingRect.height, 750)
        XCTAssertEqual(Scene(elements: [old]).hitTest(CGPoint(x: 25, y: 220), tolerance: 0)?.id, old.id)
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
        first.insertText("hello\nworld\nagain", replacementRange: first.selectedRange())
        XCTAssertEqual(first.string, "hello\nworld\nagain")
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
            editor.insertText("x", replacementRange: editor.selectedRange())
            XCTAssertEqual(editor.string, first.string + "x")
            editor.deleteBackward(nil)
            editor.onCommit?()
        }
    }
}
