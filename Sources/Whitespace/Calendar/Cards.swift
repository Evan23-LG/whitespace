import MapKit
import SwiftUI

// MARK: - Shared controls

/// A round sticker as it looks on paper: a flat disc with a soft sheen and a bold symbol.
struct MiniStickerBadge: View {
    let kind: StickerKind
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            Circle().fill(kind.color)
            Circle().fill(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0)], startPoint: .top, endPoint: .center))
            Image(systemName: kind.symbol)
                .font(.system(size: size * 0.48, weight: .heavy))
                .foregroundStyle(kind.symbolColor)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.22), radius: max(0.6, size * 0.05), y: max(0.5, size * 0.04))
    }
}

extension View {
    /// The look of the Shift-hover bubbles.
    func peekBubble(_ theme: Theme, width: CGFloat) -> some View {
        padding(16)
            .frame(width: width, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.card))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(theme.dark ? 0.5 : 0.2), radius: 18, y: 8)
    }

    func card(_ theme: Theme, width: CGFloat) -> some View {
        padding(24)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(theme.card))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(theme.dark ? 0.5 : 0.18), radius: 36, y: 14)
    }
}

struct PillButton: View {
    var label: String? = nil
    var icon: String? = nil
    let theme: Theme
    var s: CGFloat = 1
    var active = false
    var prominent = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6 * s) {
                if let icon { Image(systemName: icon) }
                if let label { Text(label) }
            }
            .font(.system(size: 13.5 * s, weight: .semibold))
            .foregroundStyle(prominent || active ? theme.onAccent : theme.ink)
            .padding(.horizontal, (label == nil ? 10 : 14) * s)
            .padding(.vertical, 8 * s)
            .background(Capsule().fill(prominent || active ? theme.accent : theme.ink.opacity(hovering ? 0.14 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct ChipToggle: View {
    let label: String
    let icon: String
    let on: Bool
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.circle.fill" : icon)
                Text(label)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(on ? theme.accent : theme.ink.opacity(0.75))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(on ? theme.accent.opacity(0.14) : theme.field))
            .overlay(Capsule().strokeBorder(on ? theme.accent.opacity(0.5) : theme.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct TagChip: View {
    let tag: Tag
    let selected: Bool
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(tag.color).frame(width: 12, height: 12)
                Text(tag.displayName)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(selected ? tag.color.opacity(0.45) : theme.field))
            .overlay(Capsule().strokeBorder(selected ? theme.ink.opacity(0.35) : theme.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct NewTagChip: View {
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                Text(L("New color"))
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(theme.inkSoft)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay(Capsule().strokeBorder(theme.inkSoft.opacity(0.6), style: SwiftUI.StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Lays chips out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Highlighter color editor

struct TagEditor: View {
    let tagID: String?
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let onDone: (String?) -> Void   // the saved tag's id, or nil if cancelled or deleted
    @State private var name: String
    @State private var color: Color
    @FocusState private var focused: Bool

    init(tagID: String?, store: CalendarStore, theme: Theme, onDone: @escaping (String?) -> Void) {
        self.tagID = tagID
        _store = ObservedObject(wrappedValue: store)
        self.theme = theme
        self.onDone = onDone
        let existing = tagID.flatMap { store.tag($0) }
        _name = State(initialValue: existing?.name ?? "")
        let usedHex = Set(store.planner.tags.map { $0.color.hexString })
        let fresh = tagPresets.first { !usedHex.contains(String(format: "%06X", $0)) } ?? tagPresets[0]
        _color = State(initialValue: existing?.color ?? Color(hex: fresh))
    }

    var body: some View {
        let current = color.hexString
        let used = tagID.map { store.blocksUsing(tag: $0) } ?? 0
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(tagID == nil ? "New sticker color" : "Edit sticker color")
                    .font(theme.title(24)).foregroundStyle(theme.ink)
                Spacer()
                CloseButton(theme: theme) { onDone(nil) }
            }

            TextField(L("Name it, like Client visits or Gym"), text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(theme.ink)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.field))
                .focused($focused)
                .onSubmit(save)

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: L("Color"), theme: theme)
                HStack(spacing: 8) {
                    ForEach(tagPresets, id: \.self) { hex in
                        let selected = current == String(format: "%06X", hex)
                        Button { color = Color(hex: hex) } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.12)))
                                .padding(3)
                                .overlay(Circle().strokeBorder(selected ? theme.ink : .clear, lineWidth: 2))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 10) {
                    ColorPicker("Any color", selection: $color, supportsOpacity: false)
                        .foregroundStyle(theme.ink)
                    Text("#\(current)").font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.inkSoft)
                }
                .font(.system(size: 13, weight: .medium))
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: L("Preview"), theme: theme)
                HStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { i in
                        Rectangle().fill(color.opacity(theme.tagOpacity))
                            .frame(width: 70, height: 40)
                            .overlay(Rectangle().strokeBorder(theme.line, lineWidth: 0.5))
                            .overlay(alignment: .topLeading) {
                                Text("\(14 + i)").font(theme.label(10, .semibold)).foregroundStyle(theme.ink).padding(3)
                            }
                    }
                }
                .overlay(alignment: .leading) {
                    Text(name.isEmpty ? "Highlighter" : name)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(color.prefersDarkText ? markerInk : .white)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .frame(width: 344, height: 13, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.92)))
                        .offset(x: 3, y: 4)
                }
            }

            HStack {
                if let tagID, store.planner.tags.count > 1 {
                    PillButton(label: L("Delete"), icon: "trash", theme: theme) {
                        store.deleteTag(tagID)
                        onDone(nil)
                    }
                    if used > 0 {
                        Text("\(used) block\(used == 1 ? "" : "s") will switch to \(store.planner.tags.first { $0.id != tagID }?.name ?? "another color")")
                            .font(.system(size: 11)).foregroundStyle(theme.inkSoft)
                    }
                }
                Spacer()
                PillButton(label: L("Cancel"), theme: theme) { onDone(nil) }
                PillButton(label: L("Save"), theme: theme, prominent: true, action: save)
            }
        }
        .card(theme, width: 560)
        .onAppear { focused = true }
    }

    private func save() { onDone(store.saveTag(id: tagID, name: name, color: color)) }
}

