import AppKit
import SwiftUI

/// The calendar's own settings panel. The original app opened a separate
/// Settings window from `openSettings(_:)` via `.bigCalendarOpenSettings`
/// (that observer lived in the un-ported `App.swift`), so gear / "Settings…"
/// did nothing here. This panel edits the SAME live `CalendarStore` the
/// in-place editor shows: every switch updates the calendar immediately and
/// reaches the element through the existing `onPersist` → payload path.
struct CalendarSettingsView: View {
    @ObservedObject var store: CalendarStore
    let onDone: () -> Void

    private var accent: Color { .accentColor }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    section(L("Look")) {
                        VStack(alignment: .leading, spacing: 10) {
                            themeGrid
                            backgroundOpacityControl
                        }
                    }
                    section(L("View")) { viewToggles }
                    section(L("Calendar")) { calendarFields }
                    Text(L("Calendar data is saved with this board."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("Done"), action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 560, height: 840)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .heavy))
                .tracking(1.2)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private var themeGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
            ForEach(ThemeID.allCases) { t in
                Button { store.pickTheme(t) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: store.theme == t ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(store.theme == t ? accent : Color.secondary)
                        Text(t.name)
                            .font(.system(size: 13, weight: store.theme == t ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(store.theme == t ? accent.opacity(0.16) : Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(store.theme == t ? accent : Color.clear, lineWidth: 1.2))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var backgroundOpacityControl: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(L("Background opacity")).font(.system(size: 13, weight: .medium))
                Spacer()
                Text("\(Int((store.backgroundOpacity * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                ForEach([(L("Solid"), 1.0), (L("Half"), 0.55), (L("Ghost"), 0.0)], id: \.0) { label, value in
                    Button(label) { store.backgroundOpacity = value }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(abs(store.backgroundOpacity - value) < 0.01 ? Color.white : Color.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(abs(store.backgroundOpacity - value) < 0.01 ? Color.accentColor : Color.primary.opacity(0.08)))
                }
            }
            Slider(value: $store.backgroundOpacity, in: 0...1)
            Text(L("At 0%, only the grid, text and stickers remain."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text(L("Text contrast")).font(.system(size: 13, weight: .medium))
                Spacer()
                ForEach([(L("Auto"), "auto"), (L("Dark ink"), "dark"), (L("Light ink"), "light")], id: \.1) { label, mode in
                    Button(label) { store.inkMode = mode }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(store.inkMode == mode ? Color.white : Color.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(store.inkMode == mode ? accent : Color.primary.opacity(0.08)))
                }
            }
            .padding(.top, 2)
            Text(L("Auto adjusts text to the background."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var viewToggles: some View {
        VStack(alignment: .leading, spacing: 5) {
            toggle(L("Next 7 days panel"), $store.showAgenda)
            toggle(L("Sticky notes"), $store.showStickies)
            toggle(L("Holiday stickers"), $store.showHolidays)
            HolidaySourcePicker(store: store).padding(.bottom, 6)
            toggle(L("Countdowns"), $store.showCountdowns)
            toggle(L("Year progress"), $store.showProgress)
            toggle(L("Cross off past days"), $store.crossOffPast)
            toggle(L("Line up weekends in columns"), $store.alignWeekdays)
            toggle(L("Busy heatmap"), $store.heatmap)
        }
    }

    private func toggle(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium))
            }
        }
        .toggleStyle(.switch)
    }

    private var calendarFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(L("Name"))
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 52, alignment: .leading)
                TextField(L("THE BIG DESKTOP CALENDAR"), text: $store.calendarName)
                    .textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 10) {
                Text(L("Year"))
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 52, alignment: .leading)
                Button { store.shiftYear(-1) } label: { Image(systemName: "chevron.left") }
                Text(verbatim: String(store.year))
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 54)
                Button { store.shiftYear(1) } label: { Image(systemName: "chevron.right") }
                Spacer()
                Button(L("Go to Today")) { store.goToToday() }
            }
        }
    }
}

/// Floating settings window (replaces the original Settings window, which used
/// macOS-14-only APIs and desktop-only tabs that aren't ported).
@MainActor
final class CalendarSettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSPanel?
    private var hosting: NSHostingController<CalendarSettingsView>?
    private var onClose: (() -> Void)?

    var isOpen: Bool { window != nil }

    func show(store: CalendarStore, tab: SettingsTab, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let view = CalendarSettingsView(store: store) { [weak self] in self?.close() }
        if let h = hosting, let w = window {
            h.rootView = view
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let h = NSHostingController(rootView: view)
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 840),
                        styleMask: [.titled, .closable, .utilityWindow],
                        backing: .buffered, defer: false)
        w.title = L("Big Desktop Calendar Settings")
        w.isFloatingPanel = true
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.contentViewController = h
        w.delegate = self
        w.center()
        window = w
        hosting = h
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard window != nil else { return }
        window?.close()   // windowWillClose clears state + calls onClose
    }

    func windowWillClose(_ notification: Notification) {
        let cb = onClose
        onClose = nil
        window = nil
        hosting = nil
        cb?()
    }
}

struct HolidaySourcePicker: View {
    @ObservedObject var store: CalendarStore
    @ObservedObject private var subscriptions = HolidaySubscriptions.shared
    @State private var link = ""

    var body: some View {
        let source = store.holidaySource
        let busy = subscriptions.loading.contains(source)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker(L("Holiday source"), selection: $store.holidaySource) {
                    ForEach(HolidaySource.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .fixedSize()
                if source != .original {
                    Button(L("Refresh now")) { subscriptions.refresh(source, force: true) }
                        .disabled(busy || (source == .custom && subscriptions.customURL == nil))
                }
            }
            if source == .custom {
                Text(L("One public link per Mac, shared by custom calendars.")).font(.caption)
                HStack {
                    TextField("https://… / webcal://…", text: $link)
                    Button(L("Subscribe")) {
                        if let url = HolidaySubscriptions.subscriptionURL(link) {
                            subscriptions.refresh(.custom, force: true, custom: url)
                        }
                    }.disabled(busy || HolidaySubscriptions.subscriptionURL(link) == nil)
                }
                .onAppear { link = subscriptions.customURL?.absoluteString ?? "" }
                if subscriptions.customURL != nil {
                    Button(L("Remove shared subscription")) {
                        subscriptions.forgetCustom()
                        link = subscriptions.customURL?.absoluteString ?? ""
                    }.disabled(busy)
                }
            }
            if source != .original {
                HStack {
                    if let url = source.appleURL {
                        Button(L("Copy subscription link")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }.help(url.absoluteString)
                    }
                    Text(subscriptions.status(source, year: store.year)).foregroundStyle(.secondary)
                }.font(.caption)
            }
        }
        .onChange(of: source) { _, value in subscriptions.refresh(value) }
        .onAppear { subscriptions.refresh(source) }
    }
}
