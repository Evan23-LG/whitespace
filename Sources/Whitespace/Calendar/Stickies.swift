import AppKit
import SwiftUI

// MARK: - Sticky notes

/// All sticky notes for the year on display. Free ones sit at a fraction of the calendar's size;
/// ones stuck on a date shrink to fit that date's box.
struct StickyLayer: View {
    @ObservedObject var store: CalendarStore
    let s: CGFloat
    let grid: CGRect          // the year grid, in this layer's coordinates
    let layout: GridLayout?   // how the grid is laid out (nil until it's been measured)

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                ForEach(store.stickiesThisYear) { sticky in
                    StickyView(sticky: sticky, store: store, area: g.size, s: s, grid: grid, layout: layout)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
    }
}

struct StickyView: View {
    let sticky: Sticky
    @ObservedObject var store: CalendarStore
    let area: CGSize
    let s: CGFloat
    let grid: CGRect
    let layout: GridLayout?
    @State private var drag: CGSize = .zero
    @State private var dragging = false
    @State private var text = ""
    @State private var baseline = ""   // the text when writing began; only a screen where it changed saves
    @State private var hovering = false
    @FocusState private var focused: Bool

    private var editing: Bool { store.editingStickyID == sticky.id }
    /// Searching for something this note doesn't say: it fades back with the rest.
    private var fadedBySearch: Bool {
        let q = store.searchQuery.trimmingCharacters(in: .whitespaces)
        return !q.isEmpty && !sticky.text.localizedCaseInsensitiveContains(q)
    }
    private var color: Color { stickyColors[((sticky.colorIndex % stickyColors.count) + stickyColors.count) % stickyColors.count] }
    private var fullSize: CGSize { freeStickySize(s: s, layout: layout) }

    /// The box a date's sticky shrinks into: the date's square, below its number.
    private func box(for date: Date) -> CGRect? {
        guard let L = layout, let pos = store.position(of: date) else { return nil }
        let r = L.cellRect(pos.m, pos.c).offsetBy(dx: grid.minX, dy: grid.minY)
        return CGRect(x: r.minX + 1.5 * s, y: r.minY + L.numberH - 1 * s, width: r.width - 3 * s, height: r.height - L.numberH - 1 * s)
    }

    private func date(at p: CGPoint) -> Date? {
        guard let L = layout, let hit = L.hit(CGPoint(x: p.x - grid.minX, y: p.y - grid.minY)) else { return nil }
        return store.date(month: hit.m, col: hit.c)
    }

    private var stuckBox: CGRect? { sticky.day.flatMap(store.date(fromKey:)).flatMap(box(for:)) }

    /// Where the note's center is when it's at rest.
    private var restCenter: CGPoint {
        if let b = stuckBox { return CGPoint(x: b.midX, y: b.midY) }
        return freeStickyCenter(sticky, area: area, grid: grid, size: fullSize)
    }

