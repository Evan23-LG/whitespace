import AppKit
import Combine
import EventKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Saved data

struct Tag: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var colorIndex: Int
    var hex: String?    // a custom color; overrides colorIndex

    var color: Color { hex.flatMap(Color.init(hexString:)) ?? tagPalette[colorIndex % tagPalette.count] }

    var displayName: String {
        Tag.defaults.contains { $0.id == id && $0.name == name } ? L(name) : name
    }

    static let defaults = [
        Tag(id: "travel", name: "Travel", colorIndex: 3, hex: "FF9A3C"),
        Tag(id: "off", name: "Time off", colorIndex: 2, hex: "A8E83A"),
        Tag(id: "focus", name: "Focus", colorIndex: 5, hex: "B565E0"),
        Tag(id: "deadline", name: "Deadline", colorIndex: 1, hex: "FF5B5B"),
        Tag(id: "big", name: "Big day", colorIndex: 0, hex: "FFE45C"),
    ]
}

/// A stretch of days you blocked out (or a single highlighted day when it has no title).
struct Block: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var start: String   // yyyy-MM-dd
    var end: String     // yyyy-MM-dd, inclusive
    var tagID: String
    var eventID: String?
    var style: String? = nil   // nil = color sticker; "birthday", "misogi", "misogiGold", "holiday"
    // Optional extras, shown only inside (the day card, Shift-hover), never on the calendar itself.
    var time: String? = nil      // "HH:mm"
    var location: String? = nil
    var details: String? = nil
}

struct Countdown: Codable, Identifiable {
    var id: String      // "note-<day>" or "block-<id>"
    var title: String
    var day: String
}

/// A sticky note stuck anywhere on the calendar. Position is a fraction of the calendar's size,
/// so it stays in the same spot on any screen.
struct Sticky: Codable, Identifiable, Equatable {
    var id: String
    var year: Int
    var text: String
    var colorIndex: Int
    var x: Double
    var y: Double
    var rotation: Double
    var day: String? = nil   // stuck onto this date (shrunk to fit its box); nil = floating free
}

let stickyColors: [Color] = [
    Color(hex: 0xFFF07A), Color(hex: 0xFFA8CF), Color(hex: 0x9AD8FF), Color(hex: 0xB8EE8C), Color(hex: 0xFFC77A),
]
let stickyColorNames = ["Yellow", "Pink", "Blue", "Green", "Orange"]

/// Round stickers you put on a day.
struct StickerKind {
    let id: String
    let name: String
    let symbol: String
    let color: Color
    var symbolColor: Color = .white
}

/// The round stickers: stars, checks, mini adventures, and a few extras.
let stickerKinds: [StickerKind] = [
    StickerKind(id: "star", name: "Star", symbol: "star.fill", color: Color(hex: 0xF5A01A)),
    StickerKind(id: "check", name: "Check", symbol: "checkmark", color: Color(hex: 0x22A957)),
    StickerKind(id: "adventure", name: "Adventure", symbol: "mountain.2.fill", color: Color(hex: 0x0E9F9A)),
    StickerKind(id: "heart", name: "Love it", symbol: "heart.fill", color: Color(hex: 0xEE4B78)),
    StickerKind(id: "bolt", name: "Workout", symbol: "dumbbell.fill", color: Color(hex: 0x7A5AF0)),
    StickerKind(id: "smile", name: "Good day", symbol: "sun.max.fill", color: Color(hex: 0x2B8CFF)),
]

/// The classic five sticker colors: orange, red, purple, yellow, lime.
let classicKitColors: [UInt32] = [0xFF9A3C, 0xFF5B5B, 0xB565E0, 0xFFE45C, 0xA8E83A]

/// Colors of the special stickers.
let holidayBlue = Color(hex: 0x1E6FD9)
let birthdayLavender = Color(hex: 0xB9A2F0)
let misogiBlue = Color(hex: 0x1F5FBF)
let misogiGold = Color(hex: 0xC9A227)

func styleColor(_ style: String?) -> Color? {
    switch style {
    case "holiday": holidayBlue
    case "birthday": birthdayLavender
    case "misogi": misogiBlue
    case "misogiGold": misogiGold
    default: nil
    }
}

/// Original US sticker sheet. Its labels are independent of interface language.
@MainActor enum Holidays {
    private static var cache: [Int: [(name: String, date: Date)]] = [:]

    static func all(in year: Int) -> [(name: String, date: Date)] {
        if let hit = cache[year] { return hit }
        let list = compute(year)
        cache[year] = list
        return list
    }

    private static func compute(_ year: Int) -> [(name: String, date: Date)] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        func d(_ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: year, month: m, day: day))! }
        /// nth weekday of a month (n = -1: last). weekday: 1 = Sunday … 7 = Saturday.
        func nth(_ n: Int, _ weekday: Int, _ m: Int) -> Date {
            if n > 0 { return cal.date(from: DateComponents(year: year, month: m, weekday: weekday, weekdayOrdinal: n))! }
            let first = d(m, 1)
            let last = cal.date(byAdding: DateComponents(month: 1, day: -1), to: first)!
            let back = (cal.component(.weekday, from: last) - weekday + 7) % 7
            return cal.date(byAdding: .day, value: -back, to: last)!
        }
        func plus(_ date: Date, _ days: Int) -> Date { cal.date(byAdding: .day, value: days, to: date)! }
        /// The Gregorian date where another calendar's month/day falls in this year.
        func from(_ id: Calendar.Identifier, month: Int, day: Int) -> Date? {
            let other = Calendar(identifier: id)
            let start = d(1, 1), end = d(12, 31)
            var probe = start
            while probe <= end {
                let c = other.dateComponents([.month, .day], from: probe)
                if c.month == month && c.day == day { return probe }
                probe = plus(probe, 1)
            }
            return nil
        }

        let easter: Date = {   // Western Easter (Anonymous Gregorian algorithm)
            let a = year % 19, b = year / 100, c = year % 100, dd = b / 4, e = b % 4
            let f = (b + 8) / 25, g = (b - f + 1) / 3, h = (19 * a + b - dd - g + 15) % 30
            let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) / 451
            return d((h + l - 7 * m + 114) / 31, ((h + l - 7 * m + 114) % 31) + 1)
        }()
        let orthodoxEaster: Date = {   // Julian computus, shifted to the Gregorian calendar
            let a = year % 4, b = year % 7, c = year % 19
            let dd = (19 * c + 15) % 30, e = (2 * a + 4 * b - dd + 34) % 7
            let month = (dd + e + 114) / 31, day = ((dd + e + 114) % 31) + 1
            return plus(d(month, day), 13)
        }()
        let diwali: [Int: (Int, Int)] = [2025: (10, 20), 2026: (11, 8), 2027: (10, 29), 2028: (10, 17), 2029: (11, 5), 2030: (10, 26)]

        var list: [(String, Date?)] = [
            ("NEW YEAR'S DAY", d(1, 1)), ("MLK DAY", nth(3, 2, 1)), ("GROUNDHOG DAY", d(2, 2)),
            ("NATIONAL PIZZA DAY", d(2, 9)), ("SUPER BOWL", nth(2, 1, 2)), ("VALENTINE'S DAY", d(2, 14)),
            ("PRESIDENTS' DAY", nth(3, 2, 2)), ("LUNAR NEW YEAR", from(.chinese, month: 1, day: 1)),
            ("RAMADAN", from(.islamicUmmAlQura, month: 9, day: 1)), ("MARDI GRAS", plus(easter, -47)),
            ("ASH WEDNESDAY", plus(easter, -46)), ("INTERNATIONAL WOMEN'S DAY", d(3, 8)), ("PI DAY", d(3, 14)),
            ("SPRING EQUINOX", d(3, 20)), ("DAYLIGHT SAVINGS STARTS", nth(2, 1, 3)), ("ST. PATRICK'S DAY", d(3, 17)),
            ("APRIL FOOLS' DAY", d(4, 1)), ("PALM SUNDAY", plus(easter, -7)), ("GOOD FRIDAY", plus(easter, -2)),
            ("EASTER", easter), ("PASSOVER", from(.hebrew, month: 8, day: 15)), ("EARTH DAY", d(4, 22)),
            ("STAR WARS DAY", d(5, 4)), ("ORTHODOX EASTER", orthodoxEaster), ("CINCO DE MAYO", d(5, 5)),
            ("MOTHER'S DAY", nth(2, 1, 5)), ("PEACE OFFICERS MEMORIAL DAY", d(5, 15)), ("MEMORIAL DAY", nth(-1, 2, 5)),
            ("PRIDE", d(6, 1)), ("FLAG DAY", d(6, 14)), ("ASHURA", from(.islamicUmmAlQura, month: 1, day: 10)),
            ("JUNETEENTH", d(6, 19)), ("FATHER'S DAY", nth(3, 1, 6)), ("SUMMER SOLSTICE", d(6, 21)),
            ("INDEPENDENCE DAY", d(7, 4)), ("INTERNATIONAL FRIENDSHIP DAY", d(7, 30)), ("LABOR DAY", nth(1, 2, 9)),
            ("ROSH HASHANAH", from(.hebrew, month: 1, day: 1)), ("AUTUMN EQUINOX", d(9, 22)),
            ("YOM KIPPUR", from(.hebrew, month: 1, day: 10)), ("INTERNATIONAL COFFEE DAY", d(10, 1)),
            ("WORLD MENTAL HEALTH DAY", d(10, 10)), ("INDIGENOUS PEOPLES DAY", nth(2, 2, 10)), ("HALLOWEEN", d(10, 31)),
            ("DAYLIGHT SAVINGS ENDS", nth(1, 1, 11)), ("DAY OF THE DEAD", d(11, 2)),
            ("ELECTION DAY", plus(nth(1, 2, 11), 1)), ("DIWALI", diwali[year].map { d($0.0, $0.1) }),
            ("VETERANS DAY", d(11, 11)), ("THANKSGIVING", nth(4, 5, 11)), ("BLACK FRIDAY", plus(nth(4, 5, 11), 1)),
            ("WINTER SOLSTICE", d(12, 21)), ("CHRISTMAS EVE", d(12, 24)), ("CHRISTMAS DAY", d(12, 25)),
            ("BOXING DAY", d(12, 26)), ("KWANZAA", d(12, 26)), ("NEW YEAR'S EVE", d(12, 31)),
        ]
        list.sort { ($0.1 ?? .distantFuture) < ($1.1 ?? .distantFuture) }
        return list.compactMap { name, date in date.map { (name, $0) } }
    }
}

