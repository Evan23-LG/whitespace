import AppKit
import SwiftUI

// MARK: - Board payload

/// The original declares ThemeID as a plain String enum (it only ever lived in
/// UserDefaults); on the board it rides in JSON, so it needs Codable.
extension ThemeID: Codable {}

/// What a calendar element keeps on the board: the original Big Desktop
/// Calendar's planner + notes and the handful of display choices that make it
/// look the same on any machine. Serialized as JSON into `Element.calendarData`
/// so it travels with the board (autosave, copy/paste, undo, export).
struct CalendarPayload: Codable {
    var planner: PlannerData = PlannerData()
    var notes: [String: String] = [:]
    var theme: ThemeID = .bigwall
    var year: Int = gregorian.component(.year, from: Date())
    var calendarName: String = "THE BIG DESKTOP CALENDAR"
    var alignWeekdays: Bool = false
    var crossOffPast: Bool = true
    var holidaySource: HolidaySource = .original
    var showHolidays: Bool = true
    var showCountdowns: Bool = true
    var showProgress: Bool = true
    var showAgenda: Bool = true
    var showStickies: Bool = true
    var heatmap: Bool = false
    /// 0 = paper / wall behind the calendar is fully transparent (only ink,
    /// lines, stickers, blocks remain); 1 = the theme's normal background.
    var backgroundOpacity: Double = 1
    /// Text contrast when the background is transparent: "auto" = read the
    /// brightness of whatever is behind the calendar (dark backdrop → light
    /// ink, light backdrop → dark ink); "dark" / "light" force dark / light ink.
    var inkMode: String = "auto"

    init() {}

    /// Lenient: a payload from an older/newer build still opens, never nil.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = CalendarPayload()
        planner = (try? c.decodeIfPresent(PlannerData.self, forKey: .planner)).flatMap { $0 } ?? PlannerData()
        notes = (try? c.decodeIfPresent([String: String].self, forKey: .notes)).flatMap { $0 } ?? [:]
        theme = (try? c.decodeIfPresent(ThemeID.self, forKey: .theme)).flatMap { $0 } ?? fallback.theme
        year = (try? c.decodeIfPresent(Int.self, forKey: .year)).flatMap { $0 } ?? fallback.year
        calendarName = (try? c.decodeIfPresent(String.self, forKey: .calendarName)).flatMap { $0 } ?? fallback.calendarName
        alignWeekdays = (try? c.decodeIfPresent(Bool.self, forKey: .alignWeekdays)).flatMap { $0 } ?? fallback.alignWeekdays
        crossOffPast = (try? c.decodeIfPresent(Bool.self, forKey: .crossOffPast)).flatMap { $0 } ?? fallback.crossOffPast
        holidaySource = (try? c.decode(HolidaySource.self, forKey: .holidaySource)) ?? .original
        showHolidays = (try? c.decodeIfPresent(Bool.self, forKey: .showHolidays)).flatMap { $0 } ?? fallback.showHolidays
        showCountdowns = (try? c.decodeIfPresent(Bool.self, forKey: .showCountdowns)).flatMap { $0 } ?? fallback.showCountdowns
        showProgress = (try? c.decodeIfPresent(Bool.self, forKey: .showProgress)).flatMap { $0 } ?? fallback.showProgress
        showAgenda = (try? c.decodeIfPresent(Bool.self, forKey: .showAgenda)).flatMap { $0 } ?? fallback.showAgenda
        showStickies = (try? c.decodeIfPresent(Bool.self, forKey: .showStickies)).flatMap { $0 } ?? fallback.showStickies
        heatmap = (try? c.decodeIfPresent(Bool.self, forKey: .heatmap)).flatMap { $0 } ?? fallback.heatmap
        backgroundOpacity = min(1, max(0, (try? c.decodeIfPresent(Double.self, forKey: .backgroundOpacity)).flatMap { $0 } ?? fallback.backgroundOpacity))
        inkMode = (try? c.decodeIfPresent(String.self, forKey: .inkMode)).flatMap { $0 } ?? fallback.inkMode
    }

    init?(json: String?) {
        guard let json, let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(CalendarPayload.self, from: data) else { return nil }
        self = decoded
    }

    func jsonString() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? enc.encode(self), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }
}

// MARK: - Snapshot of the original UI