struct CloseButton: View {
    let theme: Theme
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(theme.ink)
                .frame(width: 28, height: 28)
                .background(Circle().fill(theme.field))
        }
        .buttonStyle(.plain)
    }
}

private struct SectionLabel: View {
    let text: String
    let theme: Theme
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .bold))
            .tracking(1)
            .foregroundStyle(theme.inkSoft)
    }
}

struct ItemRow: View {
    let item: CalItem
    let theme: Theme
    var size: CGFloat = 14

    private var kindLabel: String {
        switch item.kind {
        case .note: L("Note")
        case .holiday: L("Holiday")
        case .block:
            switch item.style {
            case "birthday": L("Birthday")
            case "misogi", "misogiGold": "Misogi"
            case "holiday": L("Holiday")
            default: L("Sticker")
            }
        default: L("All day")
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if item.kind == .note {
                Image(systemName: "pencil").font(.system(size: size - 3)).foregroundStyle(theme.inkSoft).frame(width: 12)
            } else {
                Capsule().fill(item.color).frame(width: 4, height: size + 2)
            }
            Text(item.timeText ?? item.insideTime ?? kindLabel)
                .font(.system(size: size - 2))
                .foregroundStyle(theme.inkSoft)
                .frame(width: 50, alignment: .leading)
            Text(item.title)
                .font(item.kind == .note ? theme.note(size - 1) : .system(size: size, weight: .medium))
                .foregroundStyle(item.kind == .note ? theme.marker : theme.ink)
                .lineLimit(1)
        }
    }
}

// MARK: - Optional details: a time, a place, notes