/// An event kept only in this app (not in Apple Calendar).
struct LocalEvent: Codable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String? = nil
    var notes: String? = nil
}

struct PlannerData: Codable {
    var blocks: [Block] = []
    var tags: [Tag] = Tag.defaults
    var attachments: [String: [String]] = [:]
    var countdowns: [Countdown] = []
    var noteEventIDs: [String: String] = [:]
    var stickies: [Sticky] = []
    var stickers: [String: [String]] = [:]
    var events: [LocalEvent] = []
    var habits: [String: [String]] = [:]     // "2027" → that year's four habits, one started each quarter
    var habitChecks: [String: [Int]] = [:]   // "2027-03-14" → which of them got done that day

    init() {}

    /// Reads older saved files too: anything missing just starts empty, and one damaged entry
    /// is skipped instead of losing everything around it.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func list<T: Decodable>(_ key: CodingKeys) -> [T]? { (try? c.decodeIfPresent(LossyList<T>.self, forKey: key))?.items }
        blocks = (list(.blocks) as [Block]?)?.filter { $0.start <= $0.end } ?? []
        tags = (list(.tags) as [Tag]?).flatMap { $0.isEmpty ? nil : $0 } ?? Tag.defaults
        attachments = (try? c.decodeIfPresent([String: [String]].self, forKey: .attachments)) ?? [:]
        countdowns = list(.countdowns) ?? []
        noteEventIDs = (try? c.decodeIfPresent([String: String].self, forKey: .noteEventIDs)) ?? [:]
        stickies = list(.stickies) ?? []
        stickers = ((try? c.decodeIfPresent([String: [String]].self, forKey: .stickers)) ?? [:])
            .mapValues { $0.map { $0 == "kevin" ? "adventure" : $0 } }   // its name in older files
        events = list(.events) ?? []
        habits = (try? c.decodeIfPresent([String: [String]].self, forKey: .habits)) ?? [:]
        habitChecks = (try? c.decodeIfPresent([String: [Int]].self, forKey: .habitChecks)) ?? [:]
    }
}

/// An array that keeps the entries it can read and drops the ones it can't.
private struct LossyList<T: Decodable>: Decodable {
    var items: [T] = []
    private struct Skip: Decodable {}
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) { items.append(v) }
            else if (try? c.decode(Skip.self)) == nil { break }
        }
    }
}

/// What the event editor works on. `calendarID` is "local" for this app only, else an Apple Calendar id.
struct EventDraft: Equatable {
    var itemID: String?        // the CalItem being edited, if any
    var localID: String?
    var isApple = false
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var calendarID: String
    var readOnly = false
    var ekEventID: String? = nil   // Apple Calendar: the event, and which occurrence, to find it again
    var occurrence: Date? = nil
    var location = ""
    var notes = ""
}

struct ImportSource: Codable, Identifiable {
    var id: String
    var name: String
    var colorIndex: Int
    var count: Int
}

struct ImportedEvent: Codable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var sourceID: String
}

private struct ImportFile: Codable {
    var sources: [ImportSource] = []
    var events: [ImportedEvent] = []
}

let importPalette: [Color] = [
    Color(hex: 0x3A9BD9), Color(hex: 0xE8823A), Color(hex: 0x8B6CE0),
    Color(hex: 0x3BAF6A), Color(hex: 0xE0527F), Color(hex: 0xC9A227),
]

// MARK: - Derived data for drawing

struct CalendarChoice: Identifiable {
    let id: String
    let title: String
    let source: String
    let color: Color
    let writable: Bool
}

struct CalItem: Identifiable {
    enum Kind: Int { case holiday = -1, note = 0, block, allDay, timed }
    let id: String
    let kind: Kind
    let title: String
    let start: Date      // first day (midnight)
    let end: Date        // last day (midnight), inclusive
    let time: Date?
    let timeText: String?
    let color: Color
    var blockID: String? = nil
    var untitled = false
    var editable = false     // a real event you can open in the event editor
    var style: String? = nil // special stickers: "birthday", "misogi", "misogiGold", "holiday"
    var location: String? = nil  // shown only inside: the day card and the Shift-hover bubble
    var details: String? = nil
    var insideTime: String? = nil   // a sticker's optional time (the grid doesn't show it)
}

/// One thing drawn in a month row. Things that share days split those boxes evenly (`lanes`);
/// a thing on its own fills its boxes from the top.
struct Segment: Identifiable {
    let id: String
    let item: CalItem
    let startCol: Int
    let endCol: Int
    var lane: Int = 0
    var lanes: Int = 1
    var labels: [DayLabel] = []   // on a blank sticker strip: each day's note, written on its part
}

struct MonthRow {
    let month: Int
    let first: Date
    let offset: Int      // column of day 1 (weekday-aligned)
    let days: Int
    var segments: [Segment] = []
}

struct DayLabel {
    let col: Int
    let text: String
}

struct AgendaDay: Identifiable {
    let id: String
    let date: Date
    let items: [CalItem]
}

struct BlockDraft: Equatable {
    var id: String?
    var title: String
    var start: Date
    var end: Date
    var tagID: String
    var countdown: Bool
    var sync: Bool
    var style: String? = nil   // a special sticker (birthday, Misogi, holiday); nil = color sticker
    var time: Date? = nil      // optional time of day
    var location = ""
    var details = ""

    var isBirthday: Bool { style == "birthday" }
    var isMisogi: Bool { style == "misogi" || style == "misogiGold" }
}

/// The calendar the poster is printed in, whatever the Mac's own calendar setting (Buddhist, Japanese…),
/// with the user's time zone and first day of the week.
let gregorian: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.locale = .current
    c.timeZone = .current
    c.firstWeekday = Calendar.current.firstWeekday
    return c
}()

// MARK: - Store

@MainActor
final class CalendarStore: ObservableObject {
    @Published var year = gregorian.component(.year, from: Date()) { didSet { rebuild(); onPersist?() } }
    @Published var today = Date() { didSet { rebuild() } }
    @Published var theme = ThemeID(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .paper {
        didSet { if !inMemory { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }; onPersist?() }   // Whitespace: skin changes must reach the element
    }
    /// false = dates line up (1–31 across, like a wall calendar); true = weekends line up in columns.
    @Published var alignWeekdays = UserDefaults.standard.bool(forKey: "alignWeekdays") {
        didSet { if !inMemory { UserDefaults.standard.set(alignWeekdays, forKey: "alignWeekdays") }; rebuild(); onPersist?() }
    }
    var columns: Int { alignWeekdays ? 37 : 31 }

    // Settings
    @Published var calendarName = UserDefaults.standard.string(forKey: "calendarName") ?? "THE BIG DESKTOP CALENDAR" {
        didSet { if !inMemory { UserDefaults.standard.set(calendarName, forKey: "calendarName") }; onPersist?() }
    }
    @Published var showAgenda = CalendarStore.pref("showAgenda", true) { didSet { if !inMemory { UserDefaults.standard.set(showAgenda, forKey: "showAgenda") }; onPersist?() } }
    @Published var showCountdowns = CalendarStore.pref("showCountdowns", true) { didSet { if !inMemory { UserDefaults.standard.set(showCountdowns, forKey: "showCountdowns") }; onPersist?() } }
    @Published var showProgress = CalendarStore.pref("showProgress", true) { didSet { if !inMemory { UserDefaults.standard.set(showProgress, forKey: "showProgress") }; onPersist?() } }
    @Published var crossOffPast = CalendarStore.pref("crossOffPast", true) { didSet { if !inMemory { UserDefaults.standard.set(crossOffPast, forKey: "crossOffPast") }; onPersist?() } }
    @Published var showStickies = CalendarStore.pref("showStickies", true) { didSet { if !inMemory { UserDefaults.standard.set(showStickies, forKey: "showStickies") }; onPersist?() } }
    @Published var showHints = CalendarStore.pref("showHints", true) { didSet { if !inMemory { UserDefaults.standard.set(showHints, forKey: "showHints") } } }
    @Published var desktopButtonTop = CalendarStore.pref("desktopButtonTop", false) { didSet { if !inMemory { UserDefaults.standard.set(desktopButtonTop, forKey: "desktopButtonTop") } } }
    @Published var autoTheme = CalendarStore.pref("autoTheme", false) {
        didSet { if !inMemory { UserDefaults.standard.set(autoTheme, forKey: "autoTheme") }; applySystemAppearance() }
    }
    @Published var lightTheme = ThemeID(rawValue: UserDefaults.standard.string(forKey: "lightTheme") ?? "") ?? .bigwall {
        didSet { if !inMemory { UserDefaults.standard.set(lightTheme.rawValue, forKey: "lightTheme") }; applySystemAppearance() }
    }
    @Published var darkTheme = ThemeID(rawValue: UserDefaults.standard.string(forKey: "darkTheme") ?? "") ?? .glass {
        didSet { if !inMemory { UserDefaults.standard.set(darkTheme.rawValue, forKey: "darkTheme") }; applySystemAppearance() }
    }
    @Published var holidaySource: HolidaySource = .original {
        didSet { rebuild(); onPersist?() }
    }
    private var feedObserver: AnyCancellable?
    private var applyingBoard = false
    @Published var showHolidays = CalendarStore.pref("showHolidays", true) {
        didSet { if !inMemory { UserDefaults.standard.set(showHolidays, forKey: "showHolidays") }; rebuild(); onPersist?() }
    }
    @Published var peekShortcutAvailable = true

    static var systemIsDark: Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }

