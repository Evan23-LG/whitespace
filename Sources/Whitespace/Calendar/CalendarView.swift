import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let bigCalendarEscape = Notification.Name("BigCalendarEscape")
    static let bigCalendarFind = Notification.Name("BigCalendarFind")
    static let bigCalendarShowDesktop = Notification.Name("BigCalendarShowDesktop")
    static let bigCalendarOpenSettings = Notification.Name("BigCalendarOpenSettings")
    static let bigCalendarRemove = Notification.Name("BigCalendarRemove")
    static let bigCalendarCheckForUpdates = Notification.Name("BigCalendarCheckForUpdates")
}

private struct GridFrameKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }   // siblings that don't report a frame mustn't wipe it out
    }
}

private struct CountdownMoreFrameKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct BodyFrameKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }   // siblings that don't report a frame mustn't wipe it out
    }
}

/// How big everything is drawn on a screen of this size.
func calendarScale(_ size: CGSize) -> CGFloat { min(max(min(size.height / 1000, size.width / 1650), 0.72), 1.5) }

func openSettings(_ tab: SettingsTab = .general) {
    NotificationCenter.default.post(name: .bigCalendarOpenSettings, object: tab.rawValue)
}

struct CalendarRootView: View {
    @ObservedObject var store: CalendarStore
    @ObservedObject var bridge: WindowBridge   // menu bar / Dock space on this screen, kept live
    private var wallpaper: CGImage? { bridge.wallpaper }
    private var tint: WallpaperTint? { bridge.tint }
    @State private var overlay: Overlay?
    @State private var drawerOpen = false
    @State private var sheetOpen = false
    @State private var sheetHiddenForDrag = false   // a sticker is being dragged out of the kit
    @State private var gridFrame: CGRect = .zero   // in window coordinates
    @State private var bodyFrame: CGRect = .zero
    @State private var moreFrame: CGRect = .zero   // the "+N more" countdowns box, if shown
    @State private var picking: Pick?

    private var insets: EdgeInsets { bridge.insets }
    @FocusState private var searchFocused: Bool

    indirect enum Overlay: Equatable {
        case day(Date)
        case block(BlockDraft)
        case event(EventDraft)
        case tag(String?, back: Overlay?)   // sticker color editor; `back` is where to return after saving
        case countdowns                      // every countdown, from the "+N more" box
        case plan                            // the year plan: Misogi, mini adventures, habits
        case journal(Date)                   // a day card turned over to its private journal page
    }

    /// Picking a day for the year plan: click a day on the calendar and it goes there.
    enum Pick: Equatable {
        case misogi
        case adventure(Int)   // which two-month stretch, 0 = Jan–Feb
    }

    init(store: CalendarStore, bridge: WindowBridge) {
        _store = ObservedObject(wrappedValue: store)
        _bridge = ObservedObject(wrappedValue: bridge)
    }