/// "+ Add a time" and friends: an extra appears only once you ask for it.
struct AddChip: View {
    let label: String
    let icon: String
    let theme: Theme
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .overlay(Capsule().strokeBorder(theme.line, style: SwiftUI.StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Real places and addresses from Apple Maps, suggested as you type a location.
@MainActor
final class LocationSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    struct Place: Identifiable, Hashable {
        let id = UUID()
        let title: String
        let subtitle: String
        /// What goes in the location field: the place and its address.
        var text: String { subtitle.isEmpty ? title : "\(title), \(subtitle)" }
    }

    @Published private(set) var places: [Place] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func search(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { clear(); return }
        completer.queryFragment = q
    }

    func clear() {
        completer.cancel()
        places = []
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        // Read the results here (non-Sendable completer) before hopping to the main actor.
        let found = Array(completer.results.prefix(5)).map { Place(title: $0.title, subtitle: $0.subtitle) }
        MainActor.assumeIsolated {
            places = found
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated { places = [] }
    }
}

/// Opens a location in Apple Maps.
func openInMaps(_ location: String) {
    var url = URLComponents(string: "https://maps.apple.com/")!
    url.queryItems = [URLQueryItem(name: "q", value: location)]
    if let u = url.url { NSWorkspace.shared.open(u) }
}

/// A location and notes, each added only if you want it. They stay inside: the calendar itself never shows them.
struct DetailsFields: View {
    @Binding var location: String
    @Binding var notes: String
    let theme: Theme
    var timeChip: AnyView? = nil
    @State private var showLocation: Bool
    @State private var showNotes: Bool
    @StateObject private var lookup = LocationSearch()
    @FocusState private var typingLocation: Bool
    @State private var justPicked = false

    init(location: Binding<String>, notes: Binding<String>, theme: Theme, timeChip: AnyView? = nil) {
        _location = location
        _notes = notes
        self.theme = theme
        self.timeChip = timeChip
        _showLocation = State(initialValue: !location.wrappedValue.isEmpty)
        _showNotes = State(initialValue: !notes.wrappedValue.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showLocation {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(theme.inkSoft)
                        TextField(L("Search for a place or address"), text: $location)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                            .foregroundStyle(theme.ink)
                            .focused($typingLocation)
                            .onSubmit { lookup.clear() }
                        if !location.isEmpty {
                            Button { openInMaps(location) } label: { Image(systemName: "map") }
                                .buttonStyle(.plain).foregroundStyle(theme.inkSoft).help("Open in Maps")
                        }
                        Button { location = ""; showLocation = false; lookup.clear() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(theme.inkSoft).help("Remove the location")
                    }
                    if typingLocation && !lookup.places.isEmpty {
                        Divider()
                        ForEach(lookup.places) { place in
                            Button {
                                justPicked = true
                                location = place.text
                                lookup.clear()
                                typingLocation = false
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "mappin.circle.fill").foregroundStyle(theme.accent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(place.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.ink)
                                        if !place.subtitle.isEmpty {
                                            Text(place.subtitle).font(.system(size: 11.5)).foregroundStyle(theme.inkSoft)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.field))
                .onChange(of: location) { _, text in
                    if justPicked { justPicked = false; return }
                    if typingLocation { lookup.search(text) }
                }
                .onChange(of: typingLocation) { _, on in if !on { lookup.clear() } }
            }
            if showNotes {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $notes)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.ink)
                        .scrollContentBackground(.hidden)
                    if notes.isEmpty {
                        Text(L("Notes, details, links… Only shown when you open it."))
                            .font(.system(size: 13.5))
                            .foregroundStyle(theme.inkSoft)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                .padding(8)
                .frame(height: 96)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.field))
            }
            HStack(spacing: 8) {
                if let timeChip { timeChip }
                if !showLocation { AddChip(label: L("Add a location"), icon: "mappin", theme: theme) { showLocation = true } }
                if !showNotes { AddChip(label: L("Add notes"), icon: "text.alignleft", theme: theme) { showNotes = true } }
            }
        }
    }
}

/// Opens something's location in Apple Maps.
struct MapButton: View {
    let location: String
    let theme: Theme
    var body: some View {
        Button { openInMaps(location) } label: {
            Image(systemName: "map").font(.system(size: 13)).foregroundStyle(theme.accent)
                .frame(width: 26, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(location) in Maps")
    }
}

/// The time, place and notes of something, under its row in the day card and the Shift-hover bubble.
struct DetailLines: View {
    var time: String? = nil
    let location: String?
    let details: String?
    let theme: Theme
    var detailLines = 3

    var body: some View {
        let meta = [time.map { "clock|\($0)" }, location.map { "mappin.and.ellipse|\($0)" }].compactMap { $0 }
        if !meta.isEmpty || details != nil {
            VStack(alignment: .leading, spacing: 3) {
                if !meta.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(meta, id: \.self) { m in
                            let parts = m.split(separator: "|", maxSplits: 1).map(String.init)
                            Label(parts[1], systemImage: parts[0]).lineLimit(1)
                        }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.inkSoft)
                }
                if let details {
                    Text(details)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.ink.opacity(0.75))
                        .lineLimit(detailLines)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 22)
        }
    }
}

// MARK: - Day card: click a day

struct DayCard: View {
    let date: Date
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let onClose: () -> Void
    let onEditBlock: (String) -> Void
    let onNewBlock: (Date) -> Void
    let onNewTag: () -> Void
    let onNewEvent: () -> Void
    let onEditEvent: (CalItem) -> Void
    @State private var draft: String
    @FocusState private var focused: Bool
    @State private var onJournal: Bool
    @State private var turn: Double = 0

    init(date: Date, store: CalendarStore, theme: Theme, onClose: @escaping () -> Void,
         onEditBlock: @escaping (String) -> Void, onNewBlock: @escaping (Date) -> Void, onNewTag: @escaping () -> Void,
         onNewEvent: @escaping () -> Void, onEditEvent: @escaping (CalItem) -> Void, startOnJournal: Bool = false) {
        self.date = date
        _store = ObservedObject(wrappedValue: store)
        self.theme = theme
        self.onClose = onClose
        self.onEditBlock = onEditBlock
        self.onNewBlock = onNewBlock
        self.onNewTag = onNewTag
        self.onNewEvent = onNewEvent
        self.onEditEvent = onEditEvent
        _draft = State(initialValue: store.note(for: date))
        _onJournal = State(initialValue: startOnJournal)
    }

    /// The front is the day; the back is that day's private journal page.
    var body: some View {
        Group {
            if onJournal {
                JournalPage(date: date, store: store, theme: theme, onFlipBack: flip, onClose: onClose)
            } else {
                dayFace
            }
        }
        .rotation3DEffect(.degrees(turn), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }

    /// Turns the card over, like flipping a page.
    private func flip() {
        flush()
        withAnimation(.easeIn(duration: 0.15)) { turn = 90 } completion: {
            onJournal.toggle()
            turn = -90
            withAnimation(.easeOut(duration: 0.2)) { turn = 0 }
        }
    }

    @ViewBuilder private var dayFace: some View {
        let k = store.key(for: date)
        let events = store.items(on: date).filter { $0.kind == .allDay || $0.kind == .timed }
        let blocks = store.blocks(covering: date).filter { $0.style != nil || !($0.title.isEmpty && $0.start == k && $0.end == k) }
        let holidays = store.items(on: date).filter { $0.kind == .holiday }
        let files = store.attachments(for: date)
        let selectedTag = store.singleDayTag(date)

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(date.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).weekday(.wide)).uppercased())
                        .font(.system(size: 12, weight: .bold)).tracking(1.5)
                        .foregroundStyle(theme.accent)
                    Text(date.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).month(.wide).day().year()))
                        .font(theme.title(28))
                        .foregroundStyle(theme.ink)
                    if !holidays.isEmpty {
                        Text(holidays.map(\.title).joined(separator: " · "))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(holidayBlue)
                            .padding(.top, 2)
                    }
                }
                Spacer()
                CloseButton(theme: theme, action: onClose)
            }

            HStack(spacing: 8) {
                PillButton(label: L("New event"), icon: "calendar.badge.plus", theme: theme, prominent: true) { flush(); onNewEvent() }
                PillButton(label: L("Block out days"), icon: "arrow.left.and.right", theme: theme) { flush(); onNewBlock(date) }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: L("Sticker"), theme: theme)
                FlowLayout(spacing: 6) {
                    ForEach(store.planner.tags) { tag in
                        TagChip(tag: tag, selected: selectedTag == tag.id, theme: theme) { store.toggleHighlight(tag.id, on: date) }
                    }
                    NewTagChip(theme: theme) { flush(); onNewTag() }
                }
                HStack(spacing: 6) {
                    let on = store.stickers(on: date)
                    ForEach(stickerKinds, id: \.id) { kind in
                        Button { store.toggleSticker(kind.id, on: date) } label: {
                            HStack(spacing: 5) {
                                MiniStickerBadge(kind: kind, size: 18)
                                Text(kind.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(theme.ink)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(on.contains(kind.id) ? kind.color.opacity(0.25) : .clear))
                            .overlay(Capsule().strokeBorder(on.contains(kind.id) ? kind.color : theme.line))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let habits = store.activeHabits(on: date)
            if !habits.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: L("Habits"), theme: theme)
                    FlowLayout(spacing: 6) {
                        ForEach(habits, id: \.index) { h in
                            ChipToggle(label: h.name, icon: "star", on: store.isHabitDone(h.index, on: date), theme: theme) {
                                store.toggleHabit(h.index, on: date)
                            }
                        }
                    }
                }
            }

            if !blocks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(blocks) { b in
                        HStack(alignment: .top, spacing: 6) {
                        Button { flush(); onEditBlock(b.id) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(styleColor(b.style) ?? store.tag(b.tagID)?.color ?? tagPalette[0])
                                    .frame(width: 12, height: 12)
                                Text(b.title.isEmpty ? stickerName(b) : b.title)
                                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.ink)
                                Text(rangeText(b)).font(.system(size: 12)).foregroundStyle(theme.inkSoft)
                                Spacer()
                                Image(systemName: "pencil").foregroundStyle(theme.inkSoft)
                            }
                            .contentShape(Rectangle())
                            DetailLines(time: store.items(on: date).first { $0.blockID == b.id }?.insideTime,
                                        location: b.location, details: b.details, theme: theme, detailLines: 2)
                            }
                        }
                        .buttonStyle(.plain)
                        if let loc = b.location { MapButton(location: loc, theme: theme) }
                        }
                    }
                }
            }

            if !events.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(events.prefix(7)) { item in
                        HStack(alignment: .top, spacing: 6) {
                        Button { flush(); onEditEvent(item) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    ItemRow(item: item, theme: theme)
                                    Spacer()
                                    if item.editable { Image(systemName: "pencil").foregroundStyle(theme.inkSoft) }
                                }
                                DetailLines(location: item.location, details: item.details, theme: theme, detailLines: 2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!item.editable)
                        if let loc = item.location { MapButton(location: loc, theme: theme) }
                        }
                    }
                    if events.count > 7 {
                        Text("+\(events.count - 7) more").font(.system(size: 12)).foregroundStyle(theme.inkSoft)
                    }
                }
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft)
                    .font(theme.note(16))
                    .foregroundStyle(theme.marker)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                if draft.isEmpty {
                    Text(L("Write anything for this day…"))
                        .font(theme.note(16))
                        .foregroundStyle(theme.inkSoft)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .padding(10)
            .frame(height: 130)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.field))

            HStack(spacing: 8) {
                ChipToggle(label: L("Count down to this"), icon: "hourglass", on: store.isNoteCountdown(date), theme: theme) {
                    flush()
                    store.setNoteCountdown(!store.isNoteCountdown(date), for: date)
                }

            }

            if !files.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: L("Pinned files"), theme: theme)
                    ForEach(files, id: \.self) { url in
                        HStack(spacing: 8) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                            Button(url.lastPathComponent) { NSWorkspace.shared.open(url) }
                                .buttonStyle(.plain)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(FileManager.default.fileExists(atPath: url.path) ? theme.ink : theme.inkSoft)
                                .lineLimit(1)
                            Spacer()
                            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }
                                .buttonStyle(.plain).foregroundStyle(theme.inkSoft).help(L("Show in Finder"))
                            Button { store.detach(url, from: date) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).foregroundStyle(theme.inkSoft).help("Unpin")
                        }
                    }
                }
            }

            Text(L("Saves automatically  ·  drop files on any day to pin them  ·  Esc to close"))
                .font(.system(size: 11))
                .foregroundStyle(theme.inkSoft)
        }
        .card(theme, width: 560)
        .onAppear { focused = true }
        .task(id: draft) {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { store.setNote(draft, for: date) }
        }
        .onDisappear { flush() }
    }

    private func flush() { store.setNote(draft, for: date) }

    private func stickerName(_ b: Block) -> String {
        switch b.style {
        case "birthday": L("Birthday")
        case "misogi": "Misogi (planned)"
        case "misogiGold": "Misogi (achieved)"
        case "holiday": L("Holiday")
        default: store.tag(b.tagID)?.displayName ?? L("Sticker")
        }
    }

    private func rangeText(_ b: Block) -> String {
        guard let s = store.date(fromKey: b.start), let e = store.date(fromKey: b.end) else { return "" }
        if b.start == b.end { return "" }
        return "\(s.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).month(.abbreviated).day())) – \(e.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).month(.abbreviated).day()))"
    }
}