    /// When "match light/dark mode" is on, use the day or night look for how the Mac is set right now.
    func applySystemAppearance() {
        guard autoTheme else { return }
        let want = Self.systemIsDark ? darkTheme : lightTheme
        if theme != want { theme = want }
    }

    /// Called when the date changes: move "today", and roll into the new year if you were looking at the old one.
    func dayChanged() {
        let oldYear = cal.component(.year, from: today)
        today = Date()
        let newYear = cal.component(.year, from: today)
        if newYear != oldYear && year == oldYear { year = newYear }
    }
    @Published var editingStickyID: String?

    /// Picking a look from a menu. With "match light and dark" on, it becomes the look for the mode
    /// the Mac is in now, so the next appearance change doesn't undo it.
    func pickTheme(_ t: ThemeID) {
        if autoTheme { if Self.systemIsDark { darkTheme = t } else { lightTheme = t } }
        theme = t
    }

    private static func pref(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    @Published var heatmap = CalendarStore.pref("heatmap", false) { didSet { if !inMemory { UserDefaults.standard.set(heatmap, forKey: "heatmap") }; onPersist?() } }
    /// Whitespace integration: "auto" picks light/dark ink from the brightness
    /// behind the calendar; "dark"/"light" force dark/light ink.
    @Published var inkMode: String = "auto" { didSet { onPersist?() } }
    /// 0…1 luminance of whatever sits behind the calendar on screen (set by
    /// CanvasView from the board wash + wallpaper + elements underneath; not
    /// persisted). Drives "auto" contrast.
    @Published var behindLuminance: Double = 0.9
    /// Snapshot renderer sets the already-resolved polarity; nil = compute.
    nonisolated(unsafe) var forcedLightInk: Bool?
    /// Whitespace integration: 0…1 opacity of the paper / wall behind the
    /// calendar (kept in the element payload like the other look options).
    @Published var backgroundOpacity: Double = 1 {
        didSet {
            let v = min(1, max(0, backgroundOpacity))
            if v != backgroundOpacity { backgroundOpacity = v; return }
            onPersist?()
        }
    }
    @Published var searchActive = false
    @Published var searchQuery = "" { didSet { updateSearch() } }
    @Published private(set) var searchMatches: Set<String> = []

    @Published private(set) var notes: [String: String] = [:]
    @Published private(set) var planner = PlannerData()

    @Published private(set) var calendarStatus = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var availableCalendars: [CalendarChoice] = []
    @Published private(set) var selectedCalendarIDs: Set<String>
    @Published var writeCalendarID: String? {
        didSet { if !inMemory { UserDefaults.standard.set(writeCalendarID, forKey: "writeCalendarID") } }
    }
    @Published private(set) var importSources: [ImportSource] = []
    private var importedEvents: [ImportedEvent] = []

    @Published private(set) var rows: [MonthRow] = []
    @Published private(set) var dayItems: [String: [CalItem]] = [:]
    @Published private(set) var dayTag: [String: Color] = [:]
    @Published private(set) var agenda: [AgendaDay] = []

    let cal: Calendar = {
        var c = gregorian
        c.locale = Locale(identifier: AppLanguage.preferred.rawValue)
        return c
    }()
    private let eventStore = EKEventStore()
    private var ekCache: [String: EKEvent] = [:]
    let localEventColor = Color(hex: 0x3A7BD5)
    private let dir: URL
    /// Whitespace: when true the store keeps nothing on disk — planner + notes
    /// live in the board element and `onPersist` reports every change instead.
    /// Shared scratch location for in-memory stores (journal files etc.). It is
    /// shared and never removed on deinit; snapshot stores don't write there.
    static let sharedScratchDir: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ws-calendar-scratch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private let inMemory: Bool
    var onPersist: (() -> Void)?
    /// EKEventStoreChanged observer token — removed in `deinit` (each snapshot
    /// store would otherwise leave a dead observer behind forever).
    nonisolated(unsafe) private var ekObserver: NSObjectProtocol?
    /// Dev diagnostics only (WS_BENCH): how many stores are alive right now.
    nonisolated(unsafe) static var liveCount = 0
    /// Snapshot stores are short-lived (one per render): drop what they made.
    deinit {
        CalendarStore.liveCount -= 1
        if let o = ekObserver { NotificationCenter.default.removeObserver(o) }
    }
    /// The private, encrypted day journal.
    let journal: Journal

    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = true   // days whose midnight is skipped by daylight saving still parse
        return f
    }()
    /// A sticker's optional time, saved as "HH:mm".
    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    /// Trimmed text, or nil when there's nothing in it.
    static func text(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mma"
        f.amSymbol = "a"
        f.pmSymbol = "p"
        return f
    }()

