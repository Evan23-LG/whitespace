import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Key-capable panel so the filter field accepts typing (and Esc closes).
private final class RailPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The board browser: a left-docked Liquid Glass rail listing every board,
/// organized into flat groups with drag-sort, inline rename, filtering, and
/// Name/Recent sort modes. The top tab strip stays for the active few; this
/// is the scalable view once boards multiply. Toggled with ⌘B.
@MainActor
final class LeftRailWindow {
    let panel: NSPanel
    private let width: CGFloat = 248

    init(controller: CanvasController) {
        let root = BoardRailView(controller: controller)
            .environment(\.controlActiveState, .inactive)
        let host = NSHostingController(rootView: root)
        panel = RailPanel(contentViewController: host)
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.collectionBehavior = [.moveToActiveSpace, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.appearance = NSAppearance(named: .aqua)
    }

    /// On-screen resting frame on whichever display the cursor is on.
    private func targetFrame() -> NSRect {
        let loc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(loc, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let h = visible.height - 40
        return NSRect(x: visible.minX + 16, y: visible.minY + 20, width: width, height: h)
    }

    /// Slide in from just off the left edge. Becomes key so the filter field
    /// takes focus immediately — the rail is meant to be keyboard-driven
    /// (type → filter → ↩ opens). Non-activating panel, so no app switch.
    func show() {
        let target = targetFrame()
        var start = target
        start.origin.x = target.minX - width - 24   // fully off-screen left
        panel.setFrame(start, display: true)        // lay out BEFORE sliding — no mid-slide reflow
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.32
            // Fast attack, long soft landing — reads as a glide, not a snap.
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            panel.animator().setFrame(target, display: true)
        }
    }

    /// Slide back out to the left, then order out.
    func hide() {
        guard panel.isVisible else { panel.orderOut(nil); return }
        var off = panel.frame
        off.origin.x = targetFrame().minX - width - 24
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.9, 0.6)
            panel.animator().setFrame(off, display: true)
        }, completionHandler: { [weak panel] in
            MainActor.assumeIsolated { panel?.orderOut(nil) }
        })
    }

    var isVisible: Bool { panel.isVisible }
}

// MARK: - Rail view

private enum RailSort: String, CaseIterable {
    case manual, name, recent
    var label: String {
        switch self {
        case .manual: return L("Manual (drag order)")
        case .name: return L("Name")
        case .recent: return L("Recently edited")
        }
    }
}

/// One keyboard-navigable row: a board or a group header.
private enum RailEntry: Hashable {
    case board(String)
    case group(String)
}