// MARK: - Day peek: hold Shift over a day

/// Everything on one day at a glance, shown while Shift is held over it.
struct DayPeek: View {
    let date: Date
    @ObservedObject var store: CalendarStore
    let theme: Theme

    var body: some View {
        let k = store.key(for: date)
        let items = store.items(on: date)
        let holidays = items.filter { $0.kind == .holiday }
        let things = items.filter { $0.kind != .holiday && $0.kind != .note }
        let note = store.note(for: date).trimmingCharacters(in: .whitespacesAndNewlines)
        let minis = store.stickers(on: date).compactMap { id in stickerKinds.first { $0.id == id } }
        let stuck = store.stickiesThisYear.filter { $0.day == k && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let files = store.attachments(for: date)
        let countdown = store.upcomingCountdowns.first { store.key(for: $0.date) == k }
        let habits = store.activeHabits(on: date)
        let empty = things.isEmpty && note.isEmpty && minis.isEmpty && stuck.isEmpty && files.isEmpty && holidays.isEmpty && habits.isEmpty

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(date.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).weekday(.wide)).uppercased())
                        .font(.system(size: 10.5, weight: .bold)).tracking(1.3)
                        .foregroundStyle(theme.accent)
                    Text(date.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).month(.wide).day()))
                        .font(theme.title(22))
                        .foregroundStyle(theme.ink)
                }
                Spacer(minLength: 14)
                Text(relative)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.inkSoft)
            }

            if !holidays.isEmpty {
                Text(holidays.map(\.title).joined(separator: " · "))
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(holidayBlue)
            }

            if let countdown, countdown.days > 0 {
                Label(L("%@ days left", String(countdown.days)), systemImage: "hourglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }

            if !things.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(things.prefix(8)) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            ItemRow(item: item, theme: theme, size: 13)
                            DetailLines(location: item.location, details: item.details, theme: theme, detailLines: 4)
                        }
                    }
                    if things.count > 8 {
                        Text("+\(things.count - 8) more").font(.system(size: 11.5)).foregroundStyle(theme.inkSoft)
                    }
                }
            }

            if !note.isEmpty {
                Text(note)
                    .font(theme.note(15))
                    .foregroundStyle(theme.marker)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.field))
            }

            ForEach(stuck) { sticky in
                Text(sticky.text)
                    .font(.custom(sharpieFont, size: 13.5))
                    .foregroundStyle(markerInk)
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Rectangle().fill(stickyColors[((sticky.colorIndex % stickyColors.count) + stickyColors.count) % stickyColors.count]))
            }

            if !habits.isEmpty {
                FlowLayout(spacing: 10) {
                    ForEach(habits, id: \.index) { h in
                        let done = store.isHabitDone(h.index, on: date)
                        Label(h.name, systemImage: done ? "star.fill" : "star")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(done ? habitGold : theme.inkSoft)
                    }
                }
            }

            if !minis.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(minis, id: \.id) { kind in
                        HStack(spacing: 4) {
                            MiniStickerBadge(kind: kind, size: 17)
                            Text(kind.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(theme.ink)
                        }
                    }
                }
            }

            if !files.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(files.prefix(4), id: \.self) { url in
                        Label(url.lastPathComponent, systemImage: "paperclip")
                            .font(.system(size: 12)).foregroundStyle(theme.ink).lineLimit(1)
                    }
                    if files.count > 4 {
                        Text("+\(files.count - 4) more files").font(.system(size: 11.5)).foregroundStyle(theme.inkSoft)
                    }
                }
            }

            if empty {
                Text(L("Nothing here yet. Click the day to add something."))
                    .font(.system(size: 12)).foregroundStyle(theme.inkSoft)
            }
        }
        .peekBubble(theme, width: 300)
    }

    private var relative: String {
        let cal = store.cal
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: store.today), to: cal.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return L("Today")
        case 1: return L("Tomorrow")
        case -1: return L("Yesterday")
        case 2...: return L("In %@ days", String(days))
        default: return L("%@ days ago", String(-days))
        }
    }
}