    init(inMemory: Bool = false) {
        self.inMemory = inMemory
        CalendarStore.liveCount += 1
        if inMemory {
            // Shared scratch folder for the few things the original writes
            // unconditionally (journal files). Snapshot stores never write there.
            dir = CalendarStore.sharedScratchDir
        } else {
            dir = ProcessInfo.processInfo.environment["BIGCAL_DATA_DIR"].map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("BigCalendar", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        journal = Journal(dir: dir, testing: inMemory || ProcessInfo.processInfo.environment["BIGCAL_DATA_DIR"] != nil)
        selectedCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: "selectedCalendarIDs") ?? [])
        if !inMemory, !UserDefaults.standard.bool(forKey: "adoptedBigWall") {   // one-time switch to the wall-calendar look
            UserDefaults.standard.set(true, forKey: "adoptedBigWall")
            UserDefaults.standard.set(ThemeID.bigwall.rawValue, forKey: "theme")
            theme = .bigwall
        }
        writeCalendarID = UserDefaults.standard.string(forKey: "writeCalendarID")

        if !inMemory {
            if let saved: [String: String] = load("notes.json") { notes = saved; backUp("notes.json") }
            if let saved: PlannerData = load("planner.json") { planner = saved; backUp("planner.json") }
            if let saved: ImportFile = load("imported.json") {
                importSources = saved.sources
                importedEvents = saved.events
            }
        }
        feedObserver = NotificationCenter.default.publisher(for: HolidaySubscriptions.changed)
            .sink { [weak self] note in
                guard let self, self.showHolidays, note.object as? HolidaySource == self.holidaySource else { return }
                self.rebuild()
            }
        if inMemory { rebuild(); return }
        ekObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: eventStore, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.rebuild() }
        }
        rebuild()
    }

    // MARK: Files

    private func load<T: Decodable>(_ name: String) -> T? {
        let url = dir.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            // Never let a file we can't read be overwritten by the next save: set a copy aside.
            let aside = dir.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).unreadable-\(Self.stamp()).json")
            try? FileManager.default.copyItem(at: url, to: aside)
            NSLog("Big Desktop Calendar: couldn't read \(name) (\(error)); kept a copy at \(aside.lastPathComponent)")
            return nil
        }
    }

    /// A copy of what loaded at launch, refreshed every launch: `planner.backup.json`, `notes.backup.json`.
    private func backUp(_ name: String) {
        let src = dir.appendingPathComponent(name)
        let dst = dir.appendingPathComponent(name.replacingOccurrences(of: ".json", with: ".backup.json"))
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.copyItem(at: src, to: dst)
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.string(from: Date())
    }

    /// Starts over from scratch: notes, stickers, sticky notes, journal, events made here,
    /// countdowns, imported calendars, connected Apple calendars, sticker colors, and settings.
    /// Everything is moved to `backups/before-reset-<date>/` first. Apple Calendar itself isn't touched.
    func resetEverything() {
        let fm = FileManager.default
        let backups = dir.appendingPathComponent("backups/before-reset-\(Self.stamp())", isDirectory: true)
        try? fm.createDirectory(at: backups, withIntermediateDirectories: true)
        journal.lock()
        for name in ["notes.json", "planner.json", "imported.json", "notes.backup.json", "planner.backup.json",
                     "journal.enc", "journal.backup.enc"] {
            let src = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) { try? fm.moveItem(at: src, to: backups.appendingPathComponent(name)) }
        }
        let defaults = UserDefaults.standard
        if let domain = Bundle.main.bundleIdentifier, let settings = defaults.persistentDomain(forName: domain) {
            (settings as NSDictionary).write(to: backups.appendingPathComponent("settings.plist"), atomically: true)
            for key in settings.keys where key != "adoptedBigWall" { defaults.removeObject(forKey: key) }
        }

        editingStickyID = nil
        searchQuery = ""
        searchActive = false
        heatmap = false
        notes = [:]
        planner = PlannerData()
        importSources = []
        importedEvents = []
        selectedCalendarIDs = []
        writeCalendarID = nil
        calendarName = "THE BIG DESKTOP CALENDAR"
        alignWeekdays = false
        showAgenda = true
        showCountdowns = true
        showProgress = true
        crossOffPast = true
        showStickies = true
        showHints = true
        desktopButtonTop = false
        showHolidays = true
        lightTheme = .bigwall
        darkTheme = .glass
        autoTheme = false
        theme = .bigwall
        today = Date()
        year = cal.component(.year, from: today)
        rebuild()
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        if inMemory {   // Whitespace: the board element is the storage
            onPersist?()
            return
        }
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
        }
    }

    private func savePlanner() { save(planner, "planner.json") }

    // MARK: Dates

    func key(for date: Date) -> String { Self.keyFormatter.string(from: date) }
    func date(fromKey key: String) -> Date? { Self.keyFormatter.date(from: key) }

    func monthSymbol(_ month: Int) -> String { cal.shortMonthSymbols[month - 1].uppercased() }

    func weekdayShort(_ date: Date) -> String { cal.shortWeekdaySymbols[cal.component(.weekday, from: date) - 1].uppercased() }

    func weekdayLetter(column c: Int) -> (letter: String, weekend: Bool) {
        let i = (cal.firstWeekday - 1 + c) % 7
        let sample = cal.date(from: DateComponents(year: 2023, month: 1, day: 1 + i))!   // Jan 1, 2023 was a Sunday
        return (cal.veryShortWeekdaySymbols[i], cal.isDateInWeekend(sample))   // Fri–Sat weekends too
    }

    func date(month: Int, col: Int) -> Date? {
        guard rows.indices.contains(month - 1) else { return nil }
        let row = rows[month - 1]
        let day = col - row.offset + 1
        guard day >= 1 && day <= row.days else { return nil }
        return cal.date(byAdding: .day, value: day - 1, to: row.first)
    }

    func position(of date: Date) -> (m: Int, c: Int)? {
        guard cal.component(.year, from: date) == year, !rows.isEmpty else { return nil }
        let m = cal.component(.month, from: date)
        return (m, rows[m - 1].offset + cal.component(.day, from: date) - 1)
    }

    func isCurrentMonth(_ month: Int) -> Bool {
        cal.component(.year, from: today) == year && cal.component(.month, from: today) == month
    }

    /// Day of the year and number of days, for the progress bar.
    var yearProgress: (day: Int, total: Int) {
        let start = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
        let total = cal.range(of: .day, in: .year, for: start)?.count ?? 365
        let thisYear = cal.component(.year, from: today)
        if thisYear < year { return (0, total) }
        if thisYear > year { return (total, total) }
        return (cal.ordinality(of: .day, in: .year, for: today) ?? 0, total)
    }

    func shiftYear(_ delta: Int) { year += delta }
    func goToToday() {
        today = Date()
        let y = cal.component(.year, from: today)
        if year != y { year = y }
    }

    func items(on date: Date) -> [CalItem] {
        let k = key(for: date)
        return dayItems[k] ?? agenda.first { $0.id == k }?.items ?? []
    }

    // MARK: Notes

    func note(for date: Date) -> String { notes[key(for: date)] ?? "" }

    private func firstLine(_ text: String) -> String {
        text.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    func setNote(_ text: String, for date: Date) {
        let k = key(for: date)
        guard notes[k, default: ""] != text else { return }
        let shownBefore = firstLine(notes[k] ?? "")
        if text.isEmpty { notes.removeValue(forKey: k) } else { notes[k] = text }
        save(notes.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, "notes.json")

        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let id = planner.noteEventIDs[k] {
            if blank {
                deleteEvent(id)
                planner.noteEventIDs[k] = nil
            } else if calendarStatus == .fullAccess {
                planner.noteEventIDs[k] = upsertEvent(id: id, title: firstLine(text), notes: text, start: date, end: date)
            }
        }
        if let i = planner.countdowns.firstIndex(where: { $0.id == "note-\(k)" }) {
            planner.countdowns[i].title = blank ? date.formatted(.dateTime.month(.abbreviated).day()) : firstLine(text)
        }
        savePlanner()
        if firstLine(text) != shownBefore { rebuild() }   // only the first line shows on the calendar
    }

    func isNoteSynced(_ date: Date) -> Bool { planner.noteEventIDs[key(for: date)] != nil }

    func setNoteSynced(_ on: Bool, for date: Date) {
        let k = key(for: date)
        if on {
            guard calendarStatus == .fullAccess else { requestCalendarAccess(); return }
            let text = notes[k] ?? ""
            guard !text.isEmpty, let id = upsertEvent(id: nil, title: firstLine(text), notes: text, start: date, end: date) else { return }
            planner.noteEventIDs[k] = id
        } else if let id = planner.noteEventIDs.removeValue(forKey: k) {
            deleteEvent(id)
        }
        savePlanner()
        rebuild()
    }

    // MARK: Countdowns

    var upcomingCountdowns: [(countdown: Countdown, days: Int, date: Date)] {
        let t0 = cal.startOfDay(for: today)
        return planner.countdowns.compactMap { c in
            guard let d = date(fromKey: c.day), d >= t0 else { return nil }
            return (c, cal.dateComponents([.day], from: t0, to: d).day ?? 0, d)
        }
        .sorted { $0.days < $1.days }
    }

    func isNoteCountdown(_ date: Date) -> Bool { planner.countdowns.contains { $0.id == "note-\(key(for: date))" } }

    func setNoteCountdown(_ on: Bool, for date: Date) {
        let k = key(for: date)
        planner.countdowns.removeAll { $0.id == "note-\(k)" }
        if on {
            let line = firstLine(notes[k] ?? "")
            planner.countdowns.append(Countdown(id: "note-\(k)",
                                                title: line.isEmpty ? date.formatted(.dateTime.month(.abbreviated).day()) : line,
                                                day: k))
        }
        savePlanner()
    }

    // MARK: Blocks and highlighter

    func tag(_ id: String) -> Tag? { planner.tags.first { $0.id == id } }

    /// Creates a new highlighter color, or updates an existing one. Returns its id.
    @discardableResult
    func saveTag(id: String?, name: String, color: Color) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let savedID: String
        if let id, let i = planner.tags.firstIndex(where: { $0.id == id }) {
            if !trimmed.isEmpty { planner.tags[i].name = trimmed }
            planner.tags[i].hex = color.hexString
            savedID = id
        } else {
            savedID = UUID().uuidString
            planner.tags.append(Tag(id: savedID, name: trimmed.isEmpty ? "New color" : trimmed, colorIndex: 0, hex: color.hexString))
        }
        savePlanner()
        rebuild()
        return savedID
    }

    /// Removes a highlighter color. Anything marked with it moves to the first remaining color.
    func deleteTag(_ id: String) {
        guard planner.tags.count > 1 else { return }
        planner.tags.removeAll { $0.id == id }
        let fallback = planner.tags[0].id
        for i in planner.blocks.indices where planner.blocks[i].tagID == id { planner.blocks[i].tagID = fallback }
        savePlanner()
        rebuild()
    }

    func blocksUsing(tag id: String) -> Int { planner.blocks.filter { $0.tagID == id }.count }

    func blocks(covering date: Date) -> [Block] {
        let k = key(for: date)
        return planner.blocks.filter { $0.start <= k && k <= $0.end }
    }

    func singleDayTag(_ date: Date) -> String? {
        let k = key(for: date)
        return planner.blocks.first { $0.start == k && $0.end == k && $0.title.isEmpty && $0.style == nil }?.tagID
    }

    /// Sticks one of the special stickers (birthday, Misogi, holiday) on a day. Returns its id.
    @discardableResult
    func placeSpecialSticker(_ style: String, title: String = "", on date: Date) -> String {
        let k = key(for: date)
        let id = UUID().uuidString
        planner.blocks.append(Block(id: id, title: title, start: k, end: k, tagID: style, style: style))
        if style == "misogi" {   // a Misogi has an end date: count down to it from the start
            planner.countdowns.append(Countdown(id: "block-\(id)", title: title.isEmpty ? "Misogi" : title, day: k))
        }
        savePlanner()
        rebuild()
        return id
    }

    /// Recolors the first five sticker colors to the classic orange, red, purple, yellow, and lime.
    func useClassicKitColors() {
        for (i, hex) in classicKitColors.enumerated() where i < planner.tags.count {
            planner.tags[i].hex = String(format: "%06X", hex)
        }
        savePlanner()
        rebuild()
    }

    /// Sticks a sticker on one day (dragged from the sticker kit). Replaces a blank sticker already there.
    func placeSticker(_ tagID: String, on date: Date) {
        let k = key(for: date)
        if let i = planner.blocks.firstIndex(where: { $0.start == k && $0.end == k && $0.title.isEmpty && $0.style == nil }) {
            planner.blocks[i].tagID = tagID
        } else {
            planner.blocks.append(Block(id: UUID().uuidString, title: "", start: k, end: k, tagID: tagID))
        }
        savePlanner()
        rebuild()
    }

    func toggleHighlight(_ tagID: String, on date: Date) {
        let k = key(for: date)
        if let i = planner.blocks.firstIndex(where: { $0.start == k && $0.end == k && $0.title.isEmpty && $0.style == nil }) {
            if planner.blocks[i].tagID == tagID {
                if let ev = planner.blocks[i].eventID { deleteEvent(ev) }
                planner.blocks.remove(at: i)
            } else {
                planner.blocks[i].tagID = tagID
            }
        } else {
            planner.blocks.append(Block(id: UUID().uuidString, title: "", start: k, end: k, tagID: tagID))
        }
        savePlanner()
        rebuild()
    }

    func newDraft(from start: Date, to end: Date) -> BlockDraft {
        BlockDraft(id: nil, title: "", start: start, end: end, tagID: planner.tags.first?.id ?? "travel", countdown: false, sync: false)
    }

    func draft(forBlock id: String) -> BlockDraft? {
        guard let b = planner.blocks.first(where: { $0.id == id }),
              let s = date(fromKey: b.start), let e = date(fromKey: b.end) else { return nil }
        return BlockDraft(id: b.id, title: b.title, start: s, end: b.style == "birthday" ? s : e, tagID: b.tagID,
                          countdown: planner.countdowns.contains { $0.id == "block-\(b.id)" }, sync: b.eventID != nil,
                          style: b.style, time: b.time.flatMap { Self.clockFormatter.date(from: $0) }.map { t in
                              cal.date(bySettingHour: cal.component(.hour, from: t), minute: cal.component(.minute, from: t), second: 0, of: s) ?? s
                          },
                          location: b.location ?? "", details: b.details ?? "")
    }

    func saveBlock(_ d: BlockDraft) {
        var s = cal.startOfDay(for: d.start), e = cal.startOfDay(for: d.end)
        if e < s { swap(&s, &e) }
        if d.isBirthday || planner.blocks.first(where: { $0.id == d.id })?.style == "birthday" { e = s }   // a birthday is one day
        let id = d.id ?? UUID().uuidString
        var block = planner.blocks.first { $0.id == id } ?? Block(id: id, title: "", start: "", end: "", tagID: d.tagID)
        block.title = d.title.trimmingCharacters(in: .whitespaces)
        block.start = key(for: s)
        block.end = key(for: e)
        block.style = d.style ?? block.style   // an edit that doesn't say keeps the sticker what it is
        block.tagID = block.style ?? d.tagID
        block.time = d.time.map { Self.clockFormatter.string(from: $0) }
        block.location = Self.text(d.location)
        block.details = Self.text(d.details)
        let label = block.title.isEmpty
            ? (d.isBirthday ? "Birthday" : d.isMisogi ? "Misogi" : tag(d.tagID)?.name ?? "Blocked") : block.title

        if d.sync {
            if calendarStatus == .fullAccess {
                block.eventID = upsertEvent(id: block.eventID, title: label, notes: block.details, location: block.location, start: s, end: e)
            } else {
                requestCalendarAccess()
            }
        } else if let ev = block.eventID {
            deleteEvent(ev)
            block.eventID = nil
        }

        if let i = planner.blocks.firstIndex(where: { $0.id == id }) { planner.blocks[i] = block } else { planner.blocks.append(block) }
        planner.countdowns.removeAll { $0.id == "block-\(id)" }
        if d.countdown { planner.countdowns.append(Countdown(id: "block-\(id)", title: label, day: block.start)) }
        savePlanner()
        rebuild()
    }

    func deleteBlock(_ id: String) {
        if let ev = planner.blocks.first(where: { $0.id == id })?.eventID { deleteEvent(ev) }
        planner.blocks.removeAll { $0.id == id }
        planner.countdowns.removeAll { $0.id == "block-\(id)" }
        savePlanner()
        rebuild()
    }

    // MARK: Sticky notes

    /// Sticky notes to show for the year on display: free ones from this year, and ones stuck on its dates.
    var stickiesThisYear: [Sticky] {
        planner.stickies.filter { st in
            if let k = st.day, let d = date(fromKey: k) { return cal.component(.year, from: d) == year }
            return st.year == year
        }
    }

    /// Adds a free-floating sticky at a spot given as fractions of the calendar's width and height.
    /// Nudges it so it never lands exactly on top of another one.
    @discardableResult
    func addSticky(x: Double, y: Double, colorIndex: Int? = nil) -> String {
        var x = min(max(x, 0.06), 0.94), y = min(max(y, 0.08), 0.92)
        while stickiesThisYear.contains(where: { $0.day == nil && abs($0.x - x) < 0.02 && abs($0.y - y) < 0.02 }) {
            x = min(x + 0.025, 0.94); y = min(y + 0.035, 0.92)
            if x >= 0.94 && y >= 0.92 { break }
        }
        let id = UUID().uuidString
        planner.stickies.append(Sticky(id: id, year: year, text: "", colorIndex: colorIndex ?? planner.stickies.count % stickyColors.count,
                                       x: x, y: y, rotation: Double.random(in: -3.5...3.5)))
        savePlanner()
        editingStickyID = id
        return id
    }

    /// Sticks a new sticky note onto a date and opens it for writing.
    @discardableResult
    func addSticky(on date: Date, colorIndex: Int = 0) -> String {
        let id = addSticky(x: 0.5, y: 0.5, colorIndex: colorIndex)
        if let i = planner.stickies.firstIndex(where: { $0.id == id }) {
            planner.stickies[i].day = key(for: date)
            planner.stickies[i].rotation = Double.random(in: -2...2)
            savePlanner()
        }
        return id
    }

    /// Sticks an existing note onto a date (nil = let it float free at x/y).
    func placeSticky(_ id: String, on date: Date?, x: Double? = nil, y: Double? = nil) {
        guard let i = planner.stickies.firstIndex(where: { $0.id == id }) else { return }
        planner.stickies[i].day = date.map { key(for: $0) }
        if let x { planner.stickies[i].x = min(max(x, 0.02), 0.98) }
        if let y { planner.stickies[i].y = min(max(y, 0.03), 0.97) }
        if date == nil { planner.stickies[i].year = year }
        savePlanner()
    }

    func updateSticky(_ id: String, text: String? = nil, x: Double? = nil, y: Double? = nil, colorIndex: Int? = nil) {
        guard let i = planner.stickies.firstIndex(where: { $0.id == id }) else { return }
        if let text { planner.stickies[i].text = text }
        if let x { planner.stickies[i].x = min(max(x, 0.02), 0.98) }
        if let y { planner.stickies[i].y = min(max(y, 0.03), 0.97) }
        if let colorIndex { planner.stickies[i].colorIndex = colorIndex }
        savePlanner()
    }

    func deleteSticky(_ id: String) {
        planner.stickies.removeAll { $0.id == id }
        if editingStickyID == id { editingStickyID = nil }
        savePlanner()
    }

    // MARK: Stickers on days

    func stickers(on date: Date) -> [String] { planner.stickers[key(for: date)] ?? [] }

    func toggleSticker(_ id: String, on date: Date) {
        let k = key(for: date)
        var list = planner.stickers[k] ?? []
        if let i = list.firstIndex(of: id) { list.remove(at: i) } else { list.append(id) }
        planner.stickers[k] = list.isEmpty ? nil : list
        savePlanner()
    }

    // MARK: The year plan: one Misogi, six mini adventures, four habits

    /// The year's four habits, one started each quarter. They stack: Q2 keeps Q1's going.
    func habits(for year: Int) -> [String] {
        let saved = planner.habits[String(year)] ?? []
        return (0..<4).map { $0 < saved.count ? saved[$0] : "" }
    }

    func setHabit(_ i: Int, name: String, year: Int) {
        guard (0..<4).contains(i) else { return }
        var list = habits(for: year)
        guard list[i] != name else { return }
        list[i] = name
        planner.habits[String(year)] = list.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } ? nil : list
        savePlanner()
    }

    /// The habits in play on a day: named ones started in its quarter or earlier.
    func activeHabits(on date: Date) -> [(index: Int, name: String)] {
        let quarter = (cal.component(.month, from: date) - 1) / 3
        return habits(for: cal.component(.year, from: date)).enumerated()
            .filter { $0.offset <= quarter && !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { (index: $0.offset, name: $0.element) }
    }

    func isHabitDone(_ i: Int, on date: Date) -> Bool { planner.habitChecks[key(for: date)]?.contains(i) ?? false }

    func toggleHabit(_ i: Int, on date: Date) {
        let k = key(for: date)
        var done = planner.habitChecks[k] ?? []
        if let at = done.firstIndex(of: i) { done.remove(at: at) } else { done.append(i) }
        planner.habitChecks[k] = done.isEmpty ? nil : done.sorted()
        savePlanner()
    }

    /// Every habit in play that day got done: the day earns a gold star.
    func allHabitsDone(on date: Date) -> Bool {
        let active = activeHabits(on: date)
        return !active.isEmpty && active.allSatisfy { isHabitDone($0.index, on: date) }
    }

    /// Days a habit was done in a year.
    func habitDays(_ i: Int, year: Int) -> Int {
        planner.habitChecks.filter { $0.key.hasPrefix("\(year)-") && $0.value.contains(i) }.count
    }

    /// Days in a row a habit has been done, up to today (today still counts as open until it's over).
    func habitStreak(_ i: Int, through date: Date) -> Int {
        var d = cal.startOfDay(for: date)
        if !isHabitDone(i, on: d) { d = cal.date(byAdding: .day, value: -1, to: d)! }
        var n = 0
        while isHabitDone(i, on: d) {
            n += 1
            d = cal.date(byAdding: .day, value: -1, to: d)!
        }
        return n
    }

    /// The year's Misogi stickers (planned or achieved).
    func misogis(in year: Int) -> [Block] {
        planner.blocks.filter { ($0.style == "misogi" || $0.style == "misogiGold") && $0.start.hasPrefix("\(year)-") }
            .sorted { $0.start < $1.start }
    }

    /// Mini-adventure days in each two-month stretch of a year: Jan–Feb, Mar–Apr, … Nov–Dec.
    func adventures(in year: Int) -> [[Date]] {
        var out = Array(repeating: [Date](), count: 6)
        for (k, ids) in planner.stickers where ids.contains("adventure") && k.hasPrefix("\(year)-") {
            if let d = date(fromKey: k) { out[(cal.component(.month, from: d) - 1) / 2].append(d) }
        }
        return out.map { $0.sorted() }
    }

    // MARK: Events (this app only, or in Apple Calendar)

    var writableCalendars: [CalendarChoice] { availableCalendars.filter(\.writable) }

    func newEventDraft(on date: Date) -> EventDraft {
        let start = cal.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        let last = UserDefaults.standard.string(forKey: "lastEventCalendar") ?? "local"
        let calendarID = (last == "local" || writableCalendars.contains { $0.id == last }) ? last : "local"
        return EventDraft(title: "", start: start, end: start.addingTimeInterval(3600), allDay: true, calendarID: calendarID)
    }

    func draft(for item: CalItem) -> EventDraft? {
        guard item.editable else { return nil }
        if item.id.hasPrefix("local:") {
            let localID = String(item.id.dropFirst(6).split(separator: "-").dropLast().joined(separator: "-"))
            guard let ev = planner.events.first(where: { $0.id == localID }) else { return nil }
            let end = ev.allDay ? cal.date(byAdding: .day, value: -1, to: ev.end)! : ev.end
            return EventDraft(itemID: item.id, localID: ev.id, title: ev.title, start: ev.start, end: max(end, ev.start), allDay: ev.allDay, calendarID: "local",
                              location: ev.location ?? "", notes: ev.notes ?? "")
        }
        guard let ev = ekCache[item.id], let s = ev.startDate, let e = ev.endDate else { return nil }
        var end = e
        if ev.isAllDay { end = cal.startOfDay(for: e.addingTimeInterval(-1)) }   // show the last day, not the day after
        return EventDraft(itemID: item.id, isApple: true, title: ev.title ?? "", start: s, end: end, allDay: ev.isAllDay,
                          calendarID: ev.calendar.calendarIdentifier, readOnly: !ev.calendar.allowsContentModifications,
                          ekEventID: ev.eventIdentifier, occurrence: s, location: ev.location ?? "", notes: ev.notes ?? "")
    }

    /// The Apple Calendar occurrence a draft is editing, found again even if the calendar was rebuilt
    /// (a new year on screen, midnight) while the editor was open.
    private func appleEvent(for d: EventDraft) -> EKEvent? {
        if let id = d.itemID, let ev = ekCache[id] { return ev }
        guard let eid = d.ekEventID, let base = eventStore.event(withIdentifier: eid) else { return nil }
        guard base.hasRecurrenceRules, let when = d.occurrence else { return base }
        let day = cal.startOfDay(for: when)
        let found = eventStore.events(matching: eventStore.predicateForEvents(
            withStart: day, end: cal.date(byAdding: .day, value: 1, to: day)!, calendars: [base.calendar]))
        return found.first { $0.eventIdentifier == eid && $0.startDate == when } ?? found.first { $0.eventIdentifier == eid }
    }

    func saveEvent(_ d: EventDraft) {
        var s = d.start, e = max(d.end, d.start)
        if d.allDay { s = cal.startOfDay(for: s); e = cal.startOfDay(for: e) }
        let title = d.title.trimmingCharacters(in: .whitespaces).isEmpty ? "New event" : d.title.trimmingCharacters(in: .whitespaces)
        UserDefaults.standard.set(d.calendarID, forKey: "lastEventCalendar")

        if d.calendarID == "local" {
            if d.isApple, let old = appleEvent(for: d) { try? eventStore.remove(old, span: .thisEvent, commit: true) }
            // All-day local events store the day after the last day as the end, like Apple Calendar does.
            let storedEnd = d.allDay ? cal.date(byAdding: .day, value: 1, to: e)! : e
            let ev = LocalEvent(id: d.localID ?? UUID().uuidString, title: title, start: s, end: storedEnd, allDay: d.allDay,
                                location: Self.text(d.location), notes: Self.text(d.notes))
            if let i = planner.events.firstIndex(where: { $0.id == ev.id }) { planner.events[i] = ev } else { planner.events.append(ev) }
            savePlanner()
        } else {
            guard calendarStatus == .fullAccess, let target = eventStore.calendar(withIdentifier: d.calendarID) else { return }
            let ev: EKEvent
            if d.isApple {
                // Never turn an edit into a second copy: if the event is gone, leave it gone.
                guard let existing = appleEvent(for: d) else { NSLog("Big Desktop Calendar: the event being edited no longer exists"); rebuild(); return }
                ev = existing
            } else {
                ev = EKEvent(eventStore: eventStore)
            }
            ev.calendar = target
            ev.title = title
            ev.isAllDay = d.allDay
            ev.startDate = s
            ev.endDate = e
            ev.location = Self.text(d.location)
            ev.notes = Self.text(d.notes)
            do {
                try eventStore.save(ev, span: .thisEvent, commit: true)
                if let localID = d.localID { planner.events.removeAll { $0.id == localID }; savePlanner() }
            } catch {
                NSLog("Big Desktop Calendar: couldn't save event: \(error)")
            }
        }
        rebuild()
    }

    func deleteEvent(_ d: EventDraft) {
        if let localID = d.localID {
            planner.events.removeAll { $0.id == localID }
            savePlanner()
        } else if d.isApple, let ev = appleEvent(for: d) {
            try? eventStore.remove(ev, span: .thisEvent, commit: true)
        }
        rebuild()
    }

    // MARK: Pinned files

    func attachments(for date: Date) -> [URL] {
        (planner.attachments[key(for: date)] ?? []).map { URL(fileURLWithPath: $0) }
    }

    func attach(_ urls: [URL], to date: Date) {
        let k = key(for: date)
        var list = planner.attachments[k] ?? []
        for u in urls where !list.contains(u.path) { list.append(u.path) }
        planner.attachments[k] = list
        savePlanner()
    }

    func detach(_ url: URL, from date: Date) {
        let k = key(for: date)
        planner.attachments[k]?.removeAll { $0 == url.path }
        if planner.attachments[k]?.isEmpty == true { planner.attachments[k] = nil }
        savePlanner()
    }

    // MARK: Search

    private func updateSearch() {
        let q = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else {
            if !searchMatches.isEmpty { searchMatches = [] }
            return
        }
        var found = Set<String>()
        for (k, items) in dayItems where items.contains(where: { $0.title.lowercased().contains(q) }) { found.insert(k) }
        for (k, text) in notes where text.lowercased().contains(q) { found.insert(k) }
        searchMatches = found
    }

    // MARK: Apple Calendar

    func requestCalendarAccess() {
        guard !inMemory else { return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined:
            Task {
                _ = try? await eventStore.requestFullAccessToEvents()
                rebuild()
            }
        case .denied, .restricted, .writeOnly:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
        default:
            rebuild()
        }
    }

    func setCalendar(_ id: String, selected: Bool) {
        if selected { selectedCalendarIDs.insert(id) } else { selectedCalendarIDs.remove(id) }
        UserDefaults.standard.set(Array(selectedCalendarIDs), forKey: "selectedCalendarIDs")
        rebuild()
    }

    var effectiveWriteCalendarID: String? {
        writeCalendarID ?? eventStore.defaultCalendarForNewEvents?.calendarIdentifier
    }

    private var writeCalendar: EKCalendar? {
        writeCalendarID.flatMap { eventStore.calendar(withIdentifier: $0) } ?? eventStore.defaultCalendarForNewEvents
    }

    /// Creates or updates an all-day event and returns its identifier.
    private func upsertEvent(id: String?, title: String, notes: String?, location: String? = nil, start: Date, end: Date) -> String? {
        guard calendarStatus == .fullAccess else { return nil }
        let ev: EKEvent
        if let id {
            // Moved to another calendar or deleted in Apple Calendar: stop syncing instead of making a copy.
            guard let existing = eventStore.event(withIdentifier: id) else { return nil }
            ev = existing
        } else {
            guard let target = writeCalendar else { return nil }
            ev = EKEvent(eventStore: eventStore)
            ev.calendar = target
        }
        ev.title = title
        ev.notes = notes
        ev.location = location
        ev.isAllDay = true
        ev.startDate = cal.startOfDay(for: start)
        ev.endDate = cal.startOfDay(for: end)
        do {
            try eventStore.save(ev, span: .thisEvent, commit: true)
            return ev.eventIdentifier
        } catch {
            NSLog("Big Desktop Calendar: couldn't save event: \(error)")
            return nil
        }
    }

    private func deleteEvent(_ id: String) {
        guard calendarStatus == .fullAccess, let ev = eventStore.event(withIdentifier: id) else { return }
        try? eventStore.remove(ev, span: .thisEvent, commit: true)
    }

    // MARK: .ics files

    func importICSFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ics") ?? .data]
        panel.allowsMultipleSelection = true
        panel.message = "Choose calendar files (.ics) to add to Big Desktop Calendar"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { continue }
            let parsed = ICS.parse(text)
            let id = UUID().uuidString
            let color = ((importSources.map(\.colorIndex).max() ?? -1) + 1) % importPalette.count
            importSources.append(ImportSource(id: id, name: url.deletingPathExtension().lastPathComponent, colorIndex: color, count: parsed.count))
            importedEvents += parsed.map { ImportedEvent(title: $0.title, start: $0.start, end: $0.end, allDay: $0.allDay, sourceID: id) }
        }
        save(ImportFile(sources: importSources, events: importedEvents), "imported.json")
        rebuild()
    }

    func removeSource(_ id: String) {
        importSources.removeAll { $0.id == id }
        importedEvents.removeAll { $0.sourceID == id }
        save(ImportFile(sources: importSources, events: importedEvents), "imported.json")
        rebuild()
    }

    // MARK: Building everything the grid draws

    private static func order(_ a: CalItem, _ b: CalItem) -> Bool {
        if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
        return (a.time ?? a.start) < (b.time ?? b.start)
    }

    func rebuild() {
        guard !applyingBoard else { return }
        calendarStatus = inMemory ? .denied : EKEventStore.authorizationStatus(for: .event)
        ekCache = [:]
        var chosen: [EKCalendar] = []
        if calendarStatus == .fullAccess {
            let all = eventStore.calendars(for: .event)
            availableCalendars = all
                .map { CalendarChoice(id: $0.calendarIdentifier, title: $0.title, source: $0.source?.title ?? "Other",
                                      color: Color(nsColor: $0.color), writable: $0.allowsContentModifications) }
                .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
            chosen = all.filter { selectedCalendarIDs.contains($0.calendarIdentifier) }
        } else {
            availableCalendars = []
        }

        guard let yearStart = cal.date(from: DateComponents(year: year, month: 1, day: 1)),
              let yearEnd = cal.date(byAdding: .year, value: 1, to: yearStart) else { return }
        let lastDay = cal.date(byAdding: .day, value: -1, to: yearEnd)!
        let items = buildItems(from: yearStart, to: yearEnd, calendars: chosen)

        var perDay: [String: [CalItem]] = [:]
        var tags: [String: Color] = [:]
        for item in items {
            var d = max(item.start, yearStart)
            while d <= min(item.end, lastDay) {
                let k = key(for: d)
                perDay[k, default: []].append(item)
                if item.kind == .block, tags[k] == nil { tags[k] = item.color }
                d = cal.date(byAdding: .day, value: 1, to: d)!
            }
        }
        for k in perDay.keys { perDay[k]!.sort(by: Self.order) }
        dayItems = perDay
        dayTag = tags
        rows = (1...12).map { buildRow($0, items: items) }

        let t0 = cal.startOfDay(for: today)
        let soon = buildItems(from: t0, to: cal.date(byAdding: .day, value: 7, to: t0)!, calendars: chosen)
        agenda = (0..<7).map { i in
            let d = cal.date(byAdding: .day, value: i, to: t0)!
            return AgendaDay(id: key(for: d), date: d, items: soon.filter { $0.start <= d && $0.end >= d }.sorted(by: Self.order))
        }
        updateSearch()
    }

    private func buildItems(from start: Date, to end: Date, calendars: [EKCalendar]) -> [CalItem] {
        var out: [CalItem] = []
        var seen = Set<String>()   // the same event synced into several calendars shows once

        @discardableResult
        func push(_ idBase: String, _ title: String, _ s: Date, _ e: Date, _ allDay: Bool, _ color: Color, editable: Bool = false,
                  location: String? = nil, details: String? = nil) -> String? {
            guard seen.insert("\(title)|\(s.timeIntervalSince1970)|\(allDay)").inserted else { return nil }
            let first = cal.startOfDay(for: s)
            let last = max(first, cal.startOfDay(for: e > s ? e.addingTimeInterval(-1) : e))   // a backwards end can't flip it
            let spans = first != last
            var item = CalItem(id: "\(idBase)-\(s.timeIntervalSince1970)",
                               kind: (allDay || spans) ? .allDay : .timed,
                               title: title, start: first, end: last,
                               time: allDay ? nil : s,
                               timeText: allDay ? nil : Self.timeFormatter.string(from: s),
                               color: color)
            item.editable = editable
            item.location = Self.text(location ?? "")
            item.details = Self.text(details ?? "")
            out.append(item)
            return item.id
        }

        for ev in planner.events where ev.end >= start && ev.start < end {
            push("local:\(ev.id)", ev.title, ev.start, ev.end, ev.allDay, localEventColor, editable: true, location: ev.location, details: ev.notes)
        }

        for (k, text) in notes {
            guard let d = date(fromKey: k), d >= start, d < end else { continue }
            let line = firstLine(text)
            if !line.isEmpty {
                out.append(CalItem(id: "note-\(k)", kind: .note, title: line, start: d, end: d, time: nil, timeText: nil, color: .clear))
            }
        }

        for b in planner.blocks {
            guard let s = date(fromKey: b.start), var e = date(fromKey: b.end) else { continue }
            if b.style == "birthday" { e = s }   // a birthday is one day
            guard e >= start, s < end else { continue }
            let t = tag(b.tagID)
            var item = CalItem(id: "block-\(b.id)", kind: .block,
                               title: b.title.isEmpty ? (t?.displayName ?? L("Sticker")) : b.title,
                               start: s, end: e, time: nil, timeText: nil,
                               color: styleColor(b.style) ?? t?.color ?? tagPalette[0])
            item.blockID = b.id
            item.style = b.style
            item.untitled = b.title.isEmpty
            item.location = b.location
            item.details = b.details
            item.insideTime = b.time.flatMap { Self.clockFormatter.date(from: $0) }.map { Self.timeFormatter.string(from: $0) }
            out.append(item)
        }

        if !calendars.isEmpty {
            let synced = Set(planner.noteEventIDs.values).union(planner.blocks.compactMap(\.eventID))
            let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: calendars)
            for ev in eventStore.events(matching: predicate) {
                guard let s = ev.startDate, let e = ev.endDate, !synced.contains(ev.eventIdentifier ?? "") else { continue }
                if let id = push(ev.calendarItemIdentifier, ev.title ?? "Untitled", s, e, ev.isAllDay, Color(nsColor: ev.calendar.color), editable: true,
                                 location: ev.location, details: ev.notes) {
                    ekCache[id] = ev   // this exact occurrence, for editing
                }
            }
        }

        if showHolidays {
            HolidaySubscriptions.shared.refresh(holidaySource)
            let years = Set([cal.component(.year, from: start), cal.component(.year, from: end.addingTimeInterval(-1))])
            for y in years {
                for holiday in HolidaySubscriptions.shared.stickers(holidaySource, year: y)
                where holiday.date < end && holiday.last >= start {
                    var item = CalItem(id: "holiday-\(holiday.id)", kind: .holiday, title: holiday.name,
                                       start: holiday.date, end: holiday.last,
                                       time: nil, timeText: nil, color: holidayBlue)
                    item.style = "holiday"
                    out.append(item)
                }
            }
        }

        let colors = Dictionary(uniqueKeysWithValues: importSources.map { ($0.id, importPalette[$0.colorIndex % importPalette.count]) })
        for (i, ev) in importedEvents.enumerated() where ev.end >= start && ev.start < end {
            push("ics\(i)", ev.title, ev.start, ev.end, ev.allDay, colors[ev.sourceID] ?? .gray)
        }
        return out
    }

    /// Lays out one month row. Stickers on neighboring days with the same look merge into one strip
    /// (a blank strip carries each day's note written on it). Things that share days split those boxes
    /// evenly from the top; something on its own fills its boxes.
    private func buildRow(_ month: Int, items: [CalItem]) -> MonthRow {
        let first = cal.date(from: DateComponents(year: year, month: month, day: 1))!
        let days = cal.range(of: .day, in: .month, for: first)!.count
        let last = cal.date(byAdding: .day, value: days - 1, to: first)!
        let offset = alignWeekdays ? (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7 : 0
        var row = MonthRow(month: month, first: first, offset: offset, days: days)
        func col(_ d: Date) -> Int { offset + cal.component(.day, from: d) - 1 }

        var segments: [Segment] = []

        // Stickers: neighbors that look the same merge into one strip (birthdays never do); different
        // stickers on the same day share its box.
        var groups: [String: (order: Int, cols: [Int: CalItem])] = [:]
        for item in items where item.kind == .block && item.end >= first && item.start <= last {
            let label = item.untitled ? "" : item.title.lowercased()
            let look = item.style == "birthday" ? item.id : "\(label)|\(item.color.hexString)|\(item.style ?? "")"
            let sc = col(max(item.start, first)), ec = col(min(item.end, last))
            guard sc <= ec else { continue }
            if groups[look] == nil { groups[look] = (groups.count, [:]) }
            for c in sc...ec { groups[look]!.cols[c] = item }
        }
        var noteOnSticker = Set<Int>()
        for group in groups.values.sorted(by: { $0.order < $1.order }) {
            let cols = group.cols.keys.sorted()
            var i = 0
            while i < cols.count {
                var j = i
                while j + 1 < cols.count && cols[j + 1] == cols[j] + 1 { j += 1 }
                let c = cols[i], e = cols[j], item = group.cols[c]!
                var seg = Segment(id: "\(item.id)-\(month)-\(c)", item: item, startCol: c, endCol: e)
                if item.untitled {
                    for k in c...e where !noteOnSticker.contains(k) {
                        let day = cal.date(byAdding: .day, value: k - offset, to: first)!
                        let line = firstLine(notes[key(for: day)] ?? "")
                        if !line.isEmpty { seg.labels.append(DayLabel(col: k, text: line)); noteOnSticker.insert(k) }
                    }
                }
                segments.append(seg)
                i = j + 1
            }
        }

        for item in items where item.kind != .block && item.end >= first && item.start <= last {
            let sc = col(max(item.start, first)), ec = col(min(item.end, last))
            guard sc <= ec else { continue }
            if item.kind == .note && noteOnSticker.contains(sc) { continue }   // already written on its sticker
            segments.append(Segment(id: "\(item.id)-\(month)", item: item, startCol: sc, endCol: ec))
        }

        // Top to bottom in a box: holidays, stickers, notes, all-day events, timed events. Longer first.
        segments.sort { a, b in
            if a.item.kind != b.item.kind { return a.item.kind.rawValue < b.item.kind.rawValue }
            let la = a.endCol - a.startCol, lb = b.endCol - b.startCol
            if la != lb { return la > lb }
            if a.startCol != b.startCol { return a.startCol < b.startCol }
            return (a.item.time ?? a.item.start) < (b.item.time ?? b.item.start)
        }
        var lanes: [[Bool]] = []
        for i in segments.indices {
            var lane = 0
            while lane < lanes.count && lanes[lane][segments[i].startCol...segments[i].endCol].contains(true) { lane += 1 }
            if lane == lanes.count { lanes.append(Array(repeating: false, count: 37)) }
            for k in segments[i].startCol...segments[i].endCol { lanes[lane][k] = true }
            segments[i].lane = lane
        }

        // Group things that touch the same days; each group splits its boxes by how many lanes it needs.
        let order = segments.indices.sorted { segments[$0].startCol < segments[$1].startCol }
        var group: [Int] = []
        var groupEnd = -1
        func close() {
            let n = (group.map { segments[$0].lane }.max() ?? 0) + 1
            for i in group { segments[i].lanes = n }
            group = []
        }
        for i in order {
            if segments[i].startCol > groupEnd && !group.isEmpty { close() }
            group.append(i)
            groupEnd = max(groupEnd, segments[i].endCol)
        }
        if !group.isEmpty { close() }

        row.segments = segments
        return row
    }
}

