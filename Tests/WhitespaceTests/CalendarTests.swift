import AppKit
import XCTest
@testable import Whitespace

final class CalendarTests: XCTestCase {
    @MainActor func testContrast() {
        let store = CalendarStore(inMemory: true)
        var p = CalendarPayload()
        p.theme = .paper
        p.backgroundOpacity = 0.5
        XCTAssertFalse(p.resolvedLightInk(backdropLuminance: 0.05))
        p.backgroundOpacity = 0.35
        XCTAssertTrue(p.resolvedLightInk(backdropLuminance: 0.05))
        for theme in ThemeID.allCases {
            p.theme = theme
            for (opacity, behind, mode, expected) in [
                (0.0, 0.48, "auto", false), (0, 0.12, "auto", true),
                (0.35, 0.85, "auto", false), (1, 0.9, "auto", theme.dark),
                (0, 0.94, "light", true), (0, 0.05, "dark", false)
            ] {
                p.backgroundOpacity = opacity
                p.inkMode = mode
                store.applyBoardPayload(p)
                store.behindLuminance = behind
                XCTAssertEqual(p.resolvedLightInk(backdropLuminance: behind), expected)
                XCTAssertEqual(store.wantsLightInk, expected)
            }
        }
    }

    @MainActor func testBoardRoundTrip() throws {
        var p = CalendarPayload.demo()
        p.theme = .wallPink
        p.backgroundOpacity = 0.35
        p.calendarName = "计划 Planner"
        var e = Element(type: "calendar", x: 0, y: 0, width: 1120, height: 704)
        e.calendarData = p.jsonString()
        let copy = try JSONDecoder().decode(Element.self, from: JSONEncoder().encode(e))
        let restored = try XCTUnwrap(CalendarPayload(json: copy.calendarData))
        XCTAssertEqual(restored.jsonString(), p.jsonString())
        XCTAssertFalse(restored.notes.isEmpty)
        XCTAssertFalse(restored.planner.blocks.isEmpty)
    }

    @MainActor func testPNGWithoutCachedSnapshot() throws {
        _ = NSApplication.shared
        var p = CalendarPayload()
        p.backgroundOpacity = 0
        let e = Element(type: "calendar", x: 0, y: 0, width: 700, height: 440, calendarData: p.jsonString())
        let data = try XCTUnwrap(Export.png([e], scale: 1))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        // The heading needs visible ink on the white export background.
        var darkPixels = 0
        for y in 30..<66 {
            for x in 220..<520 {
                if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   color.greenComponent < 0.7 { darkPixels += 1 }
            }
        }
        XCTAssertGreaterThan(darkPixels, 80)
    }

    @MainActor func testHandwriting() {
        Fonts.registerBundled()
        let font = Fonts.handDrawn(size: 24)
        XCTAssertTrue(font.fontName.contains("Excalifont"), font.fontName)
        let fallback = CTFontCreateForString(font, "白板" as CFString, CFRangeMake(0, 2))
        let name = CTFontCopyPostScriptName(fallback) as String
        XCTAssertTrue(name.contains("Xiaolai"), name)
    }
}

extension CalendarTests {
    @MainActor func testDragPreservesCalendarUntilMouseUp() async throws {
        _ = NSApplication.shared
        let cache = CalendarSnapshotStore.shared
        var payload = CalendarPayload.demo()
        payload.backgroundOpacity = 0
        payload.inkMode = "auto"
        let paper = Element(type: "rectangle", x: 600, y: 0, width: 550, height: 400, backgroundColor: "#000000")
        let e = Element(type: "calendar", x: 0, y: 0, width: 500, height: 314, calendarData: payload.jsonString())
        let scene = Scene(elements: [paper, e])
        let canvas = CanvasView(frame: CGRect(x: 0, y: 0, width: 1200, height: 500),
                                scene: scene, controller: CanvasController())
        canvas.editBoardOpacity = 1
        canvas.isEditing = true
        defer { canvas.isEditing = false; cache.invalidate() }
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            let point = canvas.convert(CGPoint(x: x, y: 150), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        for _ in 0..<100 where cache.image(for: e.id) == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        let original = try XCTUnwrap(cache.image(for: e.id))
        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 250))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 875))
        XCTAssertEqual(scene.element(e.id)?.x, 625)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertTrue(original === cache.image(for: e.id))
        canvas.mouseUp(with: try mouse(.leftMouseUp, x: 875))
        for _ in 0..<100 where original === cache.image(for: e.id) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(cache.image(for: e.id))
        XCTAssertFalse(original === cache.image(for: e.id))
        XCTAssertEqual(scene.element(e.id)?.calendarData, e.calendarData)
    }

    @MainActor func testZoomReusesSnapshot() async throws {
        _ = NSApplication.shared
        let cache = CalendarSnapshotStore.shared
        var payload = CalendarPayload.demo()
        payload.backgroundOpacity = 0.3
        payload.inkMode = "auto"
        let e = Element(type: "calendar", x: 0, y: 0, width: 1120, height: 704,
                        calendarData: payload.jsonString())
        let scene = Scene(elements: [e])
        let canvas = CanvasView(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                scene: scene, controller: CanvasController())
        defer { cache.invalidate() }
        for _ in 0..<100 where cache.image(for: e.id) == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        let original = try XCTUnwrap(cache.image(for: e.id))
        for zoom in [1.25, 1.6, 2.0, 1.0] {
            canvas.cameraState = (.zero, CGFloat(zoom))
            try await Task.sleep(for: .milliseconds(500))
        }
        scene.update(id: e.id) { $0.width *= 2; $0.height *= 2 }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(original === cache.image(for: e.id))

        // Simulate an evicted snapshot. A burst should defer sampling, but
        // the final viewport must still trigger a refresh without a scene edit.
        cache.invalidate()
        for i in 0..<60 {
            canvas.cameraState = (CGPoint(x: i, y: 0), 1 + CGFloat(i) / 60)
        }
        XCTAssertNil(cache.image(for: e.id))
        for _ in 0..<100 where cache.image(for: e.id) == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(cache.image(for: e.id))
    }
}