/// The element on the canvas is a bitmap of the original `CalendarRootView` —
/// the very same SwiftUI view the editor window hosts live — so what sits on
/// the desktop is the real calendar, not a redrawing of it.
///
/// (`ImageRenderer` refuses this view and returns its "not supported"
/// placeholder — likely the gesture/drop modifiers on the grid's `Canvas`. A
/// real off-screen `NSHostingView` + `cacheDisplay` renders it correctly, so
/// that is what we use: the same path the window server takes.)
@MainActor
enum CalendarSnapshot {
    /// Logical canvas the original root view is laid out in (design ratio 1400:880).
    static let designSize = CGSize(width: 1400, height: 880)

    static func image(payload: CalendarPayload, size: CGSize = designSize, renderScale: CGFloat = 1, lightInk: Bool? = nil) -> NSImage? {
        let store = CalendarStore(inMemory: true)
        store.applyBoardPayload(payload)
        store.forcedLightInk = lightInk
        let bridge = WindowBridge(insets: EdgeInsets())
        let f = max(1, renderScale)
        let px = CGSize(width: size.width * f, height: size.height * f)

        // Rendered in a real (borderless, off-screen) window: SwiftUI only
        // rasterises text at the display's 2× backing scale when it lives in a
        // window. A windowless host came out at ~1× — soft/jagged and with
        // glyph hinting and alignment unlike the live editing view. With a
        // window the cached bitmap is pixel-identical to the live view
        // (mean diff 0.001 at 1400×880).
        //
        // `renderScale` > 1 supersamples WITHOUT touching layout: the original
        // root is still laid out at 1400×880 inside `ScaledLiveCalendar` and
        // scaled up as one piece, so big on-screen elements stay crisp while
        // line breaks and truncation stay identical.
        let content: AnyView
        if f > 1.0001 {
            content = AnyView(
                ScaledLiveCalendar(store: store, bridge: bridge)
                    .frame(width: px.width, height: px.height)
                    .clipShape(RoundedRectangle(cornerRadius: 20 * f, style: .continuous))
            )
        } else {
            content = AnyView(
                CalendarRootView(store: store, bridge: bridge)
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            )
        }
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: px.width, height: px.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: px)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // One short run-loop turn lets SwiftUI commit the root and lay out.
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        // Let go of the window + rendered tree as far as AppKit allows.
        window.contentView = nil
        window.orderOut(nil)
        window.close()
        let img = NSImage(size: px)
        img.addRepresentation(rep)
        img.cacheMode = .always
        return img
    }
}

/// Container for the in-place calendar editor: while it is waiting for the
/// fresh bitmap on exit (`passesThrough`), clicks fall through so the closing
/// overlay never swallows the click that ended editing.
final class LiveEditorContainerView: NSView {
    var passesThrough = false
    override func hitTest(_ point: NSPoint) -> NSView? {
        passesThrough ? nil : super.hitTest(point)
    }
}

/// Read-only hosts for the board-level Shift peek: clicks fall through to the
/// board underneath (same spirit as the original ShiftPeekLayer's
/// `.allowsHitTesting(false)` — peeking never edits anything).
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
final class PassthroughContainerView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Calendar elements are always resized **aspect-locked** to the design box
/// (1400 : 880): dragging any handle scales width and height together, so the
/// bitmap / live calendar keeps filling the element edge to edge.
enum CalendarAspect {
    /// 1400 : 880 — the same design box `CalendarSnapshot` renders at.
    static let ratio: CGFloat = 1400.0 / 880.0
    static let minWidth: CGFloat = 240