    var body: some View {
        let center = CGPoint(x: restCenter.x + drag.width, y: restCenter.y + drag.height)
        // While dragging over a date, preview it shrunk into that box.
        let target = dragging ? date(at: center).flatMap(box(for:)) : nil
        let small = !editing && (dragging ? target != nil : stuckBox != nil)
        let size: CGSize = small ? (target ?? stuckBox)!.size : fullSize
        let position = (dragging && target != nil) ? CGPoint(x: target!.midX, y: target!.midY)
                     : (editing && stuckBox != nil) ? clampedEditCenter(around: restCenter) : center
        let fontSize = small ? min(size.height * 0.42, 15 * s) : 19 * s

        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(color)
                .overlay(alignment: .top) { Rectangle().fill(Color.black.opacity(0.05)).frame(height: small ? size.height * 0.14 : 18 * s) }
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.07)], startPoint: .top, endPoint: .bottom).frame(height: size.height * 0.2)
                }
                .shadow(color: .black.opacity(dragging ? 0.4 : 0.25), radius: dragging ? 14 * s : (small ? 2 * s : 5 * s), x: 1, y: dragging ? 10 * s : (small ? 1.5 * s : 4 * s))

            if editing {
                TextEditor(text: $text)
                    .font(.custom(sharpieFont, size: 16 * s))
                    .foregroundStyle(markerInk)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(.horizontal, 8 * s)
                    .padding(.top, 20 * s)
                    .padding(.bottom, 6 * s)
            } else {
                Text(sticky.text.isEmpty ? (small ? "" : "Double-click to write") : sticky.text)
                    .font(.custom(sharpieFont, size: fontSize))
                    .foregroundStyle(markerInk.opacity(sticky.text.isEmpty ? 0.35 : 1))
                    .lineLimit(small ? 3 : 14)
                    .minimumScaleFactor(0.25)   // whatever you write shrinks to fit
                    .multilineTextAlignment(small ? .center : .leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: small ? .center : .topLeading)
                    .padding(.horizontal, small ? 2 * s : 12 * s)
                    .padding(.top, small ? size.height * 0.12 : 22 * s)
                    .padding(.bottom, small ? 1 * s : 8 * s)
            }

            if editing {
                // Finishing is obvious: a Done check, ⌘↩, Esc, or clicking anywhere else.
                HStack(spacing: 4 * s) {
                    Text("⌘↩ or Esc").font(.system(size: 8.5 * s, weight: .medium)).foregroundStyle(markerInk.opacity(0.45))
                    Button { store.deleteSticky(sticky.id) } label: {
                        Image(systemName: "trash.circle.fill")
                            .font(.system(size: 15 * s, weight: .semibold))
                            .foregroundStyle(markerInk.opacity(0.5))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove this sticky note")
                    Button { store.editingStickyID = nil } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15 * s, weight: .semibold))
                            .foregroundStyle(markerInk.opacity(0.75))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(L("Done"))
                }
                .padding(.top, 2 * s)
                .padding(.trailing, 4 * s)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if hovering && !editing && !dragging {
                Button { store.deleteSticky(sticky.id) } label: {
                    Image(systemName: small ? "xmark.circle.fill" : "xmark")
                        .font(.system(size: small ? min(11 * s, size.width * 0.32) : 9 * s, weight: .bold))
                        .foregroundStyle(markerInk.opacity(small ? 0.55 : 0.6))
                        .frame(width: small ? min(16 * s, size.width * 0.45) : 18 * s, height: small ? min(16 * s, size.height * 0.45) : 18 * s)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .help("Remove this sticky note")
            }
        }
        .frame(width: size.width, height: size.height)
        .rotationEffect(.degrees(editing ? 0 : (small ? sticky.rotation * 0.5 : sticky.rotation)))
        .scaleEffect(dragging && target == nil ? 1.04 : 1)
        .position(position)
        .zIndex(editing || dragging ? 10 : (small ? 0 : 1))
        .onHover { hovering = $0 }
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { v in
                    dragging = true
                    drag = v.translation
                }
                .onEnded { v in
                    let end = CGPoint(x: restCenter.x + v.translation.width, y: restCenter.y + v.translation.height)
                    if let day = date(at: end) {
                        store.placeSticky(sticky.id, on: day)          // snap into that date's box
                    } else {
                        store.placeSticky(sticky.id, on: nil,
                                          x: end.x / max(area.width, 1), y: end.y / max(area.height, 1))
                    }
                    dragging = false
                    drag = .zero
                },
            including: editing ? .subviews : .all
        )
        .onTapGesture(count: 2) { store.editingStickyID = sticky.id }
        .contextMenu {
            Button(L("Write on It")) { store.editingStickyID = sticky.id }
            Menu(L("Color")) {
                ForEach(0..<stickyColors.count, id: \.self) { i in
                    Button(stickyColorNames[i]) { store.updateSticky(sticky.id, colorIndex: i) }
                }
            }
            if sticky.day != nil {
                Button(L("Unstick from Date")) {
                    store.placeSticky(sticky.id, on: nil, x: restCenter.x / max(area.width, 1) + 0.04, y: restCenter.y / max(area.height, 1) + 0.06)
                }
            }
            Divider()
            Button(L("Remove Sticky Note")) { store.deleteSticky(sticky.id) }
        }
        .opacity(fadedBySearch && !editing ? 0.22 : 1)
        .help(small && !sticky.text.isEmpty ? sticky.text : "")
        .onChange(of: editing) { _, now in
            if now {
                text = sticky.text
                baseline = sticky.text
                focused = true
            } else if text != baseline {
                store.updateSticky(sticky.id, text: text)
                baseline = text
            }
        }
        .onChange(of: focused) { _, now in
            if !now && editing { store.editingStickyID = nil }
        }
        .task(id: text) {
            guard editing, text != sticky.text else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { store.updateSticky(sticky.id, text: text) }
        }
        .onAppear {
            text = sticky.text
            baseline = sticky.text
            if editing { focused = true }
        }
        .onDisappear {
            if text != baseline { store.updateSticky(sticky.id, text: text) }   // the year changed mid-sentence
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: small)
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: editing)
    }

    /// A date's sticky opens full size for writing, kept on screen.
    private func clampedEditCenter(around p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, fullSize.width / 2 + 4), area.width - fullSize.width / 2 - 4),
                y: min(max(p.y, fullSize.height / 2 + 4), area.height - fullSize.height / 2 - 4))
    }
}

