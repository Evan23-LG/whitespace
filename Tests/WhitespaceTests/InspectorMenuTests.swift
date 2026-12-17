import AppKit
import XCTest
@testable import Whitespace

final class InspectorMenuTests: XCTestCase {
    @MainActor func testGearMenuCheckmarks() throws {
        _ = NSApplication.shared
        let c = CanvasController()
        let w = InspectorWindow(controller: c)
        let view = w.panel.contentView!
        w.panel.layoutIfNeeded()
        var button: NSPopUpButton?
        func visit(_ v: NSView) {
            if let popup = v as? NSPopUpButton { button = popup }
            v.subviews.forEach { visit($0) }
        }
        visit(view)
        let popup = try XCTUnwrap(button)
        // AppKit tracks a menu in a nested event loop. Read it there and
        // close it before invoking each action and reopening the menu.
        let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(cancelMenu(_:)), userInfo: popup, repeats: true)
        RunLoop.main.add(timer, forMode: .eventTracking)
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        let keys = ["editBoardOpacity", "linkColor", "linkStyle", "stayOnWallpaper", "interfaceLanguage"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        let initial = Localization.shared.language
        defer {
            Localization.shared.language = initial
            for (key, old) in zip(keys, saved) { UserDefaults.standard.set(old, forKey: key) }
        }
        for idx in 0..<5 {
            popup.performClick(nil)
            let sub = try XCTUnwrap(menus.dropFirst(idx).first)
            let current = try XCTUnwrap(sub.items.firstIndex { $0.state == .on })
            let target = (current+1) % sub.items.count
            sub.performActionForItem(at: target)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            popup.performClick(nil)
            let fresh = try XCTUnwrap(menus.dropFirst(idx).first)
            XCTAssertEqual(fresh.items.filter { $0.state == .on }.count, 1)
            XCTAssertEqual(fresh.item(at: target)?.state, .on)
            if idx == 4 {
                XCTAssertEqual(AppLanguage.preferred, AppLanguage.allCases[target])
                XCTAssertEqual(menus.first?.supermenu?.items.first(where: { $0.submenu != nil })?.title,
                               L("White Board Transparency Settings"))
            }
        }
    }
    @MainActor private var menus: [NSMenu] = []
    @MainActor @objc func cancelMenu(_ timer: Timer) {
        guard let button = timer.userInfo as? NSPopUpButton, let menu = button.menu else { return }
        menus = menu.items.compactMap(\.submenu)
        menu.cancelTracking()
    }
}