/// Minimal iCalendar reader: VEVENT title, start, end, all-day. Repeating rules are not expanded.
enum ICS {
    struct Event {
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let rule: String
        let excluded: Set<Int>
    }

    static func parse(_ raw: String) -> [Event] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "")
        var results: [Event] = []
        var props: [String: (params: [String: String], value: String)] = [:]
        var inEvent = false
        var depth = 0   // nested blocks like VALARM

        for sub in text.split(separator: "\n") {
            let line = String(sub)
            if line == "BEGIN:VEVENT" { inEvent = true; depth = 0; props = [:]; continue }
            if line == "END:VEVENT" {
                inEvent = false
                if let e = build(props) { results.append(e) }
                continue
            }
            guard inEvent else { continue }
            if line.hasPrefix("BEGIN:") { depth += 1; continue }
            if line.hasPrefix("END:") { depth -= 1; continue }
            guard depth == 0, let colon = line.firstIndex(of: ":") else { continue }
            var parts = line[..<colon].split(separator: ";").map(String.init)
            guard !parts.isEmpty else { continue }
            let name = parts.removeFirst().uppercased()
            var params: [String: String] = [:]
            for p in parts {
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
            if name == "EXDATE", let existing = props[name] {
                props[name] = (params, existing.value + "," + line[line.index(after: colon)...])
            } else if props[name] == nil { props[name] = (params, String(line[line.index(after: colon)...])) }
        }
        return results
    }

    private static func build(_ props: [String: (params: [String: String], value: String)]) -> Event? {
        guard props["STATUS"]?.value.uppercased() != "CANCELLED",
              let s = props["DTSTART"], let (start, allDay) = date(s.value, s.params) else { return nil }
        let end = max(start, props["DTEND"].flatMap { date($0.value, $0.params)?.0 }
            ?? (allDay ? Calendar.current.date(byAdding: .day, value: 1, to: start)! : start))
        let title = (props["SUMMARY"]?.value ?? "Untitled")
            .replacingOccurrences(of: "\\n", with: " ").replacingOccurrences(of: "\\N", with: " ")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
        let excluded = (props["EXDATE"]?.value ?? "").split(separator: ",").compactMap { Int($0.prefix(8)) }
        return Event(title: title, start: start, end: end, allDay: allDay,
                     rule: props["RRULE"]?.value ?? "", excluded: Set(excluded))
    }

    private static func date(_ value: String, _ params: [String: String]) -> (Date, Bool)? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if params["VALUE"] == "DATE" || value.count == 8 {
            f.dateFormat = "yyyyMMdd"
            f.timeZone = .current
            return f.date(from: String(value.prefix(8))).map { ($0, true) }
        }
        if value.hasSuffix("Z") {
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            f.timeZone = TimeZone(identifier: "UTC")
        } else {
            f.dateFormat = "yyyyMMdd'T'HHmmss"
            f.timeZone = params["TZID"].flatMap(TimeZone.init(identifier:)) ?? .current
        }
        return f.date(from: value).map { ($0, false) }
    }
}