    /// New unrotated rect for a single-element handle drag.
    /// - Parameters:
    ///   - start: element rect at drag start (element-local orientation, i.e. unrotated);
    ///   - anchor: the point pinned by this handle — the opposite corner for a corner
    ///     handle, or the opposite edge's midpoint for an edge handle;
    ///   - p: pointer in that same local frame.
    static func lockedRect(handle: Handle, start: CGRect, anchor: CGPoint, pointer p: CGPoint) -> CGRect {
        let horiz = handle.movesLeft || handle.movesRight
        let vert = handle.movesTop || handle.movesBottom
        var w: CGFloat
        if horiz && vert {
            // Corner: whichever axis the pointer pushes further drives the scale.
            w = max(abs(p.x - anchor.x), abs(p.y - anchor.y) * ratio)
        } else if horiz {
            w = abs(p.x - anchor.x)
        } else {
            w = abs(p.y - anchor.y) * ratio
        }
        w = max(minWidth, w)
        let h = w / ratio
        // Opposite corner/edge stays pinned; edge handles stay centred across the other axis.
        let x: CGFloat = handle.movesRight ? anchor.x : (handle.movesLeft ? anchor.x - w : anchor.x - w / 2)
        let y: CGFloat = handle.movesBottom ? anchor.y : (handle.movesTop ? anchor.y - h : anchor.y - h / 2)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

enum CalendarContrast {
    // sRGB brightness, composited in paint order. Prefer dark ink on midtones
    // where the grid's translucent white labels would otherwise wash out.
    static func lightInk(theme: ThemeID, opacity: Double, mode: String, behind: Double) -> Bool {
        if mode == "light" { return true }
        if mode == "dark" { return false }
        let base = Theme.resolve(theme, tint: nil)
        let alpha = min(1, max(0, opacity))
        var level = min(1, max(0, behind))
        for layer in [base.wall, base.paper] {
            guard let layer, let c = NSColor(layer).usingColorSpace(.sRGB) else { continue }
            let brightness = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
            level += (Double(brightness) - level) * alpha
        }
        if base.dark { level += (0.10 - level) * alpha }
        return level < 0.45
    }
}

extension CalendarPayload {
    func resolvedLightInk(backdropLuminance: Double) -> Bool {
        CalendarContrast.lightInk(theme: theme, opacity: backgroundOpacity, mode: inkMode, behind: backdropLuminance)
    }
}

extension CalendarStore {
    var wantsLightInk: Bool {
        forcedLightInk ?? CalendarContrast.lightInk(theme: theme, opacity: backgroundOpacity, mode: inkMode, behind: behindLuminance)
    }

    /// The theme to actually draw with: the resolved theme, flipped when the
    /// backdrop calls for the opposite ink polarity.
    func contrastedTheme(_ base: Theme) -> Theme {
        base.forcingLightInk(wantsLightInk)
    }
}

/// The live calendar shown in place while editing. The original root view is
/// ALWAYS laid out at the 1400 × 880 design size — the exact same layout pass
/// the bitmap snapshot is rendered from — and then scaled as one piece to the
/// element's on-screen box. Layout, line breaks and text truncation therefore
/// match the snapshot bit-for-bit at every zoom and element size; entering edit
/// only swaps the raster for the live vector view in place.
struct ScaledLiveCalendar: View {
    let store: CalendarStore
    let bridge: WindowBridge

    var body: some View {
        GeometryReader { geo in
            let k = geo.size.width / CalendarSnapshot.designSize.width
            CalendarRootView(store: store, bridge: bridge)
                .frame(width: CalendarSnapshot.designSize.width, height: CalendarSnapshot.designSize.height)
                .scaleEffect(k, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

/// Bitmap cache the canvas renderer reads synchronously while drawing.
/// Everything is touched on the main thread (AppKit drawing + SwiftUI updates);
/// `@unchecked Sendable` is what lets the non-isolated renderer read it.
///
/// Entries are keyed by the element's **payload** (`calendarData`), not by the
/// element version: moving or resizing bumps `version` on every drag frame but
/// leaves the calendar's content untouched — the cached bitmap therefore stays
/// valid, so the element keeps drawing its real content while being dragged and
/// no snapshot re-render is ever triggered by geometry changes.
///
/// Use one high-resolution raster per element. Crossing a zoom threshold
/// must never start a synchronous SwiftUI window capture on the main thread.
/// Export renders at its own resolution independently.
final class CalendarSnapshotStore: @unchecked Sendable {
    static let shared = CalendarSnapshotStore()

    private struct Entry {
        let data: String?
        let payload: CalendarPayload
        let lightInk: Bool
        let image: CGImage
        // Transparent calendars can move back and forth between two backgrounds.
        let opposite: CGImage?
    }

    private var entries: [String: Entry] = [:]
    private var renderTask: Task<Void, Never>?
    var onUpdate: (() -> Void)?
    var suppressed: Set<String> = []

    // A queued background change must not swap ink halfway through a drag.
    // Keep the current raster and resume with the final geometry on mouse-up.
    func pauseRendering() {
        renderTask?.cancel()
        renderTask = nil
    }

    func invalidate() {
        pauseRendering()
        entries.removeAll()
    }

    func invalidateHolidays(_ source: HolidaySource) {
        entries = entries.filter { !$0.value.payload.showHolidays || $0.value.payload.holidaySource != source }
    }

    func image(for id: String) -> CGImage? { entries[id]?.image }

    func isCurrent(_ id: String, data: String?) -> Bool {
        guard let entry = entries[id] else { return false }
        return entry.data == data
    }

    @MainActor
    func refresh(_ elements: [Element], backdrop: (Element) -> Double) {
        var jobs: [(String, String?, CalendarPayload, Bool)] = []
        var live = suppressed
        for e in elements where e.type == "calendar" && !e.isDeleted && !suppressed.contains(e.id) {
            live.insert(e.id)
            let old = entries[e.id].flatMap { $0.data == e.calendarData ? $0 : nil }
            let payload = old?.payload ?? CalendarPayload(json: e.calendarData) ?? CalendarPayload()
            let adaptive = payload.inkMode == "auto" && payload.backgroundOpacity < 1
            if old != nil && !adaptive { continue }
            let light = payload.resolvedLightInk(backdropLuminance: adaptive ? backdrop(e) : 1)
            if let old {
                if light == old.lightInk { continue }
                if let alternate = old.opposite {
                    entries[e.id] = Entry(data: old.data, payload: payload, lightInk: light,
                                          image: alternate, opposite: old.image)
                    continue
                }
            }
            jobs.append((e.id, e.calendarData, payload, light))
        }
        if entries.count > 0 { entries = entries.filter { live.contains($0.key) } }
        renderTask?.cancel()
        guard !jobs.isEmpty else { return }
        let delay = jobs.contains { !isCurrent($0.0, data: $0.1) } ? 100 : 250
        renderTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            for (id, data, payload, light) in jobs {
                guard let self, !Task.isCancelled else { return }
                guard !self.suppressed.contains(id) else { continue }
                let cg = autoreleasepool {
                    CalendarSnapshot.image(payload: payload, renderScale: 1.25, lightInk: light)?
                        .cgImage(forProposedRect: nil, context: nil, hints: nil)
                }
                guard let cg, !Task.isCancelled, !self.suppressed.contains(id) else { continue }
                let other = self.isCurrent(id, data: data) ? self.entries[id]?.image : nil
                self.entries[id] = Entry(data: data, payload: payload, lightInk: light, image: cg, opposite: other)
                self.onUpdate?()
                await Task.yield()
            }
        }
    }
}

// MARK: - Starter content

extension CalendarPayload {
    /// Sample plan for the demo board and the dev harness: a few blocks, notes,
    /// stickers, habits and a countdown around today, written through the
    /// original store's own mutators so the data is exactly what the app makes.
    @MainActor
    static func demo(now: Date = Date()) -> CalendarPayload {
        let store = CalendarStore(inMemory: true)
        let cal = gregorian
        let today = cal.startOfDay(for: now)
        let year = cal.component(.year, from: now)
        func day(_ off: Int) -> Date { cal.date(byAdding: .day, value: off, to: today) ?? today }
        func block(_ title: String, from: Int, to: Int, tag: String, countdown: Bool = false) {
            var d = store.newDraft(from: day(from), to: day(to))
            d.title = title
            d.tagID = tag
            d.countdown = countdown
            store.saveBlock(d)
        }

        block(L("Design sprint"), from: -2, to: -1, tag: "focus")
        block(L("Write the spec"), from: 1, to: 2, tag: "focus")
        block(L("Design review"), from: 1, to: 2, tag: "big")
        block(L("Ship v0.1"), from: 5, to: 5, tag: "deadline", countdown: true)
        block(L("Team offsite"), from: 12, to: 13, tag: "travel")
        block(L("Public launch"), from: 45, to: 45, tag: "deadline")

        store.setNote(L("Outline the year wall"), for: day(0))
        store.setNote(L("Design review at 10:00"), for: day(1))
        store.setNote(L("Pack for the offsite"), for: day(11))

        store.toggleSticker("star", on: day(-1))
        store.toggleSticker("check", on: day(0))
        store.toggleSticker("bolt", on: day(2))

        store.setHabit(0, name: L("Read 20 min"), year: year)
        store.setHabit(1, name: L("Move 30 min"), year: year)
        store.toggleHabit(0, on: day(0))

        var payload = store.boardPayload()
        payload.theme = .bigwall   // demo always starts on the classic blue wall
        return payload
    }
}
