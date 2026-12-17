import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Pointer state lives here so moving the mouse only redraws the highlight layer.
@Observable
final class GridInteraction {
    var hover: Date?
    var dragStart: Date?
    var dragEnd: Date?
    var dropTarget: Date?
}

/// Where everything sits: optional weekday header, then (Q1) Jan Feb Mar (Q2) Apr …
/// 31 columns when dates line up, 37 when weekends line up.
struct GridLayout {
    let size: CGSize
    let s: CGFloat
    var columns = 31
    var header = false
    var quarters = true

    var labelW: CGFloat { 54 * s }
    var headerH: CGFloat { header ? 16 * s : 0 }
    var quarterH: CGFloat { quarters ? 11 * s : 0 }
    var colW: CGFloat { (size.width - labelW) / CGFloat(columns) }
    var rowH: CGFloat { (size.height - headerH - quarterH * 4) / 12 }
    var numberH: CGFloat { 15 * s }
    var laneH: CGFloat { 11.5 * s }
    var maxLanes: Int { max(0, Int((rowH - numberH - 2 * s) / laneH)) }
    /// Room in a box below its date number.
    var available: CGFloat { rowH - numberH - 2 * s }
    /// How many of a group's lanes fit, and how tall each one is: one thing fills the box.
    func slot(_ lanes: Int) -> (visible: Int, height: CGFloat) {
        let v = max(1, min(lanes, max(1, maxLanes)))
        return (v, available / CGFloat(v))
    }

    func rowY(_ m: Int) -> CGFloat { headerH + quarterH * CGFloat((m - 1) / 3 + 1) + rowH * CGFloat(m - 1) }
    func quarterY(_ q: Int) -> CGFloat { headerH + CGFloat(q) * (quarterH + 3 * rowH) }
    func colX(_ c: Int) -> CGFloat { labelW + colW * CGFloat(c) }
    func cellRect(_ m: Int, _ c: Int) -> CGRect { CGRect(x: colX(c), y: rowY(m), width: colW, height: rowH) }

    func hit(_ p: CGPoint) -> (m: Int, c: Int)? {
        guard p.x >= labelW, p.x < size.width else { return nil }
        let c = min(columns - 1, max(0, Int((p.x - labelW) / colW)))
        for m in 1...12 where p.y >= rowY(m) && p.y < rowY(m) + rowH { return (m, c) }
        return nil
    }
}

