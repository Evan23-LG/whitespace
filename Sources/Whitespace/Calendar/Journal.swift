import AppKit
import CryptoKit
import LocalAuthentication
import Security
import SwiftUI

/// The private journal: one page per day, encrypted on disk (AES-GCM) with a key kept in the Keychain,
/// opened with Touch ID or the Mac's password. Pages are only in memory while it's open; it locks itself
/// after a few idle minutes and whenever the screen locks or sleeps.
@MainActor
final class Journal: ObservableObject {
    @Published private(set) var unlocked = false
    @Published private(set) var entries: [String: String] = [:]
    /// The saved journal can't be read with this Mac's key. Nothing is ever written over it.
    @Published private(set) var unreadable = false

    static let idleLock: TimeInterval = 300
    private static let service = "Big Desktop Calendar journal"

    private let file: URL
    private let backup: URL
    private let keyFile: URL?   // tests keep their key in a file, never in the Keychain
    private var key: SymmetricKey?
    private var idle: Timer?

    init(dir: URL, testing: Bool) {
        file = dir.appendingPathComponent("journal.enc")
        backup = dir.appendingPathComponent("journal.backup.enc")
        keyFile = testing ? dir.appendingPathComponent("journal.testkey") : nil
        let lockNow: @Sendable (Notification) -> Void = { [weak self] _ in Task { @MainActor in self?.lock() } }
        let ws = NSWorkspace.shared.notificationCenter
        // Tokens kept so a short-lived store's journal doesn't leave observers behind.
        lockObservers.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: lockNow))
        lockObservers.append(ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main, using: lockNow))
        lockObservers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"),
                                                                                object: nil, queue: .main, using: lockNow))
    }

    nonisolated(unsafe) private var lockObservers: [NSObjectProtocol] = []
    deinit {
        let ws = NSWorkspace.shared.notificationCenter
        for (i, o) in lockObservers.enumerated() {
            if i < 2 { ws.removeObserver(o) } else { DistributedNotificationCenter.default().removeObserver(o) }
        }
    }

    /// Asks for Touch ID (or the Mac's password), then opens the journal.
    func unlock(_ done: @escaping @MainActor @Sendable (Bool) -> Void = { _ in }) {
        if unlocked { done(true); return }
        if keyFile != nil { open(); done(true); return }
        let context = LAContext()
        context.localizedCancelTitle = "Not now"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            NSLog("Big Desktop Calendar: can't ask for Touch ID or a password: \(String(describing: error))")
            done(false)
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "open your journal") { ok, _ in
            Task { @MainActor in
                if ok { self.open() }
                done(ok)
            }
        }
    }

    func lock() {
        idle?.invalidate()
        idle = nil
        entries = [:]
        key = nil
        unlocked = false
    }

    func text(on day: String) -> String { entries[day] ?? "" }

    func write(_ text: String, on day: String) {
        guard unlocked, !unreadable else { return }
        let page: String? = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        stillHere()
        guard entries[day] != page else { return }
        entries[day] = page
        save()
    }

    /// Days with a page, oldest first (only while open).
    var days: [String] { entries.keys.sorted() }

    /// Keeps it open while it's being used.
    func stillHere() {
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: Self.idleLock, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.lock() }
        }
    }

    // MARK: On disk

    private func open() {
        let fm = FileManager.default
        guard let k = loadKey() else {
            entries = [:]
            unreadable = fm.fileExists(atPath: file.path)
            unlocked = true
            return
        }
        key = k
        if let sealed = try? Data(contentsOf: file) {
            if let box = try? AES.GCM.SealedBox(combined: sealed), let plain = try? AES.GCM.open(box, using: k),
               let saved = try? JSONDecoder().decode([String: String].self, from: plain) {
                entries = saved
                unreadable = false
                try? fm.removeItem(at: backup)   // a known-good copy, refreshed each time it opens
                try? fm.copyItem(at: file, to: backup)
            } else {
                entries = [:]
                unreadable = true
            }
        } else {
            entries = [:]
            unreadable = false
        }
        unlocked = true
        stillHere()
    }

    private func save() {
        guard let key, !unreadable, let data = try? JSONEncoder().encode(entries),
              let sealed = try? AES.GCM.seal(data, using: key).combined else { return }
        do {
            try sealed.write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            NSLog("Big Desktop Calendar: couldn't save the journal: \(error)")
        }
    }

    /// The journal's key: from the Keychain, or made the first time (only when there's no journal yet,
    /// since an existing journal can only be read with its own key).
    private func loadKey() -> SymmetricKey? {
        if let keyFile {
            if let d = try? Data(contentsOf: keyFile), d.count == 32 { return SymmetricKey(data: d) }
            let k = SymmetricKey(size: .bits256)
            try? k.withUnsafeBytes { Data($0) }.write(to: keyFile)
            return k
        }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: Self.service,
                                    kSecAttrAccount as String: "key",
                                    kSecReturnData as String: true]
        var found: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let d = found as? Data, d.count == 32 {
            return SymmetricKey(data: d)
        }
        guard !FileManager.default.fileExists(atPath: file.path) else { return nil }
        let k = SymmetricKey(size: .bits256)
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecAttrService as String: Self.service,
                                  kSecAttrAccount as String: "key",
                                  kSecAttrLabel as String: "Big Desktop Calendar journal key",
                                  kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
                                  kSecValueData as String: k.withUnsafeBytes { Data($0) }]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return nil }
        return k
    }
}

// MARK: - The journal page: the back of a day card