/// A free sticky note's size: scaled to the grid's rows so it never swamps a short screen.
func freeStickySize(s: CGFloat, layout: GridLayout?) -> CGSize {
    let h = max(96 * s, min(140 * s, (layout?.rowH ?? 74 * s) * 1.9))
    return CGSize(width: h * 1.15, height: h)
}

/// Where a free sticky note rests: its saved spot, kept on the calendar grid so it never covers
/// the header, the buttons, the footer, or the next-7-days panel.
func freeStickyCenter(_ sticky: Sticky, area: CGSize, grid: CGRect, size: CGSize) -> CGPoint {
    let bounds = grid.width > size.width && grid.height > size.height ? grid : CGRect(origin: .zero, size: area)
    return CGPoint(x: min(max(sticky.x * area.width, bounds.minX + size.width / 2), bounds.maxX - size.width / 2),
                   y: min(max(sticky.y * area.height, bounds.minY + size.height / 2), bounds.maxY - size.height / 2))
}

// MARK: - Menus

/// NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, checked: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}

extension NSMenu {
    func add(_ title: String, symbol: String? = nil, checked: Bool = false, _ handler: @escaping () -> Void) {
        addItem(ClosureMenuItem(title, symbol: symbol, checked: checked, handler: handler))
    }

    func submenu(_ title: String, symbol: String? = nil, _ build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        let sub = NSMenu(title: title)
        build(sub)
        item.submenu = sub
        addItem(item)
    }

    /// A colored dot image for menu items (highlighter colors, sticker colors).
    static func swatch(_ color: Color, symbol: String? = nil) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor(color).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            if let symbol, let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 7, weight: .bold)) {
                let tinted = NSImage(size: sym.size, flipped: false) { r in
                    sym.draw(in: r)
                    NSColor.white.set()
                    r.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(x: (size.width - sym.size.width) / 2, y: (size.height - sym.size.height) / 2,
                                       width: sym.size.width, height: sym.size.height))
            }
            return true
        }
        return image
    }
}

// MARK: - The sticker sheet: the whole kit, drag anything onto a day