// MARK: - Whitespace board bridge

extension CalendarStore {
    /// Load a board element's payload into the store (in-memory mode).
    func applyBoardPayload(_ p: CalendarPayload) {
        applyingBoard = true
        holidaySource = p.holidaySource
        calendarName = p.calendarName
        alignWeekdays = p.alignWeekdays
        crossOffPast = p.crossOffPast
        showHolidays = p.showHolidays
        showCountdowns = p.showCountdowns
        showProgress = p.showProgress
        showAgenda = p.showAgenda
        showStickies = p.showStickies
        heatmap = p.heatmap
        backgroundOpacity = min(1, max(0, p.backgroundOpacity))
        inkMode = ["auto", "dark", "light"].contains(p.inkMode) ? p.inkMode : "auto"
        theme = p.theme
        year = p.year
        notes = p.notes
        planner = p.planner
        applyingBoard = false
        rebuild()
    }

    /// Everything worth keeping about this store, ready to be written onto the element.
    func boardPayload() -> CalendarPayload {
        var p = CalendarPayload()
        p.calendarName = calendarName
        p.alignWeekdays = alignWeekdays
        p.crossOffPast = crossOffPast
        p.holidaySource = holidaySource
        p.showHolidays = showHolidays
        p.showCountdowns = showCountdowns
        p.showProgress = showProgress
        p.showAgenda = showAgenda
        p.showStickies = showStickies
        p.heatmap = heatmap
        p.backgroundOpacity = backgroundOpacity
        p.inkMode = inkMode
        p.theme = theme
        p.year = year
        p.notes = notes
        p.planner = planner
        return p
    }
}