    var body: some View {
        GeometryReader { geo in
            // Scale everything to the screen, whichever way it's tighter.
            let s = calendarScale(geo.size)
            // Whitespace: auto-contrast — flip the ink palette to suit the
            // backdrop when the background is transparent (identity otherwise).
            let theme = store.contrastedTheme(Theme.resolve(store.theme, tint: tint))
            let edgeH = (theme.poster ? 48 : 30) * s, edgeV = (theme.poster ? 30 : 16) * s
            let wide = geo.size.width >= 1200   // room for the Next 7 days panel beside the grid
            // Whitespace integration: one slider fades the themed paper / wall
            // (and the poster's white sheet + its shadow) behind the calendar so
            // ink, grid, stickers and blocks can sit directly on the board.
            let bgAlpha = store.backgroundOpacity
            ZStack {
                background(theme, size: geo.size)
                    .opacity(bgAlpha)
                    .onTapGesture { store.editingStickyID = nil }   // clicking off a sticky note finishes it

                if theme.poster {
                    calendarBody(theme, s, width: geo.size.width, wide: wide)
                        .padding(.horizontal, 22 * s)
                        .padding(.vertical, 14 * s)
                        .background(
                            Rectangle().fill((theme.paper ?? .white).opacity(bgAlpha))
                                .overlay(Rectangle().strokeBorder(theme.ink.opacity(0.9), lineWidth: 2.5 * s))   // the blue outline
                                .shadow(color: .black.opacity(0.35 * bgAlpha), radius: 22 * s, y: 10 * s))
                        .padding(.top, insets.top + 16 * s)
                        .padding(.leading, insets.leading + 26 * s)
                        .padding(.trailing, insets.trailing + 26 * s)
                        .padding(.bottom, insets.bottom + 16 * s)
                } else {
                    calendarBody(theme, s, width: geo.size.width, wide: wide)
                        .padding(.top, insets.top + 16 * s)
                        .padding(.leading, insets.leading + 30 * s)
                        .padding(.trailing, insets.trailing + 30 * s)
                        .padding(.bottom, insets.bottom + 16 * s)
                }

                if sheetOpen {
                    StickerSheet(store: store, theme: theme,
                                 onClose: { withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) { sheetOpen = false } },
                                 onNewColor: { present(.tag(nil, back: nil)) },
                                 onDragStart: hideSheetWhileDragging)
                        .opacity(sheetHiddenForDrag ? 0 : 1)
                        .allowsHitTesting(!sheetHiddenForDrag)
                        .padding(.leading, insets.leading + edgeH)
                        .padding(.bottom, insets.bottom + edgeV + 54)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .transition(.scale(scale: 0.94, anchor: .bottomLeading).combined(with: .opacity))
                }

                if drawerOpen {
                    let top = store.desktopButtonTop
                    DesktopDrawer(theme: theme)
                        .padding(.trailing, insets.trailing + edgeH)
                        .padding(top ? .top : .bottom, (top ? insets.top : insets.bottom) + edgeV + (top ? 52 * s : 54))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: top ? .topTrailing : .bottomTrailing)
                        .transition(.scale(scale: 0.94, anchor: top ? .topTrailing : .bottomTrailing).combined(with: .opacity))
                }

                if let picking, overlay == nil {
                    PickBanner(pick: picking, theme: theme, s: s, onCancel: cancelPick)
                        .padding(.top, insets.top + 22 * s)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if overlay == nil {
                    ShiftPeekLayer(hover: bridge.shiftHover, store: store, theme: theme, s: s,
                                   gridFrame: gridFrame, moreFrame: moreFrame, size: geo.size)
                }

                if let overlay {
                    Color.black.opacity(theme.dark ? 0.45 : 0.22)
                        .contentShape(Rectangle())
                        .onTapGesture { close() }
                        .transition(.opacity)
                    overlayCard(overlay, theme)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
            }
            .coordinateSpace(name: "root")
            .onPreferenceChange(GridFrameKey.self) { gridFrame = $0; bridge.gridFrame = $0 }
            .onPreferenceChange(BodyFrameKey.self) { bodyFrame = $0 }
            .onPreferenceChange(CountdownMoreFrameKey.self) { moreFrame = $0 }
            .environment(\.colorScheme, theme.dark ? .dark : .light)
        }
        .ignoresSafeArea()
        .onAppear {
            if bridge.editor != nil { bridge.rightClick = handleRightClick }
        }
        .onDisappear { bridge.rightClick = nil }
        .onReceive(NotificationCenter.default.publisher(for: .bigCalendarEscape)) { note in
            if let target = note.object as? WindowBridge, target !== bridge { return }   // Esc was for another screen
            if picking != nil { cancelPick() }
            else if overlay != nil { close() }
            else if drawerOpen || sheetOpen { withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) { drawerOpen = false; sheetOpen = false } }
            else if store.editingStickyID != nil { store.editingStickyID = nil }
            else if store.searchActive { store.searchQuery = ""; store.searchActive = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bigCalendarFind)) { _ in searchFocused = true }
        .onChange(of: overlay) { _, new in bridge.overlayOpen = new != nil || drawerOpen || sheetOpen }
        .onChange(of: drawerOpen) { _, open in bridge.overlayOpen = open || overlay != nil || sheetOpen }
        .onChange(of: sheetOpen) { _, open in bridge.overlayOpen = open || overlay != nil || drawerOpen }
    }

    private func present(_ o: Overlay) {
        store.editingStickyID = nil   // opening anything else finishes a sticky note
        withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) {
            drawerOpen = false
            sheetOpen = false
            overlay = o
        }
    }

    private func close() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) { overlay = nil }
    }

    /// A click on a day: open it, or, while picking a day for the year plan, put that plan there.
    private func dayClicked(_ date: Date) {
        guard let pick = picking else { present(.day(date)); return }
        picking = nil
        switch pick {
        case .misogi:
            let id = store.placeSpecialSticker("misogi", on: date)
            if let dr = store.draft(forBlock: id) { present(.block(dr)) }   // write down the challenge
        case .adventure:
            if !store.stickers(on: date).contains("adventure") { store.toggleSticker("adventure", on: date) }
            present(.day(date))   // write down the adventure
        }
    }

    private func cancelPick() {
        withAnimation(.easeOut(duration: 0.15)) { picking = nil }
        present(.plan)
    }

    /// Fades the sticker kit out the moment a drag starts, then closes it once the sticker lands
    /// (or the drag is let go anywhere else).
    private func hideSheetWhileDragging() {
        guard !sheetHiddenForDrag else { return }
        withAnimation(.easeOut(duration: 0.12)) { sheetHiddenForDrag = true }
        Task { @MainActor in
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(200))   // let the drop land first
            sheetOpen = false
            sheetHiddenForDrag = false
        }
    }

    @ViewBuilder
    private func overlayCard(_ overlay: Overlay, _ theme: Theme) -> some View {
        switch overlay {
        case .day(let d):
            DayCard(date: d, store: store, theme: theme, onClose: close,
                    onEditBlock: { id in if let dr = store.draft(forBlock: id) { present(.block(dr)) } },
                    onNewBlock: { day in present(.block(store.newDraft(from: day, to: day))) },
                    onNewTag: { present(.tag(nil, back: .day(d))) },
                    onNewEvent: { present(.event(store.newEventDraft(on: d))) },
                    onEditEvent: { item in if let dr = store.draft(for: item) { present(.event(dr)) } })
                .id(store.key(for: d))
        case .journal(let d):
            DayCard(date: d, store: store, theme: theme, onClose: close,
                    onEditBlock: { id in if let dr = store.draft(forBlock: id) { present(.block(dr)) } },
                    onNewBlock: { day in present(.block(store.newDraft(from: day, to: day))) },
                    onNewTag: { present(.tag(nil, back: .day(d))) },
                    onNewEvent: { present(.event(store.newEventDraft(on: d))) },
                    onEditEvent: { item in if let dr = store.draft(for: item) { present(.event(dr)) } },
                    startOnJournal: true)
                .id("journal-" + store.key(for: d))
        case .block(let dr):
            BlockEditor(draft: dr, store: store, theme: theme, onClose: close,
                        onNewTag: { current in present(.tag(nil, back: .block(current))) })
                .id(dr.id ?? "new-\(dr.start.timeIntervalSince1970)-\(dr.end.timeIntervalSince1970)-\(dr.tagID)")
        case .event(let dr):
            EventEditor(draft: dr, store: store, theme: theme, onClose: close)
                .id(dr.itemID ?? "new-event-\(dr.start.timeIntervalSince1970)")
        case .tag(let id, let back):
            TagEditor(tagID: id, store: store, theme: theme) { savedID in
                if case .block(var dr)? = back, id == nil, let savedID {
                    dr.tagID = savedID   // a color made while blocking out days gets picked
                    present(.block(dr))
                } else if let back {
                    present(back)
                } else {
                    close()
                }
            }
            .id("tag-\(id ?? "new")")
        case .countdowns:
            CountdownsCard(store: store, theme: theme, onClose: close, onOpenDay: { present(.day($0)) })
        case .plan:
            PlanCard(store: store, theme: theme, year: store.year, onClose: close,
                     onPick: { pick in
                         close()
                         withAnimation(.easeOut(duration: 0.15)) { picking = pick }
                     },
                     onOpenBlock: { id in if let dr = store.draft(forBlock: id) { present(.block(dr)) } },
                     onOpenDay: { present(.day($0)) })
        }
    }

    // MARK: The calendar itself

    private func calendarBody(_ theme: Theme, _ s: CGFloat, width: CGFloat, wide: Bool) -> some View {
        VStack(spacing: 0) {
            if theme.poster { posterHeader(theme, s, width: width) } else { header(theme, s) }
            HStack(alignment: .top, spacing: 18 * s) {
                YearGrid(store: store, theme: theme, s: s,
                         onOpenDay: { dayClicked($0) },
                         onOpenBlock: { id in if let d = store.draft(forBlock: id) { present(.block(d)) } },
                         onNewBlock: { a, b in present(.block(store.newDraft(from: a, to: b))) })
                    .background(GeometryReader { g in Color.clear.preference(key: GridFrameKey.self, value: g.frame(in: .named("root"))) })
                if store.showAgenda && wide {
                    AgendaPanel(store: store, theme: theme, s: s) { present(.day($0)) }
                        .frame(width: min(250 * s, max(190, width * 0.14)))   // a little narrower on laptop screens
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            footer(theme, s)
        }
        .background(GeometryReader { g in Color.clear.preference(key: BodyFrameKey.self, value: g.frame(in: .named("root"))) })
        .overlay {
            if store.showStickies {
                StickyLayer(store: store, s: s,
                            grid: gridFrame.offsetBy(dx: -bodyFrame.minX, dy: -bodyFrame.minY),
                            layout: gridFrame.width > 0
                                ? GridLayout(size: gridFrame.size, s: s, columns: store.columns, header: store.alignWeekdays, quarters: theme.quarterRules)
                                : nil)
            }
        }
    }

    /// Right-click anywhere on this screen's calendar (called by the app for the window). Returns false
    /// to let the click through, e.g. onto a sticky note's own menu or while a card is open.
    private func handleRightClick(_ event: NSEvent, at p: CGPoint) -> Bool {
        guard overlay == nil, !drawerOpen, let view = bridge.editor else { return false }
        let s = calendarScale(CalendarSnapshot.designSize)
        let theme = Theme.resolve(store.theme, tint: tint)
        if let sticky = stickyAt(p, theme: theme, s: s) {
            showStickyMenu(sticky, event: event, view: view)
        } else {
            showMenu(at: p, event: event, view: view, theme: theme, s: s)
        }
        return true
    }

    /// The sticky note under a point (window coordinates): free ones first (they sit on top), then ones on dates.
    private func stickyAt(_ p: CGPoint, theme: Theme, s: CGFloat) -> Sticky? {
        guard store.showStickies, bodyFrame.width > 0 else { return nil }
        let all = store.stickiesThisYear
        let L = GridLayout(size: gridFrame.size, s: s, columns: store.columns, header: store.alignWeekdays, quarters: theme.quarterRules)
        let size = freeStickySize(s: s, layout: gridFrame.width > 0 ? L : nil)
        let grid = gridFrame.offsetBy(dx: -bodyFrame.minX, dy: -bodyFrame.minY)
        for sticky in all.reversed() where sticky.day == nil {
            let c = freeStickyCenter(sticky, area: bodyFrame.size, grid: grid, size: size)
            let r = CGRect(x: c.x - size.width / 2 + bodyFrame.minX, y: c.y - size.height / 2 + bodyFrame.minY,
                           width: size.width, height: size.height)
            if r.contains(p) { return sticky }
        }
        guard gridFrame.width > 0 else { return nil }
        for sticky in all.reversed() {
            guard let k = sticky.day, let d = store.date(fromKey: k), let pos = store.position(of: d) else { continue }
            let r = L.cellRect(pos.m, pos.c).offsetBy(dx: gridFrame.minX, dy: gridFrame.minY)
            if CGRect(x: r.minX, y: r.minY + L.numberH - s, width: r.width, height: r.height - L.numberH + s).contains(p) { return sticky }
        }
        return nil
    }

    private func showStickyMenu(_ sticky: Sticky, event: NSEvent, view: NSView) {
        let menu = NSMenu()
        menu.add(L("Write on It"), symbol: "pencil") { store.editingStickyID = sticky.id }
        menu.submenu(L("Color"), symbol: "paintpalette") { sub in
            for i in 0..<stickyColors.count {
                let item = ClosureMenuItem(stickyColorNames[i], checked: sticky.colorIndex == i) { store.updateSticky(sticky.id, colorIndex: i) }
                item.image = NSMenu.swatch(stickyColors[i])
                sub.addItem(item)
            }
        }
        if sticky.day != nil {
            menu.add(L("Unstick from Date"), symbol: "arrow.up.left.and.arrow.down.right") {
                store.placeSticky(sticky.id, on: nil, x: 0.5, y: 0.45)
            }
        }
        menu.addItem(.separator())
        menu.add(L("Remove Sticky Note"), symbol: "trash") { store.deleteSticky(sticky.id) }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    /// The day under a point (window coordinates), if any.
    private func day(at p: CGPoint, theme: Theme, s: CGFloat) -> Date? {
        guard gridFrame.contains(p) else { return nil }
        let L = GridLayout(size: gridFrame.size, s: s, columns: store.columns, header: store.alignWeekdays, quarters: theme.quarterRules)
        guard let hit = L.hit(CGPoint(x: p.x - gridFrame.minX, y: p.y - gridFrame.minY)) else { return nil }
        return store.date(month: hit.m, col: hit.c)
    }

    // MARK: Right-click menu

    private func showMenu(at p: CGPoint, event: NSEvent, view: NSView, theme: Theme, s: CGFloat) {
        let menu = NSMenu()
        if let date = day(at: p, theme: theme, s: s) {
            let header = NSMenuItem(title: date.formatted(.dateTime.weekday(.wide).month(.wide).day()), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.add(L("Open Day"), symbol: "square.and.pencil") { present(.day(date)) }
            menu.add(L("New Event…"), symbol: "calendar.badge.plus") { present(.event(store.newEventDraft(on: date))) }
            menu.submenu(L("Sticker"), symbol: "rectangle.fill") { sub in
                let current = store.singleDayTag(date)
                for tag in store.planner.tags {
                    let item = ClosureMenuItem(tag.displayName, checked: current == tag.id) { store.toggleHighlight(tag.id, on: date) }
                    item.image = NSMenu.swatch(tag.color)
                    sub.addItem(item)
                }
                sub.addItem(.separator())
                sub.add(L("New Sticker Color…")) { present(.tag(nil, back: .day(date))) }
            }
            menu.submenu(L("Mini Sticker"), symbol: "star.circle") { sub in
                let on = store.stickers(on: date)
                for kind in stickerKinds {
                    let item = ClosureMenuItem(kind.name, checked: on.contains(kind.id)) { store.toggleSticker(kind.id, on: date) }
                    item.image = NSMenu.swatch(kind.color, symbol: kind.symbol)
                    sub.addItem(item)
                }
            }
            menu.add(L("Block Out Days From Here…"), symbol: "arrow.left.and.right") { present(.block(store.newDraft(from: date, to: date))) }
            let counting = store.isNoteCountdown(date)
            menu.add(counting ? L("Stop Counting Down") : L("Count Down to This Day"), symbol: "hourglass") {
                store.setNoteCountdown(!counting, for: date)
            }
            menu.addItem(.separator())
        }
        let stickyDay = day(at: p, theme: theme, s: s)
        menu.add(stickyDay == nil ? L("Add Sticky Note Here") : L("Stick a Sticky Note on This Day"), symbol: "note.text") {
            store.showStickies = true
            if let stickyDay { store.addSticky(on: stickyDay) }
            else { store.addSticky(x: (p.x - bodyFrame.minX) / max(bodyFrame.width, 1), y: (p.y - bodyFrame.minY) / max(bodyFrame.height, 1)) }
        }
        menu.addItem(.separator())
        menu.add(L("Plan Your Year…"), symbol: "flag.checkered") { present(.plan) }
        menu.add(L("Go to Today"), symbol: "calendar") { store.goToToday() }
        menu.add(L("Search the Year…"), symbol: "magnifyingglass") {
            store.searchActive = true
            searchFocused = true
        }
        menu.submenu(L("View"), symbol: "eye") { sub in
            sub.add(L("Next 7 days panel"), checked: store.showAgenda) { withAnimation { store.showAgenda.toggle() } }
            sub.add(L("Sticky notes"), checked: store.showStickies) { store.showStickies.toggle() }
            sub.add(L("Holiday stickers"), checked: store.showHolidays) { store.showHolidays.toggle() }
            sub.add(L("Busy heatmap"), checked: store.heatmap) { store.heatmap.toggle() }
            sub.add(L("Cross off past days"), checked: store.crossOffPast) { store.crossOffPast.toggle() }
            sub.add(L("Line up weekends in columns"), checked: store.alignWeekdays) { store.alignWeekdays.toggle() }
        }
        menu.submenu(L("Theme"), symbol: "paintpalette") { sub in
            for t in ThemeID.allCases { sub.add(t.name, checked: store.theme == t) { store.pickTheme(t) } }
        }
        menu.add(L("Save This Year as an Image…"), symbol: "photo") { saveYearImage(from: view) }
        menu.addItem(.separator())
        menu.add(L("Settings…"), symbol: "gearshape") { openSettings(.general) }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    // MARK: Background

    @ViewBuilder
    private func background(_ theme: Theme, size: CGSize) -> some View {
        if let wall = theme.wall {
            wall
        } else if let paper = theme.paper {
            paper
        } else {
            ZStack {
                if let wallpaper {
                    Image(decorative: wallpaper, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                } else {
                    LinearGradient(colors: [Color(hex: 0x17191F), Color(hex: 0x08080B)], startPoint: .top, endPoint: .bottom)
                }
                theme.overlay
            }
        }
    }

    // MARK: Headers

    private var displayName: String {
        store.calendarName == CalendarPayload().calendarName ? L("THE BIG DESKTOP CALENDAR") : store.calendarName
    }

    private var titleText: String {
        let name = displayName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? String(store.year) : "\(name) \(store.year)"
    }

    /// Wall-calendar header: big centered title, countdown + progress on the left, controls on the right.
    private func posterHeader(_ theme: Theme, _ s: CGFloat, width: CGFloat) -> some View {
        let side = 300 * s   // both sides at least this wide, so the title stays centered when it can
        return HStack(alignment: .center, spacing: 12 * s) {
            VStack(alignment: .leading, spacing: 6 * s) {
                if store.showCountdowns {
                    let all = store.upcomingCountdowns
                    if let first = all.first {
                        countdownChip(title: first.countdown.title, days: first.days, date: first.date, theme, s)
                    }
                    if all.count > 1 {
                        HStack(spacing: 6 * s) {
                            countdownChip(title: all[1].countdown.title, days: all[1].days, date: all[1].date, theme, s)
                            if all.count > 2 { moreCountdowns(all.count - 2, theme, s) }
                        }
                    }
                }
                if store.showProgress { progressBar(theme, s, width: 150 * s, short: true) }
            }
            .fixedSize()
            .frame(minWidth: side, alignment: .leading)
            Text(verbatim: titleText)
                .font(theme.title(64 * s))
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .frame(maxWidth: .infinity)
                .layoutPriority(-1)   // the title gives way; the controls never get covered
            controls(theme, s)
                .fixedSize()
                .frame(minWidth: side, alignment: .trailing)
        }
        .padding(.bottom, 10 * s)
    }

    private func header(_ theme: Theme, _ s: CGFloat) -> some View {
        let countdowns = store.showCountdowns ? Array(store.upcomingCountdowns.prefix(3)) : []
        return HStack(alignment: .center, spacing: 14 * s) {
            VStack(alignment: .leading, spacing: 4 * s) {
                if !store.calendarName.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(displayName)
                        .font(.system(size: 12 * s, weight: .heavy))
                        .tracking(2 * s)
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 18 * s) {
                    Text(verbatim: String(store.year))
                        .font(theme.title(68 * s))
                        .tracking(-1.5 * s)
                        .foregroundStyle(theme.ink)
                    HStack(spacing: 8 * s) {
                        ForEach(countdowns, id: \.countdown.id) { cd in
                            countdownChip(title: cd.countdown.title, days: cd.days, date: cd.date, theme, s)
                        }
                        if store.showCountdowns, store.upcomingCountdowns.count > countdowns.count {
                            moreCountdowns(store.upcomingCountdowns.count - countdowns.count, theme, s)
                        }
                    }
                }
                if store.showProgress { progressBar(theme, s, width: 260 * s, short: false) }
            }
            Spacer(minLength: 20)
            controls(theme, s)
        }
        .padding(.bottom, 10 * s)
    }

    private func progressBar(_ theme: Theme, _ s: CGFloat, width: CGFloat, short: Bool) -> some View {
        let p = store.yearProgress
        let frac = Double(p.day) / Double(max(p.total, 1))
        let text: String = {
            if p.day == 0 { return L("%@ days left", String(p.total)) }
            if p.day == p.total { return L("Year complete") }
            if AppLanguage.preferred != .english {
                let percent = short ? "" : " · \(Int(frac * 100))%"
                return "\(p.day)/\(p.total)\(percent) · " + L("%@ days left", String(p.total - p.day))
            }
            return short ? "Day \(p.day) of \(p.total) · \(p.total - p.day) left"
                         : "Day \(p.day) of \(p.total)  ·  \(Int(frac * 100))%  ·  \(p.total - p.day) days left"
        }()
        return HStack(spacing: 8 * s) {
            ZStack(alignment: .leading) {
                Capsule().fill(theme.ink.opacity(0.12))
                Capsule().fill(theme.accent).frame(width: width * frac)
            }
            .frame(width: width, height: 5 * s)
            Text(text)
                .font(theme.number(12 * s))
                .monospacedDigit()
                .foregroundStyle(theme.inkSoft)
        }
    }

    /// "+N more": click for every countdown, or hold Shift over it.
    private func moreCountdowns(_ n: Int, _ theme: Theme, _ s: CGFloat) -> some View {
        Button { present(.countdowns) } label: {
            Text("+\(n) more")
                .font(.system(size: 13 * s, weight: .bold))
                .foregroundStyle(theme.onAccent)
                .padding(.horizontal, 10 * s)
                .padding(.vertical, 5 * s)
                .background(RoundedRectangle(cornerRadius: 7 * s, style: .continuous).fill(theme.accent))
                .fixedSize()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("See every countdown (or hold Shift over this)")
        .background(GeometryReader { g in Color.clear.preference(key: CountdownMoreFrameKey.self, value: g.frame(in: .named("root"))) })
    }

    private func countdownChip(title: String, days: Int, date: Date, _ theme: Theme, _ s: CGFloat) -> some View {
        Button { present(.day(date)) } label: {
            HStack(spacing: 6 * s) {
                Image(systemName: "hourglass")
                Text(title).lineLimit(1).frame(maxWidth: 170 * s, alignment: .leading)
                Text(days == 0 ? L("Today") : days == 1 ? L("Tomorrow") : L("%@ days", String(days))).fontWeight(.bold).lineLimit(1)
            }
            .fixedSize()
            .font(.system(size: 13 * s, weight: .medium))
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 11 * s)
            .padding(.vertical, 5 * s)
            .background(Capsule().fill(theme.field))
            .overlay(Capsule().strokeBorder(theme.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func controls(_ theme: Theme, _ s: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 8 * s) {
            if store.desktopButtonTop { desktopButton(theme, s) }
            controlRow(theme, s)
        }
        // Keep the header footprint stable when swapping between the canvas
        // bitmap, Shift preview and in-place editor.
        .opacity(bridge.isEditing ? 1 : 0)
        .allowsHitTesting(bridge.isEditing)
        .accessibilityHidden(!bridge.isEditing)
    }

    private func popThemeMenu() {
        let menu = NSMenu()
        for t in ThemeID.allCases { menu.add(t.name, checked: store.theme == t) { store.pickTheme(t) } }
        menu.addItem(.separator())
        menu.add(L("More in Settings…")) { openSettings(.look) }
        let mouse = NSEvent.mouseLocation
        guard let window = NSApp.windows.first(where: { $0 is DesktopWindow && $0.isVisible && $0.frame.contains(mouse) }),
              let view = window.contentView else { return }
        menu.popUp(positioning: nil, at: view.convert(window.convertPoint(fromScreen: mouse), from: nil), in: view)
    }

    private func desktopButton(_ theme: Theme, _ s: CGFloat) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) { drawerOpen.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: drawerOpen ? "xmark" : "folder.fill")
                Text(L("Desktop"))
            }
            .font(.system(size: 13 * s, weight: .semibold))
            .foregroundStyle(drawerOpen ? theme.onAccent : theme.ink)
            .padding(.horizontal, 16 * s)
            .padding(.vertical, 9 * s)
            .background(Capsule().fill(drawerOpen ? theme.accent : theme.ink.opacity(0.08)))
            .overlay(Capsule().strokeBorder(theme.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Your Desktop folder")
    }

    private func controlRow(_ theme: Theme, _ s: CGFloat) -> some View {
        HStack(spacing: 8 * s) {
            if store.searchActive {
                HStack(spacing: 6 * s) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.inkSoft)
                    TextField(L("Search the year"), text: $store.searchQuery)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .frame(width: 150 * s)
                    if !store.searchQuery.isEmpty {
                        Text("\(store.searchMatches.count)").foregroundStyle(theme.inkSoft).fixedSize()
                    }
                    Button { store.searchQuery = ""; store.searchActive = false } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.inkSoft)
                }
                .font(.system(size: 13.5 * s))
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 12 * s)
                .padding(.vertical, 8 * s)
                .background(Capsule().fill(theme.ink.opacity(0.08)))
            } else {
                PillButton(icon: "magnifyingglass", theme: theme, s: s) {
                    store.searchActive = true
                    searchFocused = true
                }
                .help("Search the year (⌘F)")
            }
            PillButton(icon: "flag.checkered", theme: theme, s: s) { present(.plan) }
                .help("Plan your year: 1 Misogi, 6 mini adventures, 4 habits")
            PillButton(icon: "paintpalette", theme: theme, s: s) { popThemeMenu() }
                .help(L("Switch the look"))
            PillButton(icon: "gearshape", theme: theme, s: s) { openSettings(.general) }
                .help(L("Settings (or right-click anywhere)"))
            PillButton(icon: "chevron.left", theme: theme, s: s) { store.shiftYear(-1) }
            PillButton(label: L("Today"), theme: theme, s: s) { store.goToToday() }
            PillButton(icon: "chevron.right", theme: theme, s: s) { store.shiftYear(1) }
        }
    }

    /// Keep the finished calendar: the year as a picture, just as it hangs on the desktop.
    private func saveYearImage(from view: NSView) {
        // A copy of what's on screen (redrawing the grid off screen can't draw everything).
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(titleText).png"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { try? png.write(to: url) }
    }

    // MARK: Footer: sticker kit + desktop

    private func kit(_ theme: Theme, _ s: CGFloat, compact: Bool) -> some View {
        HStack(spacing: 10 * s) {
            quickKit(theme, s, compact: compact)
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) { sheetOpen.toggle(); drawerOpen = false }
            } label: {
                HStack(spacing: 5 * s) {
                    Image(systemName: sheetOpen ? "xmark" : "square.grid.2x2.fill")
                    if !compact { Text(L("All stickers")) }
                }
                .font(.system(size: 12 * s, weight: .semibold))
                .foregroundStyle(sheetOpen ? theme.onAccent : theme.ink)
                .padding(.horizontal, 10 * s)
                .padding(.vertical, 6 * s)
                .background(Capsule().fill(sheetOpen ? theme.accent : theme.ink.opacity(0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("The whole sticker kit: holidays, birthdays, Misogi, stars, checks")
        }
    }

    private func quickKit(_ theme: Theme, _ s: CGFloat, compact: Bool) -> some View {
        StickerKit(store: store, theme: theme, s: s, compact: compact,
                   onEdit: { present(.tag($0, back: nil)) },
                   onNew: { present(.tag(nil, back: nil)) },
                   onSticky: {
                       store.showStickies = true
                       // On today when it's on screen; looking at another year, a free note on that year.
                       if store.position(of: store.today) != nil { store.addSticky(on: store.today) }
                       else { store.addSticky(x: 0.5, y: 0.45) }
                   })
    }

    private func footer(_ theme: Theme, _ s: CGFloat) -> some View {
        HStack(spacing: 14 * s) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14 * s) {
                    kit(theme, s, compact: false)
                    if store.showHints {
                        TimelineView(.periodic(from: .now, by: 12)) { context in
                            let tip = calendarTips[Int(context.date.timeIntervalSince1970 / 12) % calendarTips.count]
                            Label(tip, systemImage: "lightbulb")
                                .font(.system(size: 11 * s))
                                .foregroundStyle(theme.inkSoft)
                                .lineLimit(1)
                                .fixedSize()
                                .id(tip)
                                .transition(.opacity)
                        }
                    }
                }
                kit(theme, s, compact: false)
                kit(theme, s, compact: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !store.desktopButtonTop {
                desktopButton(theme, s)
                    .opacity(bridge.isEditing ? 1 : 0)
                    .allowsHitTesting(bridge.isEditing)
                    .accessibilityHidden(!bridge.isEditing)
            }
        }
        .padding(.top, 10 * s)
    }
}

/// The sheet of stickers along the bottom: drag one onto a day. Click a color sticker to edit it.
struct StickerKit: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let s: CGFloat
    var compact = false
    let onEdit: (String) -> Void
    let onNew: () -> Void
    let onSticky: () -> Void

    var body: some View {
        HStack(spacing: (compact ? 7 : 10) * s) {
            // A pad of sticky notes: drag one onto a day (it shrinks to fit), or click for one on today.
            HStack(spacing: 5 * s) {
                ZStack {
                    Rectangle().fill(stickyColors[0].opacity(0.85)).frame(width: 18 * s, height: 16 * s).offset(x: 2 * s, y: 2 * s)
                    Rectangle().fill(stickyColors[0]).frame(width: 18 * s, height: 16 * s)
                        .overlay(alignment: .top) { Rectangle().fill(.black.opacity(0.06)).frame(height: 4 * s) }
                        .shadow(color: .black.opacity(0.25), radius: 0.8 * s, y: 0.8 * s)
                }
                if !compact {
                    Text(L("Sticky")).font(.custom(sharpieFont, size: 13 * s)).foregroundStyle(theme.ink)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onSticky() }
            .onDrag { NSItemProvider(object: "bigcal-sticky:0" as NSString) }
            .help("Sticky note · drag onto a day, or click to stick one on today")
            Rectangle().fill(theme.line).frame(width: 1, height: 16 * s)

            ForEach(store.planner.tags) { tag in
                HStack(spacing: 5 * s) {
                    RoundedRectangle(cornerRadius: 2.5 * s)
                        .fill(tag.color)
                        .frame(width: 20 * s, height: 13 * s)
                        .shadow(color: .black.opacity(0.25), radius: 0.8 * s, y: 0.8 * s)
                    if !compact {
                        Text(tag.displayName)
                            .font(.custom(sharpieFont, size: 13 * s))
                            .foregroundStyle(theme.ink)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { onEdit(tag.id) }
                .onDrag { NSItemProvider(object: "bigcal-sticker:\(tag.id)" as NSString) }
                .help("\(tag.name) · drag onto a day to stick it · click to rename or recolor")
            }
            Rectangle().fill(theme.line).frame(width: 1, height: 16 * s)
            ForEach(stickerKinds, id: \.id) { kind in
                MiniStickerBadge(kind: kind, size: 18 * s)
                .contentShape(Circle())
                .onDrag { NSItemProvider(object: "bigcal-mini:\(kind.id)" as NSString) }
                .help("\(kind.name) · drag onto a day")
            }
            Button(action: onNew) {
                HStack(spacing: 4 * s) {
                    Image(systemName: "plus")
                    if !compact { Text(L("New color")) }
                }
                .font(.system(size: 12 * s, weight: .semibold))
                .foregroundStyle(theme.inkSoft)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Add a sticker color")
        }
    }
}

/// The little button that brings the calendar back while your real desktop is showing.
struct ReturnPill: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                Text(L("Calendar"))
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(Capsule().fill(Color.black.opacity(hovering ? 0.72 : 0.58)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.2)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Shift-hover

/// Hold Shift over a day: a bubble with everything on it opens right beside the box, and follows the
/// pointer from day to day until Shift is let go. Read-only; click the day to change things.
struct ShiftPeekLayer: View {
    let hover: ShiftHover
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let s: CGFloat
    let gridFrame: CGRect
    let moreFrame: CGRect
    let size: CGSize
    @State private var bubble = CGSize(width: 300, height: 160)

    var body: some View {
        if let p = hover.point, moreFrame.width > 0, moreFrame.insetBy(dx: -4, dy: -4).contains(p) {
            let margin: CGFloat = 12
            CountdownPeek(store: store, theme: theme)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { bubble = $0 }
                .offset(x: min(max(margin, moreFrame.minX), size.width - bubble.width - margin), y: moreFrame.maxY + 8)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .allowsHitTesting(false)
        } else if let p = hover.point, let (date, cell) = dayAndBox(at: p) {
            let gap = 10 * s, margin: CGFloat = 12
            let right = cell.maxX + gap
            let x = right + bubble.width <= size.width - margin ? right : max(margin, cell.minX - gap - bubble.width)
            let y = min(max(margin, cell.minY - 6 * s), max(margin, size.height - bubble.height - margin))
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .strokeBorder(theme.accent, lineWidth: 2.5 * s)
                    .frame(width: cell.width, height: cell.height)
                    .offset(x: cell.minX, y: cell.minY)
                DayPeek(date: date, store: store, theme: theme)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { bubble = $0 }
                    .offset(x: x, y: y)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    /// The day under a point and its box, both in window coordinates.
    private func dayAndBox(at p: CGPoint) -> (Date, CGRect)? {
        guard gridFrame.width > 0, gridFrame.contains(p) else { return nil }
        let L = GridLayout(size: gridFrame.size, s: s, columns: store.columns, header: store.alignWeekdays, quarters: theme.quarterRules)
        guard let hit = L.hit(CGPoint(x: p.x - gridFrame.minX, y: p.y - gridFrame.minY)),
              let date = store.date(month: hit.m, col: hit.c) else { return nil }
        return (date, L.cellRect(hit.m, hit.c).offsetBy(dx: gridFrame.minX, dy: gridFrame.minY))
    }
}

/// One short tip at a time along the bottom, so it fits next to the sticker kit even on a laptop.
var calendarTips: [String] { [
    L("Click a day to write on it"),
    L("Drag across days to block them out"),
    L("Hold Shift over a day to peek at it"),
    L("Drag a sticker from the kit onto any day"),
] }

/// Shown while picking a day for the year plan.
struct PickBanner: View {
    let pick: CalendarRootView.Pick
    let theme: Theme
    let s: CGFloat
    let onCancel: () -> Void

    private static let stretches = ["Jan–Feb", "Mar–Apr", "May–Jun", "Jul–Aug", "Sep–Oct", "Nov–Dec"]

    var body: some View {
        HStack(spacing: 12 * s) {
            Image(systemName: pick == .misogi ? "star.circle.fill" : "mountain.2.fill")
            Group {
                switch pick {
                case .misogi: Text("Click the day of your Misogi")
                case .adventure(let i): Text("Click a day in \(Self.stretches[min(max(i, 0), 5)]) for a mini adventure")
                }
            }
            .font(.system(size: 14 * s, weight: .semibold))
            Button(L("Cancel"), action: onCancel)
                .buttonStyle(.plain)
                .font(.system(size: 13 * s, weight: .semibold))
                .padding(.horizontal, 10 * s).padding(.vertical, 4 * s)
                .background(Capsule().fill(Color.white.opacity(0.22)))
        }
        .foregroundStyle(theme.onAccent)
        .padding(.horizontal, 18 * s)
        .padding(.vertical, 10 * s)
        .background(Capsule().fill(theme.accent))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
    }
}
