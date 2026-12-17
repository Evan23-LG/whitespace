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

final class LanguageTests: XCTestCase {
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

    func testCJKFallback() throws {
        registerTestFont()
        Fonts.registerBundled()
        let font = Fonts.font(family: 1, size: 20)
        XCTAssertEqual(font.familyName, "Excalifont")
        guard Fonts.hasXiaolai else { throw XCTSkip("Optional Xiaolai font unavailable") }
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
        var old = Element(type: "text", x: 10, y: 10, width: 400, height: 750)
        old.text = body
        old.originalText = body
        old.fontSize = 20
        let scene = Scene(elements: [old])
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
}

func registerTestFont() {
    if let path = ProcessInfo.processInfo.environment["WHITESPACE_TEST_XIAOLAI"] {
        CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: path) as CFURL, .process, nil)
    }
}