struct YearGrid: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let s: CGFloat
    let onOpenDay: (Date) -> Void
    let onOpenBlock: (String) -> Void
    let onNewBlock: (Date, Date) -> Void
    @State private var ia = GridInteraction()

    var body: some View {
        GeometryReader { g in
            let L = GridLayout(size: g.size, s: s, columns: store.columns, header: store.alignWeekdays, quarters: theme.quarterRules)
            ZStack(alignment: .topLeading) {
                GridBackground(store: store, theme: theme, L: L)
                GridHighlights(ia: ia, store: store, theme: theme, L: L)
                GridLabels(store: store, theme: theme, L: L)
                if !store.heatmap {
                    GridBars(store: store, theme: theme, L: L, onOpenDay: onOpenDay, onOpenBlock: onOpenBlock)
                }
                GridMarks(store: store, theme: theme, L: L)
                if !store.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    GridSearch(store: store, theme: theme, L: L)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                var d: Date?
                if case .active(let p) = phase { d = locate(p, L) }
                if ia.hover != d { ia.hover = d }
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { v in
                        if ia.dragStart == nil { ia.dragStart = locate(v.startLocation, L) }
                        if let d = locate(v.location, L), ia.dragEnd != d { ia.dragEnd = d }
                    }
                    .onEnded { _ in
                        defer { ia.dragStart = nil; ia.dragEnd = nil }
                        guard let a = ia.dragStart else { return }
                        let b = ia.dragEnd ?? a
                        let (lo, hi) = a <= b ? (a, b) : (b, a)
                        if lo == hi { onOpenDay(lo) } else { onNewBlock(lo, hi) }
                    }
            )
            .onTapGesture(count: 1, coordinateSpace: .local) { p in
                if let d = locate(p, L) { onOpenDay(d) }
            }
            .onDrop(of: [.fileURL, .plainText], delegate: FileDropDelegate(ia: ia, locate: { locate($0, L) }, onDrop: { date, urls in
                store.attach(urls, to: date)
            }, onSticker: { date, payload in
                if payload.hasPrefix("bigcal-sticker:") { store.placeSticker(String(payload.dropFirst(15)), on: date) }
                else if payload.hasPrefix("bigcal-special:") {
                    let style = String(payload.dropFirst(15))
                    let id = store.placeSpecialSticker(style, on: date)
                    if style != "misogiGold" { onOpenBlock(id) }   // write the name / the goal on it
                }
                else if payload.hasPrefix("bigcal-holiday:") {
                    store.placeSpecialSticker("holiday", title: String(payload.dropFirst(15)), on: date)
                }
                else if payload.hasPrefix("bigcal-sticky:") {
                    store.showStickies = true
                    store.addSticky(on: date, colorIndex: min(max(Int(payload.dropFirst(14)) ?? 0, 0), stickyColors.count - 1))
                }
                else if payload.hasPrefix("bigcal-mini:") {
                    let id = String(payload.dropFirst(12))
                    if !store.stickers(on: date).contains(id) { store.toggleSticker(id, on: date) }
                }
            }))
        }
    }

    private func locate(_ p: CGPoint, _ L: GridLayout) -> Date? {
        guard let hit = L.hit(p) else { return nil }
        return store.date(month: hit.m, col: hit.c)
    }
}

// MARK: - Layers