// MARK: - Countdowns: every one of them

/// Each upcoming countdown: what, when, and how many days to go. Rows open their day when `onOpenDay` is set.
struct CountdownList: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    var limit = Int.max
    var onOpenDay: ((Date) -> Void)? = nil

    var body: some View {
        let all = store.upcomingCountdowns
        VStack(alignment: .leading, spacing: 6) {
            ForEach(all.prefix(limit), id: \.countdown.id) { cd in
                if let onOpenDay {
                    Button { onOpenDay(cd.date) } label: { row(cd).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                } else {
                    row(cd)
                }
            }
            if all.count > limit {
                Text("+\(all.count - limit) more. Click the box to see them all.")
                    .font(.system(size: 11.5)).foregroundStyle(theme.inkSoft)
            }
        }
    }

    private func row(_ cd: (countdown: Countdown, days: Int, date: Date)) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "hourglass").font(.system(size: 12)).foregroundStyle(theme.accent).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(cd.countdown.title)
                    .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                Text(cd.date.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).weekday(.abbreviated).month(.abbreviated).day().year()))
                    .font(.system(size: 11)).foregroundStyle(theme.inkSoft)
            }
            Spacer(minLength: 12)
            Text(cd.days == 0 ? L("Today").uppercased() : cd.days == 1 ? L("Tomorrow").uppercased() : L("%@ days", String(cd.days)).uppercased())
                .font(theme.number(16)).monospacedDigit().foregroundStyle(theme.ink)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.field))
    }
}

/// Hold Shift over the "+N more" box.
struct CountdownPeek: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("COUNTDOWNS"))
                .font(.system(size: 10.5, weight: .bold)).tracking(1.3)
                .foregroundStyle(theme.accent)
            CountdownList(store: store, theme: theme, limit: 10)
        }
        .peekBubble(theme, width: 330)
    }
}

