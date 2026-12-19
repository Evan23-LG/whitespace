import SwiftUI

/// Shared state bridging the SwiftUI tool palette / inspector and the AppKit
/// `CanvasView`. The palette mutates published properties; the canvas reads them
/// at interaction time and reports selection back.
/// One note in a connected Obsidian vault. `id` is the vault-relative path
/// without the `.md` extension — exactly what an `obsidian://open` link needs.
struct VaultNote: Identifiable, Equatable {
    let id: String
    let name: String    // filename without extension (display)
    let folder: String  // parent folder relative to the vault ("" = root)
}

/// A board as shown in the left board-browser rail.
struct RailBoard: Identifiable, Equatable {
    let id: String
    var name: String
    var groupId: String?   // nil = ungrouped (top level)
    var modified: Double   // ms epoch, for "Recent" sort
}

/// A collapsible folder in the rail (one level deep).
struct RailGroup: Identifiable, Equatable {
    let id: String
    var name: String
    var collapsed: Bool
}

final class CanvasController: ObservableObject {
    @Published var tool: Tool = .select
    @Published var style = CurrentStyle()
    @Published var hasSelection = false
    @Published var selectionCount = 0

    // Tabs (multiple named whiteboards).
    @Published var tabs: [String] = ["Board 1"]
    @Published var currentTab = 0
    var addTab: (() -> Void)?
    var selectTab: ((Int) -> Void)?
    var renameTab: ((Int, String) -> Void)?
    var closeTab: ((Int) -> Void)?
    var moveTab: ((Int, Int) -> Void)?
    var exportTab: ((Int, String) -> Void)?

    // Board browser (left rail): a scalable alternative to the top tab strip.
    @Published var railBoards: [RailBoard] = []
    @Published var railGroups: [RailGroup] = []
    @Published var currentBoardId: String?
    @Published var railVisible = false
    var toggleRailAction: (() -> Void)?
    /// Registered by the rail view: handles "left"/"right" arrow presses for
    /// group collapse/expand while the rail is key. Returns true if consumed
    /// (false → the filter field keeps the arrow for caret movement).
    var railKeyHandler: ((String) -> Bool)?
    var selectBoardById: ((String) -> Void)?
    var renameBoardById: ((String, String) -> Void)?
    var closeBoardById: ((String) -> Void)?
    var duplicateBoardById: ((String) -> Void)?
    var exportBoardById: ((String, String) -> Void)?
    var newGroupAction: (() -> Void)?
    /// Create a group AND file the given board into it, atomically.
    var newGroupWithBoardAction: ((String) -> Void)?
    var renameGroupAction: ((String, String) -> Void)?
    var deleteGroupAction: ((String) -> Void)?
    var toggleGroupCollapsedAction: ((String) -> Void)?
    /// Move a board so it lands in `group` (nil = ungrouped) immediately before
    /// `beforeBoardId` (nil = end of that group). Drives drag-sort + regroup.
    var moveBoardAction: ((_ boardId: String, _ group: String?, _ beforeBoardId: String?) -> Void)?

    var linkFileAction: (() -> Void)?
    var linkURLAction: (() -> Void)?
    var insertImageAction: (() -> Void)?
    var insertCellAction: ((String) -> Void)?
    var insertTestCellAction: (() -> Void)?
    var insertCalendarAction: ((String) -> Void)?
    var exportNotebookAction: (() -> Void)?     // export cells → .ipynb
    var openNotebookAction: (() -> Void)?       // import a .ipynb onto the canvas
    var runGraphAction: (() -> Void)?
    var restartKernelsAction: (() -> Void)?     // drop persistent sessions → fresh state
    var clearBoardAction: (() -> Void)?
    var saveNowAction: (() -> Void)?            // ⌘S: flush the pending autosave immediately
    var openExportAction: (() -> Void)?         // ⌘E: radial wheel to pick an export format

    // Settings actions (exposed via the palette gear menu).
    var setEditOpacity: ((CGFloat) -> Void)?
    var setKeepIcons: ((Bool) -> Void)?
    var setLinkColorAction: ((String) -> Void)?
    var setLinkStyleAction: ((String) -> Void)?
    var setStayOnWallpaperAction: ((Bool) -> Void)?
    var setBoardPatternAction: ((String) -> Void)?  // dots / grid / none background
    var openShortcutsAction: (() -> Void)?          // "?" → shortcuts cheat sheet
    var configureHotkeysAction: (() -> Void)?       // rebind the ⌥⌘W / ⌥⌘Q global hotkeys
    // Cross-cutting hooks (wired in AppDelegate).
    var openSearchAction: (() -> Void)?            // Cmd+F: search text across all boards
    var connectVaultAction: (() -> Void)?          // bind the current board to an Obsidian vault
    var focusElementAction: ((String) -> Void)?    // select + center an element by id (search jump)

    // Right sidebar (search / library / vault).
    var toggleSidebarAction: (() -> Void)?             // show/hide the right sidebar
    var openSidebarSearchAction: (() -> Void)?         // ⌘F: open the sidebar on its Search tab
    var setSearchHighlightsAction: ((Set<String>) -> Void)?  // wash matching elements on the canvas
    var insertStencilAction: ((String) -> Void)?       // drop a library stencil at the canvas center
    @Published var customStencils: [CustomStencil] = []  // the user's saved stencils (Library → Personal)
    var saveSelectionToLibraryAction: (() -> Void)?    // capture the selection as a custom stencil
    var importLibraryAction: (() -> Void)?             // import .excalidrawlib files into the library
    var deleteCustomStencilAction: ((String) -> Void)? // remove a saved custom stencil by id
    @Published var sidebarVisible = false
    @Published var sidebarSearchTick = 0               // bump to force the sidebar onto its Search tab

    // Obsidian vault browser (right sidebar's Vault tab).
    @Published var vaultName: String?                  // connected vault's folder name, or nil
    @Published var vaultPath: String?                  // vault's absolute folder path (for drag)
    @Published var vaultNotes: [VaultNote] = []        // notes in the connected vault
    var insertVaultNoteByPathAction: ((String) -> Void)?  // drop a note (by relative path) as a link
    var disconnectVaultAction: (() -> Void)?           // unbind the vault from this board

    /// Set by the canvas; invoked by the inspector to push style onto selection.
    var applyStyleToSelection: ((_ changingFont: Bool) -> Void)?
    var undoAction: (() -> Void)?
    var redoAction: (() -> Void)?
    var deleteSelection: (() -> Void)?
    var bringSelectionToFront: (() -> Void)?
    var sendSelectionToBack: (() -> Void)?
    var bringSelectionForward: (() -> Void)?
    var sendSelectionBackward: (() -> Void)?

    /// Type of the current selection (or nil) so the inspector can adapt.
    @Published var selectionType: String?
    var alignAction: ((String) -> Void)?
}