/// Paper, weekend stripes, highlighter, heatmap, search, cross-offs, ruled lines, quarter rules, today.
private struct GridBackground: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let L: GridLayout

    var body: some View {
        let cal = store.cal
        let t0 = cal.startOfDay(for: store.today)
        let todayPos = store.position(of: store.today)
        let rows = store.rows
        Canvas { ctx, _ in
            var ruled = Path()
            var crosses = Path()
            for row in rows {
                for d in 1...row.days {
                    let c = row.offset + d - 1
                    let r = L.cellRect(row.month, c)
                    let tile = r.insetBy(dx: theme.cellInset * L.s, dy: theme.cellInset * L.s)
                    let shape = Path(roundedRect: tile, cornerRadius: theme.cellRadius * L.s, style: .continuous)
                    let date = cal.date(byAdding: .day, value: d - 1, to: row.first)!
                    let k = store.key(for: date)

                    ctx.fill(shape, with: .color(cal.isDateInWeekend(date) ? theme.weekendFill : theme.cellFill))
                    if store.heatmap {
                        let n = store.dayItems[k]?.filter { $0.kind != .holiday }.count ?? 0   // holidays aren't busy
                        if n > 0 { ctx.fill(shape, with: .color(theme.accent.opacity(min(0.85, 0.12 + Double(n) * 0.1)))) }
                    }
                    if store.crossOffPast && date < t0 {
                        let x = r.insetBy(dx: r.width * 0.2, dy: r.height * 0.2)
                        crosses.move(to: x.origin)
                        crosses.addLine(to: CGPoint(x: x.maxX, y: x.maxY))
                        crosses.move(to: CGPoint(x: x.maxX, y: x.minY))
                        crosses.addLine(to: CGPoint(x: x.minX, y: x.maxY))
                    }
                    if theme.cellInset == 0 { ruled.addRect(r) }
                }
            }
            ctx.stroke(crosses, with: .color(theme.ink.opacity(theme.dark ? 0.17 : 0.2)), style: SwiftUI.StrokeStyle(lineWidth: 0.9, lineCap: .round))
            if theme.poster {
                // A printed poster: every box ruled (even Feb 30), with a heavy frame.
                var full = Path()
                for m in 1...12 { for c in 0..<L.columns { full.addRect(L.cellRect(m, c)) } }
                ctx.stroke(full, with: .color(theme.line), lineWidth: 0.9)
                let top = L.rowY(1), bottom = L.rowY(12) + L.rowH
                ctx.stroke(Path(CGRect(x: L.labelW, y: top, width: L.size.width - L.labelW, height: bottom - top)),
                           with: .color(theme.ink), lineWidth: 2)
            } else if theme.cellInset == 0 {
                ctx.stroke(ruled, with: .color(theme.line), lineWidth: 0.75)
            }

            for q in 0..<4 where L.quarters {
                let y = L.quarterY(q) + L.quarterH * 0.55
                var rule = Path()
                rule.move(to: CGPoint(x: L.labelW, y: y))
                rule.addLine(to: CGPoint(x: L.size.width, y: y))
                ctx.stroke(rule, with: .color(theme.ink.opacity(theme.dark ? 0.25 : 0.4)), lineWidth: 1)
            }

            if let pos = todayPos {
                let r = L.cellRect(pos.m, pos.c).insetBy(dx: theme.cellInset * L.s, dy: theme.cellInset * L.s)
                ctx.stroke(Path(roundedRect: r, cornerRadius: theme.cellRadius * L.s), with: .color(theme.accent), lineWidth: 2)
            }

            // Day numbers (and the weekday, when dates line up), drawn in one pass: fast to redraw on theme changes.
            for row in rows {
                for d in 1...row.days {
                    let c = row.offset + d - 1
                    let r = L.cellRect(row.month, c)
                    let date = cal.date(byAdding: .day, value: d - 1, to: row.first)!
                    let isToday = todayPos?.m == row.month && todayPos?.c == c
                    let weekend = cal.isDateInWeekend(date)
                    let origin = CGPoint(x: r.minX + 3.5 * L.s, y: r.minY + 2 * L.s)
                    let number = ctx.resolve(
                        Text(verbatim: "\(d)")
                            .font(theme.number(10.5 * L.s, isToday ? .heavy : .semibold))
                            .foregroundStyle(isToday && theme.todayFilled ? theme.onAccent : (weekend ? theme.weekendInk : theme.ink)))
                    if isToday {
                        let size = number.measure(in: CGSize(width: 200, height: 100))
                        let box = CGRect(x: origin.x - 3 * L.s, y: origin.y - 0.5 * L.s, width: size.width + 6 * L.s, height: size.height + L.s)
                        if theme.todayFilled {
                            ctx.fill(Path(roundedRect: box, cornerRadius: 3 * L.s), with: .color(theme.accent))
                        } else {
                            ctx.stroke(Path(ellipseIn: box.insetBy(dx: -2 * L.s, dy: -2 * L.s)), with: .color(theme.accent), lineWidth: 1.6)
                        }
                    }
                    ctx.draw(number, at: origin, anchor: .topLeading)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The top line of each box: mini stickers after the date number, and on the right "+n" for things that
/// don't fit (or the weekday), plus a paperclip for pinned files.
private struct GridMarks: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let L: GridLayout

    var body: some View {
        let rows = store.rows
        Canvas { ctx, _ in
            for row in rows {
                var hidden = Array(repeating: 0, count: 37)
                if !store.heatmap {
                    for seg in row.segments where seg.lane >= L.slot(seg.lanes).visible {
                        for c in seg.startCol...seg.endCol { hidden[c] += 1 }
                    }
                }
                for d in 1...row.days {
                    let c = row.offset + d - 1
                    let r = L.cellRect(row.month, c)
                    let date = store.cal.date(byAdding: .day, value: d - 1, to: row.first)!
                    let k = store.key(for: date)
                    var stickers = store.planner.stickers[k] ?? []
                    if store.allHabitsDone(on: date) { stickers.insert(habitStarID, at: 0) }   // every habit done: a gold star

                    let numberWidth = ctx.resolve(Text(verbatim: "\(d)").font(theme.number(10.5 * L.s, .heavy)))
                        .measure(in: CGSize(width: 100, height: 40)).width
                    var x = r.maxX - 3 * L.s
                    let top = r.minY + 3 * L.s
                    if hidden[c] > 0 {
                        let more = ctx.resolve(Text(verbatim: "+\(hidden[c])").font(.system(size: 8.5 * L.s, weight: .heavy)).foregroundStyle(theme.accent))
                        ctx.draw(more, at: CGPoint(x: x, y: top), anchor: .topTrailing)
                        x -= more.measure(in: CGSize(width: 60, height: 20)).width + 2 * L.s
                    } else if !L.header {
                        let wd = ctx.resolve(Text(store.weekdayShort(date)).font(theme.number(7 * L.s, .semibold)).foregroundStyle(theme.inkSoft))
                        let w = wd.measure(in: CGSize(width: 60, height: 20)).width
                        if stickers.isEmpty {   // minis get the room when there are any
                            ctx.draw(wd, at: CGPoint(x: x, y: top), anchor: .topTrailing)
                            x -= w + 2 * L.s
                        }
                    }
                    if (store.planner.attachments[k]?.count ?? 0) > 0 {
                        var clip = ctx.resolve(Image(systemName: "paperclip"))
                        clip.shading = .color(theme.inkSoft)
                        ctx.draw(clip, in: CGRect(x: x - 8 * L.s, y: top - 0.5 * L.s, width: 8 * L.s, height: 9 * L.s))
                        x -= 10 * L.s
                    }

                    let size = min(11 * L.s, r.width * 0.26)
                    let startX = r.minX + 3.5 * L.s + numberWidth + 4 * L.s
                    let fit = max(0, Int((x - startX - size) / (size * 0.8)) + 1)
                    for (i, id) in stickers.prefix(min(3, fit)).enumerated() {
                        guard let kind = id == habitStarID ? habitStarKind : stickerKinds.first(where: { $0.id == id }) else { continue }
                        let spot = CGRect(x: startX + CGFloat(i) * size * 0.8, y: r.minY + 2.5 * L.s, width: size, height: size)
                        ctx.fill(Path(ellipseIn: spot), with: .color(kind.color))
                        ctx.stroke(Path(ellipseIn: spot), with: .color(.white.opacity(0.9)), lineWidth: 0.75)
                        let glyph = ctx.resolve(Text(Image(systemName: kind.symbol)).font(.system(size: size * 0.5, weight: .heavy)).foregroundStyle(kind.symbolColor))
                        ctx.draw(glyph, at: CGPoint(x: spot.midX, y: spot.midY), anchor: .center)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Hover, drag selection, and file-drop target.
/// Searching: everything that doesn't match fades back (stickers and writing included), matches get a ring.
private struct GridSearch: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let L: GridLayout

    var body: some View {
        let rows = store.rows, matches = store.searchMatches
        return Canvas { ctx, _ in
            var dim = Path(), rings = Path()
            for row in rows {
                for c in 0..<L.columns {   // every box, so the blank ones (Feb 30) fade too
                    let r = L.cellRect(row.month, c)
                    let d = c - row.offset + 1
                    guard d >= 1 && d <= row.days else { dim.addRect(r); continue }
                    let date = store.cal.date(byAdding: .day, value: d - 1, to: row.first)!
                    if matches.contains(store.key(for: date)) {
                        rings.addRoundedRect(in: r.insetBy(dx: 1.5, dy: 1.5), cornerSize: CGSize(width: 3 * L.s, height: 3 * L.s))
                    } else {
                        dim.addRect(r)
                    }
                }
            }
            ctx.fill(dim, with: .color(theme.dim))
            ctx.stroke(rings, with: .color(theme.accent), lineWidth: 2.5 * L.s)
        }
        .allowsHitTesting(false)
    }
}

private struct GridHighlights: View {
    let ia: GridInteraction
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let L: GridLayout

    var body: some View {
        let hover = ia.hover, a = ia.dragStart, b = ia.dragEnd, drop = ia.dropTarget
        var marks: [(CGRect, Color)] = []
        if let hover, a == nil, let p = store.position(of: hover) {
            marks.append((L.cellRect(p.m, p.c), theme.ink.opacity(0.07)))
        }
        if let a, let b {
            var d = min(a, b)
            while d <= max(a, b) {
                if let p = store.position(of: d) { marks.append((L.cellRect(p.m, p.c), theme.accent.opacity(0.3))) }
                d = store.cal.date(byAdding: .day, value: 1, to: d)!
            }
        }
        if let drop, let p = store.position(of: drop) {
            marks.append((L.cellRect(p.m, p.c), theme.accent.opacity(0.4)))
        }
        return Canvas { ctx, _ in
            for (r, color) in marks {
                let tile = r.insetBy(dx: theme.cellInset * L.s, dy: theme.cellInset * L.s)
                ctx.fill(Path(roundedRect: tile, cornerRadius: theme.cellRadius * L.s), with: .color(color))
            }
        }
        .allowsHitTesting(false)
    }
}

private struct GridLabels: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let L: GridLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            if L.header {
                ForEach(0..<L.columns, id: \.self) { c in
                    let w = store.weekdayLetter(column: c)
                    Text(w.letter)
                        .font(theme.number(9 * L.s, .bold))
                        .foregroundStyle(w.weekend ? theme.weekendInk : theme.inkSoft)
                        .frame(width: L.colW, height: L.headerH)
                        .offset(x: L.colX(c))
                }
            }
            if L.quarters {
                ForEach(0..<4, id: \.self) { q in
                    Text("Q\(q + 1)")
                        .font(theme.label(9.5 * L.s, .heavy))
                        .foregroundStyle(theme.inkSoft)
                        .frame(width: L.labelW, height: L.quarterH, alignment: .leading)
                        .offset(y: L.quarterY(q))
                }
            }
            ForEach(store.rows, id: \.month) { row in
                Text(store.monthSymbol(row.month))
                    .font(theme.month(14 * L.s))
                    .tracking((theme.display == nil ? 0.5 : 0) * L.s)
                    .foregroundStyle(store.isCurrentMonth(row.month) ? theme.accent : theme.ink)
                    .frame(width: L.labelW, height: L.rowH, alignment: .leading)
                    .offset(y: L.rowY(row.month))
            }
        }
        .allowsHitTesting(false)
    }
}

private struct GridBars: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let L: GridLayout
    let onOpenDay: (Date) -> Void
    let onOpenBlock: (String) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(store.rows, id: \.month) { row in
                ForEach(row.segments.filter { $0.lane < L.slot($0.lanes).visible }) { seg in
                    let slot = L.slot(seg.lanes)
                    let inset = max(1, theme.cellInset) * L.s + 1
                    let x = L.colX(seg.startCol) + inset
                    let w = CGFloat(seg.endCol - seg.startCol + 1) * L.colW - inset * 2
                    let y = L.rowY(row.month) + L.numberH + CGFloat(seg.lane) * slot.height
                    let h = slot.height - 1.5 * L.s
                    SegmentView(seg: seg, theme: theme, s: L.s, height: max(0, h), colW: L.colW)
                        .frame(width: max(0, w), height: max(0, h))
                        .contentShape(Rectangle())
                        .onTapGesture { p in
                            // A strip across days opens the day that was clicked, not its first day.
                            let c = min(seg.endCol, seg.startCol + max(0, Int((p.x + inset) / L.colW)))
                            if let id = seg.item.blockID { onOpenBlock(id) }
                            else if let d = store.date(month: row.month, col: c) { onOpenDay(d) }
                        }
                        .help(seg.item.timeText.map { "\($0)  \(seg.item.title)" } ?? seg.item.title)
                        .offset(x: x, y: y)
                }
            }
        }
    }
}

/// Text that grows to fill its space and shrinks to fit it.
private func fitted(_ text: String, font: (CGFloat) -> Font, height: CGFloat, s: CGFloat, color: Color,
                    align: TextAlignment = .center, frame: Alignment = .center) -> some View {
    let lines = height >= 40 * s ? 3 : (height >= 24 * s ? 2 : 1)
    let size = min(lines > 1 ? height / CGFloat(lines) * 0.9 : height * 0.68, 28 * s)
    return Text(text)
        .font(font(max(6, size)))
        .foregroundStyle(color)
        .lineLimit(lines)
        .minimumScaleFactor(0.2)
        .multilineTextAlignment(align)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: frame)
}

/// One thing in a box (or a strip across boxes): a sticker, holiday, birthday, Misogi, note, or event.
struct SegmentView: View {
    let seg: Segment
    let theme: Theme
    let s: CGFloat
    let height: CGFloat
    let colW: CGFloat

    var body: some View {
        let item = seg.item
        switch item.kind {
        case .holiday:
            HolidayStrip(title: item.title, s: s, height: height)
        case .block:
            StickerStripView(seg: seg, s: s, height: height, colW: colW)
        case .note:
            fitted(item.title, font: { theme.note($0) }, height: height, s: s, color: theme.marker, align: .leading, frame: .topLeading)
                .padding(.horizontal, 1 * s)
        case .allDay:
            fitted(item.title, font: { .system(size: $0, weight: .semibold) }, height: height, s: s, color: theme.marker)
                .padding(.horizontal, 3 * s)
                .background(RoundedRectangle(cornerRadius: 2.5 * s).fill(item.color.opacity(theme.dark ? 0.45 : 0.28)))
        case .timed:
            HStack(spacing: 2 * s) {
                Circle().fill(item.color).frame(width: min(5 * s, height * 0.4), height: min(5 * s, height * 0.4))
                fitted((item.timeText.map { $0 + " " } ?? "") + item.title, font: { .system(size: $0, weight: .medium) },
                       height: height, s: s, color: theme.marker, align: .leading, frame: .leading)
            }
            .padding(.leading, 1 * s)
        }
    }
}

/// The blue holiday sticker: white bold condensed caps.
struct HolidayStrip: View {
    let title: String
    let s: CGFloat
    let height: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 2.5 * s, style: .continuous)
            .fill(holidayBlue)
            .shadow(color: .black.opacity(0.18), radius: 0.8 * s, y: 0.8 * s)
            .overlay {
                fitted(title, font: { .custom("DINCondensed-Bold", size: $0 * 1.15) }, height: height, s: s, color: .white)
                    .padding(.horizontal, 2 * s)
                    .padding(.top, 1 * s)
            }
    }
}