/// Click the "+N more" box: every countdown, each one opening its day.
struct CountdownsCard: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let onClose: () -> Void
    let onOpenDay: (Date) -> Void

    var body: some View {
        let n = store.upcomingCountdowns.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("COUNTDOWNS"))
                        .font(.system(size: 12, weight: .bold)).tracking(1.5)
                        .foregroundStyle(theme.accent)
                    Text(n == 1 ? "1 coming up" : "\(n) coming up")
                        .font(theme.title(28))
                        .foregroundStyle(theme.ink)
                }
                Spacer()
                CloseButton(theme: theme, action: onClose)
            }
            if n > 9 {
                ScrollView(showsIndicators: false) { CountdownList(store: store, theme: theme, onOpenDay: onOpenDay) }
                    .frame(height: 460)
            } else {
                CountdownList(store: store, theme: theme, onOpenDay: onOpenDay)
            }
            Text("Click one to open its day  ·  turn a day into a countdown from its card  ·  Esc to close")
                .font(.system(size: 11))
                .foregroundStyle(theme.inkSoft)
        }
        .card(theme, width: 440)
    }
}

// MARK: - Plan your year: 1 Misogi, 6 mini adventures, 4 habits

/// The gold of the habit stars.
let habitGold = Color(hex: 0xD9A21B)

let adventureKind = stickerKinds.first { $0.id == "adventure" }!