struct JournalPage: View {
    @ObservedObject var store: CalendarStore
    @ObservedObject var journal: Journal
    let theme: Theme
    let onFlipBack: () -> Void
    let onClose: () -> Void
    @State private var day: Date
    @State private var draft = ""
    @State private var loadedFor: String?   // the page `draft` holds
    @State private var failed = false
    @FocusState private var writing: Bool

    init(date: Date, store: CalendarStore, theme: Theme, onFlipBack: @escaping () -> Void, onClose: @escaping () -> Void) {
        _store = ObservedObject(wrappedValue: store)
        _journal = ObservedObject(wrappedValue: store.journal)
        self.theme = theme
        self.onFlipBack = onFlipBack
        self.onClose = onClose
        _day = State(initialValue: date)
    }

    var body: some View {
        let k = store.key(for: day)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("JOURNAL", systemImage: journal.unlocked ? "lock.open.fill" : "lock.fill")
                        .font(.system(size: 12, weight: .bold)).tracking(1.5)
                        .foregroundStyle(theme.accent)
                    Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                        .font(theme.title(26))
                        .foregroundStyle(theme.ink)
                }
                Spacer()
                CloseButton(theme: theme) { save(); onClose() }
            }

            if journal.unlocked && journal.unreadable {
                note(icon: "exclamationmark.lock.fill", title: "This journal can't be opened here",
                     text: "It was written with a key this Mac doesn't have, so it's been left exactly as it is.")
            } else if journal.unlocked {
                ZStack(alignment: .topLeading) {
                    LinedPaper()
                    TextEditor(text: $draft)
                        .font(.custom("Noteworthy-Light", size: 17))
                        .foregroundStyle(markerInk)
                        .scrollContentBackground(.hidden)
                        .padding(.leading, 34).padding(.top, 8).padding(.trailing, 8)
                        .focused($writing)
                    if draft.isEmpty {
                        Text("Dear diary…")
                            .font(.custom("Noteworthy-Light", size: 17))
                            .foregroundStyle(markerInk.opacity(0.35))
                            .padding(.leading, 39).padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 360)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.line))

                HStack(spacing: 8) {
                    let earlier = journal.days.last { $0 < k }, later = journal.days.first { $0 > k }
                    PillButton(icon: "chevron.left", theme: theme) { go(earlier) }
                        .disabled(earlier == nil).opacity(earlier == nil ? 0.4 : 1).help("Earlier page")
                    PillButton(icon: "chevron.right", theme: theme) { go(later) }
                        .disabled(later == nil).opacity(later == nil ? 0.4 : 1).help("Later page")
                    Text(journal.days.count == 1 ? "1 page · encrypted on this Mac" : "\(journal.days.count) pages · encrypted on this Mac")
                        .font(.system(size: 11.5)).foregroundStyle(theme.inkSoft)
                    Spacer()
                    PillButton(label: "Lock", icon: "lock.fill", theme: theme) { save(); journal.lock() }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "lock.fill").font(.system(size: 38)).foregroundStyle(theme.accent)
                    Text("Your journal is private").font(theme.title(22)).foregroundStyle(theme.ink)
                    Text("Unlock it with Touch ID or your Mac password. It locks again when you step away.")
                        .font(.system(size: 13)).foregroundStyle(theme.inkSoft)
                        .multilineTextAlignment(.center).frame(maxWidth: 340)
                    PillButton(label: "Unlock", icon: "touchid", theme: theme, prominent: true) { unlock() }
                    if failed {
                        Text("Still locked. Unlock whenever you're ready.").font(.system(size: 12)).foregroundStyle(theme.inkSoft)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 360)
            }

            HStack {
                PillButton(label: "Back to the day", icon: "arrow.uturn.backward", theme: theme) { save(); onFlipBack() }
                Spacer()
            }
        }
        .card(theme, width: 560)
        .onAppear { if journal.unlocked { load() } else { unlock() } }
        .onChange(of: journal.unlocked) { _, open in
            if open { load() } else { draft = ""; loadedFor = nil }
        }
        .task(id: draft) {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { save() }
        }
        .onDisappear { save() }
    }

    private func note(icon: String, title: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(theme.accent)
            Text(title).font(theme.title(20)).foregroundStyle(theme.ink)
            Text(text).font(.system(size: 13)).foregroundStyle(theme.inkSoft).multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }

    private func load() {
        let k = store.key(for: day)
        draft = journal.text(on: k)
        loadedFor = k
        writing = true
    }

    private func save() {
        guard journal.unlocked, let k = loadedFor else { return }
        journal.write(draft, on: k)
    }

    private func go(_ key: String?) {
        guard let key, let d = store.date(fromKey: key) else { return }
        save()
        day = d
        load()
    }

    private func unlock() {
        failed = false
        journal.unlock { ok in failed = !ok }
    }
}

/// Cream paper with blue rules and a red margin, for the journal.
struct LinedPaper: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0xFFFDF5)))
            var y: CGFloat = 33
            while y < size.height {
                ctx.stroke(Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) },
                           with: .color(Color(hex: 0x9CC3E6, opacity: 0.55)), lineWidth: 0.8)
                y += 25.5
            }
            ctx.stroke(Path { p in p.move(to: CGPoint(x: 28, y: 0)); p.addLine(to: CGPoint(x: 28, y: size.height)) },
                       with: .color(Color(hex: 0xE8838F, opacity: 0.75)), lineWidth: 1)
        }
    }
}