/// A sticker strip: solid color, a little raised, Sharpie writing that fills it.
/// Birthday strips carry a cake; Misogi strips carry the seal.
struct StickerStripView: View {
    let seg: Segment
    let s: CGFloat
    let height: CGFloat
    let colW: CGFloat

    var body: some View {
        let item = seg.item
        let title = item.untitled ? "" : item.title
        let ink = item.color.markerOnTop
        switch item.style {
        case "holiday":
            HolidayStrip(title: title, s: s, height: height)
        case "misogi", "misogiGold":
            HStack(spacing: 3 * s) {
                MisogiSeal(gold: item.style == "misogiGold", size: min(height, colW - 4 * s))
                if !title.isEmpty && title.uppercased() != "MISOGI" {
                    fitted(title, font: { .custom(sharpieFont, size: $0) }, height: height, s: s, color: markerInk, align: .leading, frame: .leading)
                }
            }
            .padding(.horizontal, 1 * s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 3 * s).fill(item.color.opacity(0.14)))
        default:
            RoundedRectangle(cornerRadius: 3 * s, style: .continuous)
                .fill(item.color)
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: 3 * s, style: .continuous).fill(.white.opacity(0.2)).frame(height: max(1, height * 0.1))
                }
                .shadow(color: .black.opacity(0.22), radius: 1.2 * s, x: 0, y: 1 * s)
                .overlay {
                    HStack(spacing: 2 * s) {
                        if !title.isEmpty {
                            fitted(title, font: { .custom(sharpieFont, size: $0) }, height: height, s: s, color: ink)
                        } else if item.style == "birthday" {
                            Image(systemName: "birthday.cake.fill")   // no name yet: the cake fills the sticker
                                .font(.system(size: min(height * 0.5, 14 * s), weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.horizontal, 3 * s)
                }
                .overlay(alignment: .topTrailing) {
                    // A named birthday: the name gets the room, a little cake sits in the corner.
                    if item.style == "birthday" && !title.isEmpty {
                        Image(systemName: "birthday.cake.fill")
                            .font(.system(size: min(height * 0.24, 8 * s), weight: .bold))
                            .foregroundStyle(.white.opacity(0.95))
                            .padding(2 * s)
                    }
                }
                .overlay(alignment: .topLeading) {
                    // A blank strip carries each day's note, written right on it.
                    ForEach(seg.labels, id: \.col) { label in
                        fitted(label.text, font: { .custom(sharpieFont, size: $0) }, height: height, s: s, color: ink)
                            .padding(.horizontal, 2 * s)
                            .frame(width: max(0, colW - 4 * s), height: height)
                            .offset(x: CGFloat(label.col - seg.startCol) * colW)
                    }
                }
        }
    }
}