struct PlanCard: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let year: Int
    let onClose: () -> Void
    let onPick: (CalendarRootView.Pick) -> Void
    let onOpenBlock: (String) -> Void
    let onOpenDay: (Date) -> Void
    @State private var habitDrafts: [String]

    private static let stretches = ["JAN–FEB", "MAR–APR", "MAY–JUN", "JUL–AUG", "SEP–OCT", "NOV–DEC"]
    private static let quarterStarts = ["Starts in January", "Starts in April", "Starts in July", "Starts in October"]

    init(store: CalendarStore, theme: Theme, year: Int, onClose: @escaping () -> Void,
         onPick: @escaping (CalendarRootView.Pick) -> Void, onOpenBlock: @escaping (String) -> Void,
         onOpenDay: @escaping (Date) -> Void) {
        _store = ObservedObject(wrappedValue: store)
        self.theme = theme
        self.year = year
        self.onClose = onClose
        self.onPick = onPick
        self.onOpenBlock = onOpenBlock
        self.onOpenDay = onOpenDay
        _habitDrafts = State(initialValue: store.habits(for: year))
    }

    var body: some View {
        let misogis = store.misogis(in: year)
        let adventures = store.adventures(in: year)
        let planned = adventures.filter { !$0.isEmpty }.count
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("PLAN YOUR YEAR"))
                        .font(.system(size: 12, weight: .bold)).tracking(1.5)
                        .foregroundStyle(theme.accent)
                    Text(verbatim: "Your \(year)")
                        .font(theme.title(30))
                        .foregroundStyle(theme.ink)
                    Text(L("One big challenge, six days off your routine, and four habits to build."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.inkSoft)
                }
                Spacer()
                CloseButton(theme: theme, action: onClose)
            }

            // 1 Misogi
            section(L("1  MISOGI"), "One hard thing with an end date. Write it down, tell your friends, commit.") {
                if misogis.isEmpty {
                    PillButton(label: L("Pick the day"), icon: "star.circle", theme: theme, prominent: true) { onPick(.misogi) }
                } else {
                    ForEach(misogis) { b in misogiRow(b) }
                }
            }

            // 6 mini adventures
            section(L("6  MINI ADVENTURES"), "Every other month, one day you normally wouldn't do. \(planned) of 6 planned.") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in adventureSlot(i, days: adventures[i]) }
                }
            }

            // 4 habits
            section(L("4  HABITS"), "Add one each quarter and keep the earlier ones going. Tick them off on each day's card.") {
                VStack(spacing: 7) {
                    ForEach(0..<4, id: \.self) { i in habitRow(i) }
                }
            }
        }
        .card(theme, width: 620)
        .task(id: habitDrafts) {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { saveHabits() }
        }
        .onDisappear { saveHabits() }
    }

    private func saveHabits() {
        for (i, name) in habitDrafts.enumerated() { store.setHabit(i, name: name, year: year) }
    }

    private func section<Content: View>(_ title: String, _ hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .heavy)).tracking(1.2)
                    .foregroundStyle(theme.ink)
                Text(hint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
    }

    private func misogiRow(_ b: Block) -> some View {
        let date = store.date(fromKey: b.start) ?? store.today
        let days = store.cal.dateComponents([.day], from: store.cal.startOfDay(for: store.today), to: date).day ?? 0
        let status = b.style == "misogiGold" ? L("Achieved")
            : days > 1 ? L("%@ days left", String(days)) : days == 1 ? L("Tomorrow") : days == 0 ? L("Today") : L("%@ days ago", String(-days))
        return Button { onOpenBlock(b.id) } label: {
            HStack(spacing: 10) {
                MisogiSeal(gold: b.style == "misogiGold", size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(b.title.isEmpty ? L("Your Misogi") : b.title)
                        .font(.system(size: 14.5, weight: .semibold)).foregroundStyle(theme.ink)
                    Text(date.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).weekday(.wide).month(.wide).day()))
                        .font(.system(size: 11.5)).foregroundStyle(theme.inkSoft)
                }
                Spacer()
                Text(status.uppercased())
                    .font(theme.number(15)).foregroundStyle(b.style == "misogiGold" ? misogiGold : theme.accent)
                Image(systemName: "pencil").foregroundStyle(theme.inkSoft)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.field))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func adventureSlot(_ i: Int, days: [Date]) -> some View {
        if let first = days.first {
            let note = store.note(for: first).split(separator: "\n").first.map(String.init) ?? ""
            Button { onOpenDay(first) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        MiniStickerBadge(kind: adventureKind, size: 16)
                        Text(Self.stretches[i]).font(.system(size: 10.5, weight: .bold)).tracking(0.8).foregroundStyle(theme.inkSoft)
                    }
                    Text(note.isEmpty ? "Mini adventure" : note)
                        .font(theme.note(14)).foregroundStyle(theme.marker).lineLimit(1)
                    Text(first.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).weekday(.abbreviated).month(.abbreviated).day()) + (days.count > 1 ? "  +\(days.count - 1)" : ""))
                        .font(.system(size: 11)).foregroundStyle(theme.inkSoft)
                }
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.field))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Button { onPick(.adventure(i)) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.stretches[i]).font(.system(size: 10.5, weight: .bold)).tracking(0.8).foregroundStyle(theme.inkSoft)
                    Label("Pick a day", systemImage: "plus").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(theme.accent)
                }
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.line, style: SwiftUI.StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func habitRow(_ i: Int) -> some View {
        let named = !habitDrafts[i].trimmingCharacters(in: .whitespaces).isEmpty
        let today = store.today
        let thisYear = store.cal.component(.year, from: today) == year
        let startedYet = (store.cal.component(.month, from: today) - 1) / 3 >= i
        let canTick = named && thisYear && startedYet
        return HStack(spacing: 10) {
            Text("Q\(i + 1)").font(theme.number(16)).foregroundStyle(theme.accent).frame(width: 26, alignment: .leading)
            TextField(Self.quarterStarts[i] + ": a habit to add", text: $habitDrafts[i])
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(theme.ink)
            if named {
                let streak = store.habitStreak(i, through: today)
                Text(streak > 0 ? "\(streak)-day streak" : "\(store.habitDays(i, year: year)) days")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(theme.inkSoft)
                    .fixedSize()
            }
            if canTick {
                let done = store.isHabitDone(i, on: today)
                Button { saveHabits(); store.toggleHabit(i, on: today) } label: {
                    Label(done ? L("Done today") : L("Today"), systemImage: done ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(done ? .white : theme.ink.opacity(0.8))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(done ? habitGold : theme.ink.opacity(0.06)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Tick off today")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.field))
    }
}

// MARK: - Block editor: drag across days

struct BlockEditor: View {
    @State var draft: BlockDraft
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let onClose: () -> Void
    let onNewTag: (BlockDraft) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let days = (store.cal.dateComponents([.day], from: min(draft.start, draft.end), to: max(draft.start, draft.end)).day ?? 0) + 1
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(heading)
                    .font(theme.title(24)).foregroundStyle(theme.ink)
                Spacer()
                CloseButton(theme: theme, action: onClose)
            }

            TextField(placeholder, text: $draft.title)
                .textFieldStyle(.plain)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(theme.ink)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.field))
                .focused($focused)
                .onSubmit(save)

            if draft.isBirthday {
                // A birthday is one day.
                HStack(spacing: 10) {
                    DatePicker("On", selection: $draft.start, displayedComponents: .date).labelsHidden()
                    Spacer()
                    Label("One day", systemImage: "birthday.cake.fill")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.inkSoft)
                }
            } else {
                HStack(spacing: 10) {
                    DatePicker("From", selection: $draft.start, displayedComponents: .date).labelsHidden()
                    Image(systemName: "arrow.right").foregroundStyle(theme.inkSoft)
                    DatePicker("To", selection: $draft.end, displayedComponents: .date).labelsHidden()
                    Spacer()
                    Text("\(days) day\(days == 1 ? "" : "s")").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.inkSoft)
                }
            }

            if let time = draft.time {
                HStack(spacing: 10) {
                    Image(systemName: "clock").foregroundStyle(theme.inkSoft)
                    DatePicker("Time", selection: Binding(get: { time }, set: { draft.time = $0 }), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Button { draft.time = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(theme.inkSoft).help("Remove the time")
                    Spacer()
                }
            }

            DetailsFields(location: $draft.location, notes: $draft.details, theme: theme,
                          timeChip: draft.time == nil ? AnyView(AddChip(label: L("Add a time"), icon: "clock", theme: theme) {
                              draft.time = store.cal.date(bySettingHour: 9, minute: 0, second: 0, of: draft.start)
                          }) : nil)

            if draft.isMisogi {
                HStack(spacing: 10) {
                    MisogiSeal(gold: draft.style == "misogiGold", size: 34)
                    ChipToggle(label: draft.style == "misogiGold" ? L("Achieved") : L("Mark achieved"), icon: "checkmark.seal.fill",
                               on: draft.style == "misogiGold", theme: theme) {
                        draft.style = draft.style == "misogiGold" ? "misogi" : "misogiGold"
                    }
                    Spacer()
                }
            } else if draft.style == nil {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: L("Sticker color"), theme: theme)
                    FlowLayout(spacing: 6) {
                        ForEach(store.planner.tags) { tag in
                            TagChip(tag: tag, selected: draft.tagID == tag.id, theme: theme) { draft.tagID = tag.id }
                        }
                        NewTagChip(theme: theme) { onNewTag(draft) }
                    }
                }
            }

            HStack(spacing: 8) {
                ChipToggle(label: L("Count down to this"), icon: "hourglass", on: draft.countdown, theme: theme) { draft.countdown.toggle() }
            }

            HStack {
                if let id = draft.id {
                    PillButton(label: L("Delete"), icon: "trash", theme: theme) { store.deleteBlock(id); onClose() }
                }
                Spacer()
                PillButton(label: L("Cancel"), theme: theme, action: onClose)
                PillButton(label: L("Save"), theme: theme, prominent: true, action: save)
            }
        }
        .card(theme, width: 560)
        .onAppear { focused = true }
    }

    private var heading: String {
        switch draft.style {
        case "birthday": L("Birthday")
        case "misogi", "misogiGold": L("Your Misogi")
        case "holiday": L("Holiday")
        default: draft.id == nil ? L("Block out days") : L("Edit sticker")
        }
    }

    private var placeholder: String {
        switch draft.style {
        case "birthday": L("Whose birthday?")
        case "misogi", "misogiGold": L("The one big, hard thing this year")
        case "holiday": L("Holiday name")
        default: L("What's happening? (optional)")
        }
    }

    private func save() {
        store.saveBlock(draft)
        onClose()
    }
}

