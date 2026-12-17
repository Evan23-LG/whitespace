import Foundation
import SwiftUI

/// Only the source identifier travels with a board. A document cannot supply
/// a URL for the app to fetch, or disclose someone's private subscription URL.
enum HolidaySource: String, Codable, CaseIterable {
    case original, china, japan, korea, usa, custom

    var title: String {
        switch self {
        case .original: L("United States · Original")
        case .china: L("China")
        case .japan: L("Japan")
        case .korea: L("South Korea")
        case .usa: L("United States · Apple")
        case .custom: L("Custom subscription")
        }
    }

    var appleURL: URL? {
        let code: String
        switch self {
        case .china: code = "cn_zh"
        case .japan: code = "jp_ja"
        case .korea: code = "kr_ko"
        case .usa: code = "us_en"
        default: return nil
        }
        return URL(string: "https://calendars.icloud.com/holidays/\(code).ics")
    }
}

struct HolidaySticker: Identifiable {
    let name: String
    let date: Date
    let last: Date
    var id: String { "\(date.timeIntervalSinceReferenceDate)-\(name)" }
}

/// Persist calendar days, not timestamps. A change of time zone must not
/// move an all-day sticker to the preceding day.
struct HolidayFeed: Codable, Sendable {
    struct Day: Codable, Hashable, Sendable {
        let year: Int
        let month: Int
        let day: Int
        let title: String
        let duration: Int
    }
    let updated: Date
    let days: [Day]

    func stickers(in year: Int) -> [HolidaySticker] {
        days.compactMap { event in
            guard event.year == year || (event.year == year - 1 && event.duration > 1),
                  let start = gregorian.date(from: DateComponents(year: event.year, month: event.month, day: event.day)),
                  let end = gregorian.date(byAdding: .day, value: event.duration - 1, to: start),
                  gregorian.component(.year, from: end) >= year else { return nil }
            let first = gregorian.date(from: DateComponents(year: year, month: 1, day: 1)) ?? start
            let last = gregorian.date(from: DateComponents(year: year, month: 12, day: 31)) ?? end
            return HolidaySticker(name: event.title, date: max(start, first), last: min(end, last))
        }
    }

    static func parse(_ text: String) throws -> HolidayFeed {
        guard text.contains("BEGIN:VCALENDAR"), text.contains("END:VCALENDAR") else { throw URLError(.cannotParseResponse) }
        var result = Set<Day>()
        let cal = Calendar(identifier: .gregorian)
        for event in ICS.parse(text) where event.allDay && !event.title.isEmpty {
            let duration = max(1, cal.dateComponents([.day], from: event.start, to: event.end).day ?? 1)
            guard duration <= 366 else { continue }
            var rule: [String: String] = [:]
            for field in event.rule.uppercased().split(separator: ";") {
                let pair = field.split(separator: "=", maxSplits: 1)
                if pair.count == 2 { rule[String(pair[0])] = String(pair[1]) }
            }
            let annual = rule["FREQ"] == "YEARLY"
            let count = annual ? min(200, max(1, Int(rule["COUNT"] ?? "") ?? 150)) : 1
            let interval = min(100, max(1, Int(rule["INTERVAL"] ?? "") ?? 1))
            let until = Int((rule["UNTIL"] ?? "").prefix(8)) ?? Int.max
            let first = cal.dateComponents([.year, .month, .day], from: event.start)
            guard let year = first.year, let m = first.month, let d = first.day else { continue }
            let month = Int(rule["BYMONTH"] ?? "") ?? m
            guard (1...12).contains(month) else { continue }
            for i in 0..<count {
                let target = year + i * interval
                var day = Int(rule["BYMONTHDAY"] ?? "") ?? d
                // Apple uses e.g. 2MO for Coming of Age Day and -1MO for Memorial Day.
                if let by = rule["BYDAY"],
                   let index = ["SU","MO","TU","WE","TH","FR","SA"].firstIndex(of: String(by.suffix(2))),
                   let n = Int(by.dropLast(2)) ?? rule["BYSETPOS"].flatMap(Int.init),
                   (1...5).contains(n) || (-5 ... -1).contains(n),
                   let start = cal.date(from: DateComponents(year: target, month: month, day: 1)),
                   let length = cal.range(of: .day, in: .month, for: start)?.count {
                    let offset = (index + 1 - cal.component(.weekday, from: start) + 7) % 7
                    day = 1 + offset + 7 * (n > 0 ? n - 1 : (length - 1 - offset) / 7 + n + 1)
                }
                guard (1...31).contains(day), let date = cal.date(from: DateComponents(year: target, month: month, day: day)),
                      cal.component(.month, from: date) == month else { continue }
                let key = target * 10000 + month * 100 + day
                if key > until { break }
                guard date >= event.start, !event.excluded.contains(key) else { continue }
                result.insert(Day(year: target, month: month, day: day, title: event.title, duration: duration))
                guard result.count <= 20000 else { throw URLError(.dataLengthExceedsMaximum) }
            }
        }
        guard !result.isEmpty else { throw URLError(.cannotParseResponse) }
        let days = result.sorted { ($0.year, $0.month, $0.day, $0.title) < ($1.year, $1.month, $1.day, $1.title) }
        return HolidayFeed(updated: Date(), days: days)
    }