private struct BoardRailView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var controller: CanvasController

    @State private var filter = ""
    @State private var sort: RailSort = RailSort(rawValue: Settings.boardSortMode) ?? .manual
    @State private var renamingBoard: String?
    @State private var renamingGroup: String?
    @State private var renameText = ""
    @State private var draggedId: String?     // board id being dragged (set in onDrag)
    @State private var dropTarget: String?    // row/group id currently hovered by a drag
    @State private var keySel: RailEntry?     // keyboard-highlighted row
    @State private var hovered: String?       // row/header under the mouse
    @FocusState private var filterFocused: Bool
    @FocusState private var renameFocused: Bool

    private var isFiltering: Bool {
        !filter.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func sorted(_ list: [RailBoard]) -> [RailBoard] {
        switch sort {
        case .manual: return list
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .recent: return list.sorted { $0.modified > $1.modified }
        }
    }

    private var ungrouped: [RailBoard] { sorted(controller.railBoards.filter { $0.groupId == nil }) }
    private func members(of group: RailGroup) -> [RailBoard] {
        sorted(controller.railBoards.filter { $0.groupId == group.id })
    }

    private var filtered: [RailBoard] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return sorted(controller.railBoards.filter { $0.name.lowercased().contains(q) })
    }

    /// Flattened display order for ↑/↓ keyboard navigation: boards AND group
    /// headers (a collapsed group's members are hidden, but its header stays
    /// navigable so →/↩ can expand it).
    private var navigable: [RailEntry] {
        if isFiltering { return filtered.map { .board($0.id) } }
        var out: [RailEntry] = ungrouped.map { .board($0.id) }
        for g in controller.railGroups {
            out.append(.group(g.id))
            if !g.collapsed { out += members(of: g).map { .board($0.id) } }
        }
        return out
    }

    /// Arrow keys routed from the app-wide monitor while the rail is key.
    /// ←/→: collapse/expand the highlighted group; ← on a grouped board
    /// collapses its group and jumps the highlight to the header. Returns
    /// false while filtering so the text caret keeps ←/→.
    /// "cmdUp"/"cmdDown" (⌘↑/⌘↓): step through the rail — boards switch live,
    /// but a COLLAPSED group's header just takes the highlight (no hidden
    /// board switching); → then expands it and stepping continues inside.
    private func handleArrow(_ dir: String) -> Bool {
        if dir == "cmdUp" || dir == "cmdDown" { step(dir == "cmdDown" ? 1 : -1); return true }
        guard !isFiltering else { return false }
        switch keySel {
        case .group(let gid):
            guard let g = controller.railGroups.first(where: { $0.id == gid }) else { return false }
            if (dir == "right" && g.collapsed) || (dir == "left" && !g.collapsed) {
                controller.toggleGroupCollapsedAction?(gid)
            }
            return true
        case .board(let bid):
            if dir == "left", let gid = controller.railBoards.first(where: { $0.id == bid })?.groupId {
                if controller.railGroups.first(where: { $0.id == gid })?.collapsed == false {
                    controller.toggleGroupCollapsedAction?(gid)
                }
                keySel = .group(gid)
            }
            return true   // swallow no-ops too — the empty filter has no caret use
        case nil:
            return false
        }
    }

    /// ⌘↑/⌘↓ stepping: walk `navigable`, switching to boards as they're
    /// reached, stopping ON collapsed headers (highlight only), and skipping
    /// expanded headers (their members are directly steppable). Wraps.
    private func step(_ delta: Int) {
        let list = navigable
        guard !list.isEmpty else { return }
        let anchor = keySel ?? controller.currentBoardId.map { RailEntry.board($0) }
        var idx = anchor.flatMap { list.firstIndex(of: $0) } ?? (delta > 0 ? -1 : 0)
        for _ in 0..<list.count {
            idx = (idx + delta + list.count) % list.count
            switch list[idx] {
            case .group(let gid):
                if controller.railGroups.first(where: { $0.id == gid })?.collapsed == true {
                    keySel = .group(gid)   // pause on the folded group
                    return
                }
                continue                    // expanded header — step past it
            case .board(let id):
                keySel = .board(id)
                controller.selectBoardById?(id)
                return
            }
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            filterField
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if isFiltering {
                        if filtered.isEmpty {
                            Text(L("No matching boards."))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.top, 4)
                        }
                        ForEach(filtered) { board in boardRow(board) }
                    } else {
                        ForEach(ungrouped) { board in boardRow(board) }
                        ForEach(controller.railGroups) { group in
                            groupHeader(group)
                            if !group.collapsed {
                                ForEach(members(of: group)) { board in boardRow(board) }
                            }
                        }
                        // Tail drop zone: drop below everything → ungrouped, end.
                        Color.clear
                            .frame(height: 48)
                            .contentShape(Rectangle())
                            .onDrop(of: [.text], delegate: RailDrop(
                                targetBoard: nil, targetGroup: nil, id: "tail",
                                dragged: $draggedId, hover: $dropTarget, sort: $sort,
                                move: { b, g, before in moveBoard(b, g, before) }))
                    }
                }
                // Rows glide into place on reorder, regroup, collapse, and re-sort
                // instead of snapping.
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: controller.railBoards)
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: controller.railGroups)
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: sort)
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .liquidGlassPanel(cornerRadius: 18)
        .onExitCommand { controller.toggleRailAction?() }
        .onAppear {
            filterFocused = true
            controller.railKeyHandler = { dir in handleArrow(dir) }
        }
    }

    // MARK: header / footer

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.grid.2x2").font(.system(size: 12)).foregroundStyle(.secondary)
            Text(L("Boards")).font(.system(size: 13, weight: .semibold))
            Text("\(controller.railBoards.count)")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Menu {
                ForEach(RailSort.allCases, id: \.self) { mode in
                    Button {
                        sort = mode; Settings.boardSortMode = mode.rawValue
                    } label: {
                        if sort == mode { Label(mode.label, systemImage: "checkmark") }
                        else { Text(mode.label) }
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(L("Sort boards"))
            Button { controller.newGroupAction?() } label: {
                Image(systemName: "folder.badge.plus").font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .help(L("New group"))
            Button { controller.addTab?() } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help(L("New board"))
            Button { controller.toggleRailAction?() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .help(L("Close (⌘B)"))
        }
    }

    private var filterField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 11))
            TextField(L("Filter boards…"), text: $filter)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($filterFocused)
                .onSubmit {
                    switch keySel {
                    case .board(let id): controller.selectBoardById?(id)
                    case .group(let gid): controller.toggleGroupCollapsedAction?(gid)
                    case nil:
                        // No highlight → open the first visible board.
                        for case .board(let id) in navigable {
                            controller.selectBoardById?(id); break
                        }
                    }
                }
                .onMoveCommand { dir in
                    let list = navigable
                    guard !list.isEmpty else { return }
                    let idx = keySel.flatMap { list.firstIndex(of: $0) } ?? -1
                    switch dir {
                    case .down: keySel = list[min(idx + 1, list.count - 1)]
                    case .up: keySel = list[max(idx - 1, 0)]
                    default: break
                    }
                }
                .onChange(of: filter) { _ in keySel = nil }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var footer: some View {
        Text(L("↑↓ rows · ←→ groups · ↩ open · ⌘↑⌘↓ boards"))
            .font(.system(size: 10)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: rows

    private func moveBoard(_ id: String, _ group: String?, _ before: String?) {
        controller.moveBoardAction?(id, group, before)
    }

    @ViewBuilder
    private func boardRow(_ board: RailBoard) -> some View {
        let isCurrent = board.id == controller.currentBoardId
        let isKeySel = keySel == .board(board.id)
        let isHover = board.id == hovered
        VStack(spacing: 0) {
            // Insertion indicator while a drag hovers this row.
            RoundedRectangle(cornerRadius: 1).fill(Color(hex: 0x6965db))
                .frame(height: 2)
                .opacity(dropTarget == board.id ? 1 : 0)
                .animation(.easeOut(duration: 0.12), value: dropTarget)
            HStack(spacing: 7) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 11))
                    .foregroundStyle(isCurrent ? Color(hex: 0x6965db) : .secondary)
                if renamingBoard == board.id {
                    TextField("", text: $renameText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($renameFocused)
                        .onSubmit { commitBoardRename(board.id) }
                        .onExitCommand { renamingBoard = nil }
                } else {
                    Text(board.name)
                        .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isCurrent {
                    Circle().fill(Color(hex: 0x6965db)).frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .padding(.leading, (!isFiltering && board.groupId != nil) ? 14 : 0)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isCurrent ? Color(hex: 0x6965db).opacity(0.22)
                          : isKeySel ? .white.opacity(0.16)
                          : isHover ? .white.opacity(0.10) : .clear)
            )
            .animation(.easeOut(duration: 0.12), value: isHover)
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 ? board.id : (hovered == board.id ? nil : hovered) }
        // simultaneousGesture, NOT stacked onTapGesture: a leading double-tap
        // recognizer makes SwiftUI hold every single click ~250ms waiting for a
        // second — the rail felt laggy. Now select fires on click 1 instantly;
        // a double-click selects then opens rename (which is what you want).
        .simultaneousGesture(TapGesture().onEnded { controller.selectBoardById?(board.id) })
        .simultaneousGesture(TapGesture(count: 2).onEnded { beginBoardRename(board) })
        .contextMenu { boardMenu(board) }
        .onDrag {
            draggedId = board.id
            return NSItemProvider(object: board.id as NSString)
        }
        .onDrop(of: [.text], delegate: RailDrop(
            targetBoard: board.id, targetGroup: board.groupId, id: board.id,
            dragged: $draggedId, hover: $dropTarget, sort: $sort,
            move: { b, g, before in moveBoard(b, g, before) }))
    }

    @ViewBuilder
    private func groupHeader(_ group: RailGroup) -> some View {
        let count = controller.railBoards.filter { $0.groupId == group.id }.count
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                .rotationEffect(.degrees(group.collapsed ? 0 : 90))
                .animation(.spring(response: 0.24, dampingFraction: 0.8), value: group.collapsed)
                .frame(width: 10)
            Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(.secondary)
            if renamingGroup == group.id {
                TextField("", text: $renameText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .focused($renameFocused)
                    .onSubmit { commitGroupRename(group.id) }
                    .onExitCommand { renamingGroup = nil }
            } else {
                Text(group.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            Text("\(count)").font(.system(size: 10)).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .padding(.top, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(dropTarget == group.id ? Color(hex: 0x6965db).opacity(0.18)
                      : keySel == .group(group.id) ? .white.opacity(0.16)
                      : hovered == group.id ? .white.opacity(0.08) : .clear)
        )
        .animation(.easeOut(duration: 0.12), value: dropTarget)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? group.id : (hovered == group.id ? nil : hovered) }
        // Same instant-click treatment as rows. On a double-click the collapse
        // toggle fires once per click (net zero) and rename opens.
        .simultaneousGesture(TapGesture().onEnded { controller.toggleGroupCollapsedAction?(group.id) })
        .simultaneousGesture(TapGesture(count: 2).onEnded { beginGroupRename(group) })
        .contextMenu {
            Button(L("Rename")) { beginGroupRename(group) }
            Button(L("Delete Group"), role: .destructive) { controller.deleteGroupAction?(group.id) }
        }
        .onDrop(of: [.text], delegate: RailDrop(
            targetBoard: nil, targetGroup: group.id, id: group.id,
            dragged: $draggedId, hover: $dropTarget, sort: $sort,
            move: { b, g, before in moveBoard(b, g, before) }))
    }

    @ViewBuilder
    private func boardMenu(_ board: RailBoard) -> some View {
        Button(L("Rename")) { beginBoardRename(board) }
        Button(L("Duplicate")) { controller.duplicateBoardById?(board.id) }
        Menu(L("Move to")) {
            Button(L("No group")) { moveBoard(board.id, nil, nil) }
                .disabled(board.groupId == nil)
            ForEach(controller.railGroups) { g in
                Button(g.name) { moveBoard(board.id, g.id, nil) }
                    .disabled(board.groupId == g.id)
            }
            Divider()
            Button(L("New group…")) { controller.newGroupWithBoardAction?(board.id) }
        }
        Menu(L("Export")) {
            Button("PNG") { controller.exportBoardById?(board.id, "png") }
            Button("SVG") { controller.exportBoardById?(board.id, "svg") }
            Button("HTML") { controller.exportBoardById?(board.id, "html") }
            Button("Excalidraw") { controller.exportBoardById?(board.id, "excalidraw") }
        }
        Divider()
        Button(L("Delete Board…"), role: .destructive) { controller.closeBoardById?(board.id) }
            .disabled(controller.railBoards.count <= 1)
    }

    // MARK: rename plumbing

    private func beginBoardRename(_ board: RailBoard) {
        renameText = board.name
        renamingBoard = board.id
        renamingGroup = nil
        DispatchQueue.main.async { renameFocused = true }
    }

    private func commitBoardRename(_ id: String) {
        controller.renameBoardById?(id, renameText)
        renamingBoard = nil
    }

    private func beginGroupRename(_ group: RailGroup) {
        renameText = group.name
        renamingGroup = group.id
        renamingBoard = nil
        DispatchQueue.main.async { renameFocused = true }
    }

    private func commitGroupRename(_ id: String) {
        controller.renameGroupAction?(id, renameText)
        renamingGroup = nil
    }
}

// MARK: - Drag & drop

/// Drop delegate for rail rows/headers. Uses the shared `dragged` binding (set
/// synchronously in onDrag) instead of decoding the NSItemProvider, so drops
/// apply instantly. Dropping switches sorting to Manual — a hand-placed order
/// only makes sense there.
private struct RailDrop: DropDelegate {
    let targetBoard: String?   // insert before this board (nil = append)
    let targetGroup: String?   // group the drop lands in (nil = ungrouped)
    let id: String             // row identity for hover highlight
    @Binding var dragged: String?
    @Binding var hover: String?
    @Binding var sort: RailSort
    let move: (String, String?, String?) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragged != nil }

    func dropEntered(info: DropInfo) {
        if let d = dragged, d != targetBoard { hover = id }
    }

    func dropExited(info: DropInfo) {
        if hover == id { hover = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        hover = nil
        guard let d = dragged, d != targetBoard else { dragged = nil; return false }
        if sort != .manual { sort = .manual; Settings.boardSortMode = RailSort.manual.rawValue }
        move(d, targetGroup, targetBoard)
        dragged = nil
        return true
    }
}
