import AppKit
import XCTest
@testable import Whitespace

final class InspectorMenuTests: XCTestCase {
    @MainActor func testGearMenuCheckmarks() throws {
        _ = NSApplication.shared
        let c = CanvasController()
        c.setEditOpacity = { Settings.editBoardOpacity = $0 }
        c.setLinkColorAction = { Settings.linkColor = $0 }
        c.setLinkStyleAction = { Settings.linkStyle = $0 }
        c.setStayOnWallpaperAction = { Settings.stayOnWallpaper = $0 }
        let w = InspectorWindow(controller: c)
        let view = w.panel.contentView!
        w.panel.layoutIfNeeded()
        var button: NSPopUpButton?
        func visit(_ v: NSView) {
            if let popup = v as? NSPopUpButton { button = popup }
            v.subviews.forEach { visit($0) }
        }
        func openMenu() throws {
            w.panel.layoutIfNeeded()
            button = nil
            visit(view)
            let popup = try XCTUnwrap(button)
            let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(cancelMenu(_:)), userInfo: popup, repeats: true)
            RunLoop.main.add(timer, forMode: .eventTracking)
            RunLoop.main.add(timer, forMode: .common)
            defer { timer.invalidate() }
            popup.performClick(nil)
        }
        let keys = ["editBoardOpacity", "linkColor", "linkStyle", "stayOnWallpaper"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, old) in zip(keys, saved) { UserDefaults.standard.set(old, forKey: key) }
        }
        for idx in keys.indices {
            try openMenu()
            let sub = try XCTUnwrap(menus.dropFirst(idx).first)
            let current = try XCTUnwrap(sub.items.firstIndex { $0.state == .on })
            let target = (current+1) % sub.items.count
            sub.performActionForItem(at: target)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            try openMenu()
            let fresh = try XCTUnwrap(menus.dropFirst(idx).first)
            XCTAssertEqual(fresh.items.filter { $0.state == .on }.count, 1)
            XCTAssertEqual(fresh.item(at: target)?.state, .on)
        }
    }
    @MainActor private var menus: [NSMenu] = []
    @MainActor @objc func cancelMenu(_ timer: Timer) {
        guard let button = timer.userInfo as? NSPopUpButton, let menu = button.menu else { return }
        menus = menu.items.compactMap(\.submenu)
        menu.cancelTracking()
    }
}
