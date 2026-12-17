import SwiftUI
import UniformTypeIdentifiers

/// The folder shown in the Desktop drawer: lists it, keeps it fresh, and moves files around like Finder.
@MainActor
final class FolderModel: ObservableObject {
    @Published private(set) var stack: [URL]
    @Published private(set) var items: [URL] = []
    @Published var renaming: URL?
    @Published var error: String?
    private var source: DispatchSourceFileSystemObject?

    init(root: URL = ProcessInfo.processInfo.environment["BIGCAL_DESKTOP_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]) {
        stack = [root]
        watch()
    }

    deinit { source?.cancel() }

    var current: URL { stack[stack.count - 1] }

    func isFolder(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }

    // MARK: Navigating

    func open(_ url: URL) {
        if isFolder(url) {
            stack.append(url)
            watch()
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func go(to index: Int) {
        guard index < stack.count - 1 else { return }
        stack = Array(stack.prefix(index + 1))
        watch()
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: current, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles])) ?? []
        items = urls.sorted { a, b in
            let fa = isFolder(a), fb = isFolder(b)
            if fa != fb { return fa }
            return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
        }
    }

    /// Re-reads the folder whenever anything inside it changes (here, in Finder, anywhere).
    private func watch() {
        source?.cancel()
        source = nil
        error = nil
        reload()
        let fd = Darwin.open(current.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in Task { @MainActor in self?.reload() } }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    // MARK: Moving files

    /// Accepts dropped file URLs into `dir`. Same disk = move (like Finder); another disk = copy.
    func handleDrop(_ providers: [NSItemProvider], into dir: URL) -> Bool {
        let fileProviders = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        for p in fileProviders {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in self.move([url], into: dir) }
            }
        }
        return !fileProviders.isEmpty
    }

    func move(_ urls: [URL], into dir: URL) {
        let fm = FileManager.default
        let d = dir.standardizedFileURL
        for src in urls where src.isFileURL {
            let s = src.standardizedFileURL
            // Already there, onto itself, or a folder into its own subfolder: nothing to do.
            if s.deletingLastPathComponent().path == d.path || s.path == d.path || d.path.hasPrefix(s.path + "/") { continue }
            let dest = unique(d.appendingPathComponent(s.lastPathComponent))
            do {
                if sameVolume(s, d) { try fm.moveItem(at: s, to: dest) } else { try fm.copyItem(at: s, to: dest) }
            } catch {
                self.error = error.localizedDescription
            }
        }
        reload()
    }

    func rename(_ url: URL, to name: String) {
        renaming = nil
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != url.lastPathComponent, !trimmed.contains("/") else { return }
        let dest = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        guard !FileManager.default.fileExists(atPath: dest.path) else {
            error = "“\(trimmed)” already exists here."
            return
        }
        do { try FileManager.default.moveItem(at: url, to: dest) } catch { self.error = error.localizedDescription }
        reload()
    }

    func newFolder() {
        let url = unique(current.appendingPathComponent("untitled folder"))
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            reload()
            renaming = url
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Moves to the Trash, so it can be put back.
    func trash(_ url: URL) {
        NSWorkspace.shared.recycle([url]) { _, err in
            Task { @MainActor in
                if let err { self.error = err.localizedDescription }
                self.reload()
            }
        }
    }

    private func unique(_ url: URL) -> URL {
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var candidate = url, n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    private func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let va = (try? a.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        let vb = (try? b.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        return va != nil && va?.isEqual(vb) == true
    }
}

/// The pop-up behind the Desktop button: a small Finder for your Desktop folder.
struct DesktopDrawer: View {
    let theme: Theme
    @StateObject private var model = FolderModel()
    @State private var selected: URL?
    @State private var dropTarget: URL?
    @State private var backgroundTargeted = false
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 4)], spacing: 6) {
                    ForEach(model.items, id: \.self) { item($0) }
                }
                .padding(4)
                .frame(maxWidth: .infinity, minHeight: 320, alignment: .top)
                .contentShape(Rectangle())
                .onTapGesture { selected = nil }
                .contextMenu {
                    Button(L("New Folder")) { model.newFolder() }
                    Button(L("Open in Finder")) { NSWorkspace.shared.open(model.current) }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(backgroundTargeted ? theme.accent.opacity(0.1) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(backgroundTargeted ? theme.accent.opacity(0.6) : .clear, lineWidth: 2)
            )
            .onDrop(of: [.fileURL], isTargeted: $backgroundTargeted) { model.handleDrop($0, into: model.current) }

            HStack {
                if let err = model.error {
                    Text(err).foregroundStyle(theme.accent).lineLimit(1)
                } else {
                    Text("Drag files in or out  ·  drop onto a folder to move it  ·  drop on a day to pin it")
                        .foregroundStyle(theme.inkSoft)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 11))
        }
        .padding(16)
        .frame(width: 580, height: 480)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(theme.line))
        .shadow(color: .black.opacity(theme.dark ? 0.5 : 0.2), radius: 30, y: 10)
        .onChange(of: model.renaming) { _, url in
            if let url {
                renameText = url.lastPathComponent
                selected = url
                renameFocused = true
            }
        }
    }

    // MARK: Header: path you can click (and drop onto), new folder, open in Finder

    private var header: some View {
        HStack(spacing: 6) {
            if model.stack.count > 1 {
                Button { model.go(to: model.stack.count - 2) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(theme.field))
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.ink)
                .help(L("Back"))
            }
            ForEach(Array(model.stack.enumerated()), id: \.offset) { i, url in
                if i > 0 { Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.inkSoft) }
                let last = i == model.stack.count - 1
                Button(i == 0 ? "Desktop" : url.lastPathComponent) { model.go(to: i) }
                    .buttonStyle(.plain)
                    .font(.system(size: last ? 16 : 13, weight: last ? .bold : .semibold))
                    .foregroundStyle(last ? theme.ink : theme.inkSoft)
                    .lineLimit(1)
                    .onDrop(of: [.fileURL], isTargeted: nil) { model.handleDrop($0, into: url) }
                    .help(last ? url.path : "Go to \(url.lastPathComponent) (or drop files here to move them up)")
            }
            Text("\(model.items.count)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.inkSoft)
            Spacer()
            headerButton("folder.badge.plus", "New folder") { model.newFolder() }
            headerButton("arrow.up.forward.app", L("Open in Finder")) { NSWorkspace.shared.open(model.current) }
        }
    }

    private func headerButton(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 28)
                .background(Capsule().fill(theme.field))
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.ink)
        .help(help)
    }

    // MARK: One file or folder

    @ViewBuilder
    private func item(_ url: URL) -> some View {
        let folder = model.isFolder(url)
        let isSelected = selected == url
        let targeted = dropTarget == url
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 52, height: 52)
            if model.renaming == url {
                TextField("", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .focused($renameFocused)
                    .onSubmit { model.rename(url, to: renameText) }
            } else {
                Text(url.lastPathComponent)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(isSelected ? theme.onAccent : theme.ink)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(isSelected ? theme.accent : .clear))
            }
        }
        .padding(6)
        .frame(width: 98, height: 102, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(targeted ? theme.accent.opacity(0.28) : (isSelected ? theme.ink.opacity(0.07) : .clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(targeted ? theme.accent : .clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            selected = nil
            model.open(url)
        }
        .onTapGesture { selected = url }
        .onDrag {
            selected = url
            return NSItemProvider(object: url as NSURL)
        }
        .onDrop(of: folder ? [.fileURL] : [], isTargeted: Binding(
            get: { dropTarget == url },
            set: { on in
                if on { dropTarget = url } else if dropTarget == url { dropTarget = nil }
            })) { model.handleDrop($0, into: url) }
        .contextMenu {
            Button(folder ? "Open Folder" : "Open") { model.open(url) }
            Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button(L("Rename")) { model.renaming = url }
            Button(L("Move to Trash")) { model.trash(url) }
            Divider()
            Button(L("New Folder")) { model.newFolder() }
        }
        .help(url.lastPathComponent)
    }
}