struct StickerSheet: View {
    @ObservedObject var store: CalendarStore
    let theme: Theme
    let onClose: () -> Void
    let onNewColor: () -> Void
    var onDragStart: () -> Void = {}   // the kit gets out of the way so the whole calendar is reachable

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Sticker kit")).font(theme.title(22)).foregroundStyle(theme.ink)
                Text(L("drag anything onto a day")).font(.system(size: 12)).foregroundStyle(theme.inkSoft)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.ink)
                        .frame(width: 26, height: 26).background(Circle().fill(theme.field))
                }
                .buttonStyle(.plain)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("Color stickers · write on them with a click") {
                        FlowLayout(spacing: 8) {
                            ForEach(store.planner.tags) { tag in
                                draggable("bigcal-sticker:\(tag.id)", help: tag.name) {
                                    VStack(spacing: 3) {
                                        RoundedRectangle(cornerRadius: 3).fill(tag.color)
                                            .frame(width: 34, height: 42)
                                            .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                                        Text(tag.displayName).font(.custom(sharpieFont, size: 12)).foregroundStyle(theme.ink).lineLimit(1)
                                    }
                                    .frame(width: 64)
                                }
                            }
                            Button(action: onNewColor) {
                                VStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 3).strokeBorder(theme.inkSoft, style: SwiftUI.StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                        .frame(width: 34, height: 42)
                                        .overlay(Image(systemName: "plus").foregroundStyle(theme.inkSoft))
                                    Text(L("New color")).font(.system(size: 11)).foregroundStyle(theme.inkSoft)
                                }
                                .frame(width: 64)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(alignment: .top, spacing: 28) {
                        section("Birthdays · write the name") {
                            draggable("bigcal-special:birthday", help: L("Birthday")) {
                                RoundedRectangle(cornerRadius: 3).fill(birthdayLavender)
                                    .frame(width: 92, height: 26)
                                    .overlay(alignment: .trailing) {
                                        Image(systemName: "birthday.cake.fill").foregroundStyle(.white).padding(.trailing, 6)
                                    }
                                    .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                            }
                        }
                        section("Misogi · your one big goal") {
                            HStack(spacing: 12) {
                                draggable("bigcal-special:misogi", help: "Misogi (planned)") { MisogiSeal(gold: false, size: 40) }
                                draggable("bigcal-special:misogiGold", help: "Misogi (achieved)") { MisogiSeal(gold: true, size: 40) }
                            }
                        }
                    }

                    section("Stars, checks & adventures") {
                        HStack(spacing: 12) {
                            ForEach(stickerKinds, id: \.id) { kind in
                                draggable("bigcal-mini:\(kind.id)", help: kind.name) {
                                    VStack(spacing: 3) {
                                        MiniStickerBadge(kind: kind, size: 30)
                                        Text(kind.name).font(.system(size: 10.5)).foregroundStyle(theme.inkSoft).lineLimit(1)
                                    }
                                    .frame(width: 64)
                                }
                            }
                        }
                    }

                    section("Sticky notes · they shrink to fit a day") {
                        HStack(spacing: 10) {
                            ForEach(0..<stickyColors.count, id: \.self) { i in
                                draggable("bigcal-sticky:\(i)", help: "\(stickyColorNames[i]) sticky note") {
                                    Rectangle().fill(stickyColors[i]).frame(width: 34, height: 30)
                                        .overlay(alignment: .top) { Rectangle().fill(.black.opacity(0.06)).frame(height: 6) }
                                        .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1.5)
                                }
                            }
                        }
                    }

                    section(L("Holiday stickers")) {
                        HolidaySourcePicker(store: store)
                        Toggle(L("Put this year's holidays on the calendar for me"), isOn: $store.showHolidays)
                            .toggleStyle(.switch)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.ink)
                        FlowLayout(spacing: 5) {
                            ForEach(HolidaySubscriptions.shared.stickers(store.holidaySource, year: store.year)) { h in
                                draggable("bigcal-holiday:\(h.name)", help: "\(h.name) · \(h.date.formatted(.dateTime.month(.abbreviated).day()))") {
                                    Text(h.name)
                                        .font(.custom("DINCondensed-Bold", size: 11.5))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.top, 3)
                                        .padding(.bottom, 1)
                                        .background(RoundedRectangle(cornerRadius: 2.5).fill(holidayBlue))
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(18)
        .frame(width: 660, height: 470)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(theme.line))
        .shadow(color: .black.opacity(theme.dark ? 0.5 : 0.2), radius: 30, y: 10)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(1).foregroundStyle(theme.inkSoft)
            content()
        }
    }

    private func draggable<Content: View>(_ payload: String, help: String, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .contentShape(Rectangle())
            .onDrag {
                DispatchQueue.main.async { onDragStart() }
                return NSItemProvider(object: payload as NSString)
            }
            .help("\(help) · drag onto a day")
    }
}