/// The Misogi seal: one big goal for the year. Blue = planned, gold = achieved.
struct MisogiSeal: View {
    let gold: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(gold ? misogiGold : misogiBlue)
            Circle().strokeBorder(.white.opacity(0.85), lineWidth: max(0.8, size * 0.05)).padding(size * 0.08)
            VStack(spacing: 0) {
                Image(systemName: "star.fill").font(.system(size: size * 0.32, weight: .bold))
                Text("MISOGI").font(.custom("DINCondensed-Bold", size: size * 0.2)).fixedSize()
            }
            .foregroundStyle(.white)
        }
        .frame(width: max(0, size), height: max(0, size))
        .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
    }
}

// MARK: - Dropping files onto a day

struct FileDropDelegate: DropDelegate {
    let ia: GridInteraction
    let locate: (CGPoint) -> Date?
    let onDrop: (Date, [URL]) -> Void
    var onSticker: (Date, String) -> Void = { _, _ in }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL, .plainText]) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let d = locate(info.location)
        if ia.dropTarget != d { ia.dropTarget = d }
        return DropProposal(operation: d == nil ? .forbidden : .copy)
    }

    func dropExited(info: DropInfo) { ia.dropTarget = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { ia.dropTarget = nil }
        guard let date = locate(info.location) else { return false }
        if !info.hasItemsConforming(to: [.fileURL]) {
            for provider in info.itemProviders(for: [.plainText]) {
                _ = provider.loadObject(ofClass: NSString.self) { text, _ in
                    guard let text = text as? String, text.hasPrefix("bigcal-") else { return }
                    Task { @MainActor in onSticker(date, text) }
                }
            }
            return true
        }
        for provider in info.itemProviders(for: [.fileURL]) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in onDrop(date, [url]) }
            }
        }
        return true
    }
}

/// The gold star a day earns when all its habits got done.
let habitStarID = "habit-star"
let habitStarKind = StickerKind(id: habitStarID, name: "Habits done", symbol: "star.fill", color: habitGold)