extension CalendarTests {
    @MainActor func testHolidaySources() throws {
        let original = try XCTUnwrap(CalendarPayload(json: "{}"))
        XCTAssertEqual(original.holidaySource, .original)
        XCTAssertTrue(Holidays.all(in: 2026).contains { $0.name == "THANKSGIVING" })
        for source in HolidaySource.allCases {
            var payload = original
            payload.holidaySource = source
            XCTAssertEqual(CalendarPayload(json: payload.jsonString())?.holidaySource, source)
        }
        XCTAssertEqual(HolidaySubscriptions.subscriptionURL("webcal://example.org/feed")?.scheme, "https")
        XCTAssertNil(HolidaySubscriptions.subscriptionURL("file:///tmp/anything"))
    }

    func testHolidayRepetitionAndExclusions() throws {
        let feed = try HolidayFeed.parse("""
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        DTSTART;VALUE=DATE:20250113
        SUMMARY;LANGUAGE=ja:成人の日
        RRULE:FREQ=YEARLY;COUNT=5;BYDAY=2MO;BYMONTH=1
        EXDATE;VALUE=DATE:20270111,20280110
        END:VEVENT
        BEGIN:VEVENT
        DTSTART;VALUE=DATE:20260215
        DTEND;VALUE=DATE:20260224
        SUMMARY:春节（休）
        END:VEVENT
        BEGIN:VEVENT
        DTSTART;VALUE=DATE:20250201
        STATUS:CANCELLED
        SUMMARY:Cancelled
        END:VEVENT
        END:VCALENDAR
        """)
        XCTAssertEqual(feed.days.count, 4)
        XCTAssertEqual(feed.days.first { $0.year == 2026 }?.day, 12)
        XCTAssertEqual(feed.days.first { $0.title == "春节（休）" }?.duration, 9)
        XCTAssertThrowsError(try HolidayFeed.parse("<html>offline</html>"))
    }

    @MainActor func testAppleHolidayFeeds() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["WS_TEST_HOLIDAY_FEEDS"] == "1")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = HolidaySubscriptions(directory: dir)
        let checks: [HolidaySource: (String, Int, Int)] = [
            .china: ("春节", 2, 17), .japan: ("成人の日", 1, 12),
            .korea: ("추석", 9, 25), .usa: ("Thanksgiving", 11, 26)
        ]
        for source in checks.keys { service.refresh(source) }
        for _ in 0..<300 {
            if service.loading.isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(service.failed.isEmpty, "Failed feeds: \(service.failed)")
        let offline = HolidaySubscriptions(directory: dir)
        for (source, expected) in checks {
            let stickers = offline.stickers(source, year: 2026)
            print("feed count", source, stickers.count)
            XCTAssertTrue(stickers.contains {
                $0.name.contains(expected.0) && gregorian.component(.month, from: $0.date) == expected.1
                    && gregorian.component(.day, from: $0.date) == expected.2
            }, "\(source)")
        }
        XCTAssertTrue(offline.loading.isEmpty)
        // Exercise real store transitions without changing any user workspace.
        if ProcessInfo.processInfo.environment["WS_DATA_DIR"] != nil {
            let service = HolidaySubscriptions.shared
            for source in checks.keys { service.refresh(source) }
            for _ in 0..<300 {
                if service.loading.isEmpty { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            let store = CalendarStore(inMemory: true)
            store.year = 2026
            for (source, expected) in checks {
                store.holidaySource = source
                let date = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2026, month: expected.1, day: expected.2)))
                XCTAssertTrue(store.items(on: date).contains { $0.title.contains(expected.0) })
                XCTAssertEqual(store.boardPayload().holidaySource, source)
            }
            store.holidaySource = .original
            let jan = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2026, month: 1, day: 1)))
            XCTAssertTrue(store.items(on: jan).contains { $0.title == "NEW YEAR'S DAY" })
        }
    }
}