// MARK: - Next 7 days

struct AgendaPanel: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let s: CGFloat
    let onOpenDay: (Date) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * s) {
            VStack(alignment: .leading, spacing: 3 * s) {
                Text(L("Next 7 days"))
                    .font(theme.label(16 * s, .heavy))
                    .foregroundStyle(theme.ink)
                if store.cal.component(.weekday, from: store.today) == 1 {   // Sunday: look at the week ahead
                    Text(L("Sunday check: what deserves your energy this week?"))
                        .font(.system(size: 11.5 * s, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8 * s) {
                    ForEach(Array(store.agenda.enumerated()), id: \.element.id) { i, day in
                        VStack(alignment: .leading, spacing: 5 * s) {
                            Button { onOpenDay(day.date) } label: {
                                HStack {
                                    Text(i == 0 ? L("Today") : i == 1 ? L("Tomorrow") : day.date.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).weekday(.wide)))
                                        .font(theme.label(12.5 * s, .bold))
                                        .foregroundStyle(i == 0 ? theme.accent : theme.ink)
                                    Spacer()
                                    Text(day.date.formatted(.dateTime.locale(Locale(identifier: AppLanguage.preferred.rawValue)).month(.abbreviated).day()))
                                        .font(.system(size: 11 * s))
                                        .foregroundStyle(theme.inkSoft)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if day.items.isEmpty {
                                Text(L("Nothing planned")).font(.system(size: 11 * s)).foregroundStyle(theme.inkSoft.opacity(0.7))
                            }
                            ForEach(day.items.prefix(6)) { ItemRow(item: $0, theme: theme, size: 12 * s) }
                            if day.items.count > 6 {
                                Text("+\(day.items.count - 6) more").font(.system(size: 11 * s)).foregroundStyle(theme.inkSoft)
                            }
                        }
                        .padding(10 * s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10 * s, style: .continuous).fill(theme.field))
                    }
                }
            }
        }
    }
}

// MARK: - Event editor: a real event, kept in this app or in Apple Calendar

struct EventEditor: View {
    @State var draft: EventDraft
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let onClose: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let isNew = draft.itemID == nil
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(isNew ? L("New event") : (draft.readOnly ? L("Event") : L("Edit event")))
                    .font(theme.title(24)).foregroundStyle(theme.ink)
                Spacer()
                CloseButton(theme: theme, action: onClose)
            }

            TextField(L("What's happening?"), text: $draft.title)
                .textFieldStyle(.plain)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(theme.ink)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.field))
                .focused($focused)
                .onSubmit(save)
                .disabled(draft.readOnly)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text(L("Starts")).foregroundStyle(theme.inkSoft)
                    DatePicker(L("Starts"), selection: $draft.start,
                               displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                        .labelsHidden()
                }
                GridRow {
                    Text(L("Ends")).foregroundStyle(theme.inkSoft)
                    DatePicker(L("Ends"), selection: $draft.end, in: draft.start...,
                               displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                        .labelsHidden()
                }
                GridRow {
                    Text(L("Calendar")).foregroundStyle(theme.inkSoft)
                    Picker(L("Calendar"), selection: $draft.calendarID) {
                        Text(L("Big Desktop Calendar only")).tag("local")
                        ForEach(store.writableCalendars) { c in
                            Text("\(c.title) · \(c.source)").tag(c.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 280)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .disabled(draft.readOnly)

            DetailsFields(location: $draft.location, notes: $draft.notes, theme: theme,
                          timeChip: AnyView(Group {
                              if draft.allDay {
                                  AddChip(label: L("Add a time"), icon: "clock", theme: theme) {
                                      let nine = store.cal.date(bySettingHour: 9, minute: 0, second: 0, of: draft.start) ?? draft.start
                                      draft.allDay = false
                                      draft.start = nine
                                      draft.end = nine.addingTimeInterval(3600)
                                  }
                              } else {
                                  AddChip(label: L("Make it all day"), icon: "sun.max", theme: theme) { draft.allDay = true }
                              }
                          }))
                .disabled(draft.readOnly)

            if draft.readOnly {
                Text("This calendar can't be changed from here.").font(.system(size: 12)).foregroundStyle(theme.inkSoft)
            }

            HStack {
                if !isNew && !draft.readOnly {
                    PillButton(label: L("Delete"), icon: "trash", theme: theme) {
                        store.deleteEvent(draft)
                        onClose()
                    }
                }
                Spacer()
                PillButton(label: draft.readOnly ? L("Close") : L("Cancel"), theme: theme, action: onClose)
                if !draft.readOnly {
                    PillButton(label: L("Save"), theme: theme, prominent: true, action: save)
                }
            }
        }
        .card(theme, width: 520)
        .onAppear { if isNew { focused = true } }
        .onChange(of: draft.start) { _, start in
            if draft.end < start { draft.end = draft.allDay ? start : start.addingTimeInterval(3600) }
        }
    }

    private func save() {
        store.saveEvent(draft)
        onClose()
    }
}