    static func download(_ url: URL) async throws -> HolidayFeed {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard response.url?.scheme == "https", (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try parse(String(decoding: data, as: UTF8.self))
    }
}

@MainActor
final class HolidaySubscriptions: ObservableObject {
    static let shared = HolidaySubscriptions()
    static let changed = Notification.Name("WhitespaceHolidayFeedChanged")
    @Published private(set) var loading = Set<HolidaySource>()
    @Published private(set) var failed = Set<HolidaySource>()
    private var feeds: [HolidaySource: HolidayFeed] = [:]
    private var attempted: [HolidaySource: Date] = [:]
    private let directory: URL
    private(set) var customURL: URL?

    init(directory: URL = AppPaths.supportDir.appendingPathComponent("HolidayFeeds")) {
        self.directory = directory
        for source in HolidaySource.allCases where source != .original {
            guard let data = try? Data(contentsOf: file(source)),
                  let saved = try? JSONDecoder().decode(Saved.self, from: data) else { continue }
            feeds[source] = saved.feed
            if source == .custom { customURL = saved.customURL }
        }
    }

    private struct Saved: Codable {
        let feed: HolidayFeed
        let customURL: URL?
    }

    private func file(_ source: HolidaySource) -> URL {
        directory.appendingPathComponent(source.rawValue + ".json")
    }

    static func subscriptionURL(_ input: String) -> URL? {
        guard var parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              ["https", "webcal"].contains(parts.scheme?.lowercased() ?? "") else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    func stickers(_ source: HolidaySource, year: Int) -> [HolidaySticker] {
        if source == .original {
            return Holidays.all(in: year).map { HolidaySticker(name: $0.name, date: $0.date, last: $0.date) }
        }
        return feeds[source]?.stickers(in: year) ?? []
    }

    func status(_ source: HolidaySource, year: Int) -> String {
        if loading.contains(source) { return L("Updating holidays…") }
        if failed.contains(source) { return L("Update failed. Cached holidays are unchanged.") }
        guard let feed = feeds[source] else { return L("Choose a public all-day ICS calendar.") }
        if feed.stickers(in: year).isEmpty { return L("No holidays in this feed for the selected year.") }
        return L("Updated %@", feed.updated.formatted(date: .abbreviated, time: .shortened))
    }

    func forgetCustom() {
        guard !loading.contains(.custom) else { return }
        do {
            let path = file(.custom)
            if FileManager.default.fileExists(atPath: path.path) {
                try FileManager.default.removeItem(at: path)
            }
            customURL = nil
            feeds[.custom] = nil
            attempted[.custom] = nil
            failed.remove(.custom)
            NotificationCenter.default.post(name: Self.changed, object: HolidaySource.custom)
        } catch {
            failed.insert(.custom)
        }
    }

    func refresh(_ source: HolidaySource, force: Bool = false, custom: URL? = nil) {
        guard source != .original, !loading.contains(source),
              let url = source.appleURL ?? custom ?? customURL else { return }
        if !force {
            if let date = feeds[source]?.updated, -date.timeIntervalSinceNow < 86400 { return }
            if let last = attempted[source], -last.timeIntervalSinceNow < 900 { return }
        }
        attempted[source] = Date()
        loading.insert(source)
        failed.remove(source)
        Task {
            defer { loading.remove(source) }
            do {
                let feed = try await HolidayFeed.download(url)
                let saved = Saved(feed: feed, customURL: source == .custom ? url : nil)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try JSONEncoder().encode(saved).write(to: file(source), options: .atomic)
                let different = feeds[source]?.days != feed.days
                feeds[source] = feed
                if source == .custom { customURL = url }
                if different { NotificationCenter.default.post(name: Self.changed, object: source) }
            } catch {
                failed.insert(source)
            }
        }
    }
}
