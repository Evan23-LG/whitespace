import AppKit
import Carbon.HIToolbox
import Combine
import UniformTypeIdentifiers
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    /// Sparkle auto-updater. Started at launch; checks the appcast feed
    /// (SUFeedURL in Info.plist) and installs Developer ID-signed updates.
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: !AppPaths.isDemoBuild, updaterDelegate: nil, userDriverDelegate: nil)

    private var window: DesktopWindow!
    private var canvas: CanvasView!
    private var menuBar: MenuBarController!
    private var topToolbar: TopToolbarWindow!   // centered top: tools row
    private var inspector: InspectorWindow!     // left: tabs, gear, style controls
    private let controller = CanvasController()
    private var scene: Scene!
    private var paletteHidden = false

    private var boards: [BoardDoc] = []
    private var boardGroups: [BoardGroup] = []
    private var currentBoard = 0
    private var shortcuts: ShortcutsWindow!
    private var cheatSheet = CheatSheetWindow()
    private var searchWindow: SearchWindow!
    private var sidebar: RightSidebarWindow!
    private var boardRail: LeftRailWindow!
    private let exportWheel = ChartWheelWindow()   // ⌘E: pick an export format
    private var styleSaver: AnyCancellable?        // persists the style panel as it changes
    private let agentEngine = AgentEngine()        // BYOK AI chat
    private var chat: ChatWindow!
    private var mcpServer: MCPServer?              // external models drive the board

    /// Get-or-create the local MCP bearer token (kept in the Keychain).
    private static func mcpToken() -> String {
        if let t = KeychainStore.key(for: "mcp-token"), !t.isEmpty { return t }
        let t = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
        KeychainStore.setKey(t, for: "mcp-token")
        return t
    }

    /// Enable/disable the local MCP server. When already running, jump straight
    /// to the connection page; when off, "Turn On" starts it and auto-advances
    /// to that page.
    private func manageMCP() {
        if mcpServer?.isRunning == true {
            showMCPConnected()
            return
        }
        let alert = NSAlert()
        alert.messageText = L("Connect an AI Model (MCP)")
        alert.informativeText = L("""
        Turn this on to let an AI model — Claude Code, Claude Desktop, Cursor — draw and edit \
        on this whiteboard. It runs on your Mac only (localhost), secured with a token, and \
        never exposes code execution.
        """)
        alert.addButton(withTitle: L("Turn On"))
        alert.addButton(withTitle: L("Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, mcpServer?.start() == true {
            Settings.mcpEnabled = true
            showMCPConnected()   // auto-advance to the copy/paste page
        }
    }

    /// The connection page: shows the endpoint and hands over a paste-ready
    /// setup prompt for the user's AI client.
    private func showMCPConnected() {
        guard let s = mcpServer else { return }
        let alert = NSAlert()
        alert.messageText = L("AI Model Connection is On")
        alert.informativeText = L("""
        An AI model can now draw on this board over MCP (drawing & editing only — no code \
        execution). Endpoint: %@

        Click "Copy Setup Prompt", then paste it into Claude Code, Claude Desktop, or Cursor. \
        The prompt tells the assistant exactly how to connect itself — no manual config.
        """, s.endpoint)
        alert.addButton(withTitle: L("Copy Setup Prompt"))
        alert.addButton(withTitle: L("Turn Off"))
        alert.addButton(withTitle: L("Done"))
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            copyMCPSetupPrompt(endpoint: s.endpoint)
            let done = NSAlert()
            done.messageText = L("Copied — now paste it")
            done.informativeText = L("Paste into your AI assistant (Claude Code / Desktop / Cursor) and it will connect to this whiteboard. Keep Whitespace running.")
            done.addButton(withTitle: L("OK"))
            NSApp.activate(ignoringOtherApps: true)
            done.runModal()
        case .alertSecondButtonReturn:
            mcpServer?.stop(); Settings.mcpEnabled = false
        default:
            break
        }
    }

    /// Build a paste-ready instruction (natural language + exact commands/config)
    /// so a user can drop it into any AI client and have it self-configure.
    private func copyMCPSetupPrompt(endpoint: String) {
        let token = Self.mcpToken()
        let prompt = """
        Please connect to my Whitespace whiteboard so you can draw on it. It's a local MCP \
        server (drawing & editing tools only — no code execution).

        If you're Claude Code, run this and then restart the session:
          claude mcp add --transport http --scope user whitespace \(endpoint) --header "Authorization: Bearer \(token)"

        For Claude Desktop or Cursor, add this to the MCP servers config, then restart the app:
        {
          "mcpServers": {
            "whitespace": {
              "type": "http",
              "url": "\(endpoint)",
              "headers": { "Authorization": "Bearer \(token)" }
            }
          }
        }

        Once connected, you can draw on my live board — call get_board first to see what's \
        there. IMPORTANT usage convention: draw whole diagrams with ONE call — create_diagram \
        (Mermaid-style source, layout solved for you) for flowcharts/graphs, or import_elements \
        (one JSON array) for exact custom scenes. Only use create_shape/create_text/create_arrow \
        for single-element touch-ups, never chained to build a diagram. Keep the Whitespace app \
        running.
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
    }

    private var autosaveItem: DispatchWorkItem?
    private var pendingOpenURL: URL?
    /// First-ever session keeps a Dock icon (regular activation policy).
    private var firstSessionDock = false

    /// Open a `.excalidraw` passed via `open -a Whitespace <file>` (or Finder).
    /// Dock-icon click (first session) re-enters drawing mode — the icon should
    /// always visibly do something.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !window.isEditing { toggleEdit() }
        return false
    }

    /// Runs on ANY exit path — Sparkle relaunch, logout, shutdown — not just the
    /// menu-bar Quit. Flushes the pending autosave debounce and the style
    /// debounce, and terminates kernel child processes cleanly.
    func applicationWillTerminate(_ notification: Notification) {
        autosaveItem?.cancel()
        saveNow()
        Settings.savedStyle = controller.style
        Kernels.shared.restartAll()
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        guard url.pathExtension.lowercased() == "excalidraw" else { return false }
        if scene != nil {
            if !window.isEditing { toggleEdit() }
            openExcalidraw(url)
        } else {
            pendingOpenURL = url   // arrived before setup; open after launch
        }
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.main else { return }

        // First session only: run as a REGULAR app so a Dock icon appears and
        // launching visibly does something. Every later launch is the normal
        // Dock-less menu-bar app. The demo build always stays visible.
        if AppPaths.isDemoBuild {
            Settings.hasLaunchedBefore = true
            firstSessionDock = true
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        } else if !Settings.hasLaunchedBefore {
            Settings.hasLaunchedBefore = true
            firstSessionDock = true
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }

        let ws = Workspace.load()
        boards = ws.boards
        boardGroups = ws.groups
        currentBoard = ws.current
        scene = Scene(elements: boards[currentBoard].elements)
        controller.tabs = boards.map(\.name)
        controller.currentTab = currentBoard
        syncRail()

        window = DesktopWindow(screen: screen)
        canvas = CanvasView(frame: screen.frame, scene: scene, controller: controller)
        canvas.autoresizingMask = [.width, .height]
        canvas.onSceneChange = { [weak self] in
            guard let self else { return }
            // Stamp for "Recent" sorting HERE (real edits), not in
            // scheduleAutosave — board switches also schedule saves now.
            if self.boards.indices.contains(self.currentBoard) {
                self.boards[self.currentBoard].modified = Date().timeIntervalSince1970 * 1000
            }
            self.scheduleAutosave()
        }
        window.contentView = canvas
        window.orderFront(nil)

        topToolbar = TopToolbarWindow(controller: controller)
        inspector = InspectorWindow(controller: controller)
        searchWindow = SearchWindow(
            query: { [weak self] q in self?.searchBoards(q) ?? [] },
            onPick: { [weak self] hit in self?.jumpToHit(hit) })
        sidebar = RightSidebarWindow(
            controller: controller,
            query: { [weak self] q in self?.searchBoards(q) ?? [] },
            onPick: { [weak self] hit in self?.jumpToHit(hit) },
            onHighlight: { [weak self] ids in self?.canvas.setSearchHighlights(ids) },
            onInsert: { [weak self] id in self?.canvas.insertStencil(id) },
            onSaveSelection: { [weak self] in self?.saveSelectionToLibrary() },
            onImportLibrary: { [weak self] in self?.importLibrary() },
            onDeleteCustom: { [weak self] id in self?.deleteCustomStencil(id) },
            onConnectVault: { [weak self] in self?.connectVault() },
            onTogglePin: { Settings.sidebarPinned.toggle() },
            onClose: { [weak self] in self?.setSidebar(false) })

        canvas.onSlashSearch = { [weak self] in self?.linkFile() }
        canvas.onOpenFile = { [weak self] url in self?.openExcalidraw(url) }
        controller.linkFileAction = { [weak self] in self?.linkFile() }
        controller.linkURLAction = { [weak self] in self?.linkURL() }
        controller.insertImageAction = { [weak self] in self?.insertImage() }
        controller.insertCellAction = { [weak self] lang in self?.canvas.insertCell(language: lang) }
        controller.insertTestCellAction = { [weak self] in self?.canvas.insertTestCell() }
        controller.insertCalendarAction = { [weak self] preset in self?.canvas.insertCalendar(preset: preset) }
        controller.exportNotebookAction = { [weak self] in self?.export(.ipynb) }
        controller.openNotebookAction = { [weak self] in self?.openNotebook() }
        controller.runGraphAction = { [weak self] in self?.canvas.runGraph() }
        controller.restartKernelsAction = { Kernels.shared.restartAll() }
        controller.clearBoardAction = { [weak self] in self?.canvas.clearBoard() }
        controller.saveNowAction = { [weak self] in self?.saveNow() }
        controller.openExportAction = { [weak self] in self?.openExportWheel() }

        // BYOK AI chat: give the agent every board tool, dock the panel
        // bottom-right (it collapses to a sparkle bubble).
        agentEngine.tools = BoardTools(
            canvas: canvas, controller: controller,
            listBoards: { [weak self] in self?.boards.map(\.name) ?? [] },
            currentBoard: { [weak self] in self?.currentBoard ?? 0 },
            switchBoard: { [weak self] i in self?.selectBoard(i) },
            newBoard: { [weak self] in self?.addBoard() },
            manage: { [weak self] action, args in
                self?.manageBoards(action, args) ?? "error: app unavailable"
            })
        chat = ChatWindow(engine: agentEngine)
        canvas.onAskAI = { [weak self] ids in self?.chat.openPrompt(selection: ids) }

        // MCP: let external frontier models operate this same live board. Off
        // until the user enables it; reuses the agent's tools (minus code exec).
        if let tools = agentEngine.tools {
            mcpServer = MCPServer(handler: MCPHandler(tools: tools), token: Self.mcpToken())
            if Settings.mcpEnabled { mcpServer?.start() }
        }

        // Restore the last-used drawing style (pen color, sloppiness, pressure…)
        // and persist future changes, debounced so slider drags don't thrash.
        if let saved = Settings.savedStyle { controller.style = saved }
        styleSaver = controller.$style
            .dropFirst()
            .debounce(for: .seconds(0.5), scheduler: DispatchQueue.main)
            .sink { Settings.savedStyle = $0 }
        controller.setEditOpacity = { [weak self] v in
            self?.menuBar.rebuildMenu()
            self?.canvas.editBoardOpacity = v; self?.canvas.needsDisplay = true
        }
        controller.setKeepIcons = { [weak self] on in
            Settings.keepDesktopIcons = on
            if let self, self.window.isEditing { self.window.setEditing(true) }
        }
        controller.setLinkColorAction = { [weak self] _ in
            self?.menuBar.rebuildMenu()
            self?.canvas.needsDisplay = true
        }
        controller.setLinkStyleAction = { [weak self] _ in
            self?.canvas.restyleFileNodes()
        }
        controller.setStayOnWallpaperAction = { [weak self] on in
            guard let self, !self.window.isEditing else { return }
            on ? self.window.orderFront(nil) : self.window.orderOut(nil)   // apply now if idle
        }
        controller.undoAction = { [weak self] in self?.canvas.performUndo() }
        controller.redoAction = { [weak self] in self?.canvas.performRedo() }
        controller.openSearchAction = { [weak self] in self?.openSearch() }
        controller.connectVaultAction = { [weak self] in self?.connectVault() }
        controller.focusElementAction = { [weak self] id in self?.canvas.focusElement(id) }
        controller.toggleSidebarAction = { [weak self] in
            guard let self else { return }
            self.setSidebar(!self.sidebar.isVisible)
        }
        controller.openSidebarSearchAction = { [weak self] in self?.openSidebarSearch() }
        controller.customStencils = PersonalLibraryStore.load()
        controller.saveSelectionToLibraryAction = { [weak self] in self?.saveSelectionToLibrary() }
        controller.importLibraryAction = { [weak self] in self?.importLibrary() }
        controller.deleteCustomStencilAction = { [weak self] id in self?.deleteCustomStencil(id) }
        controller.insertVaultNoteByPathAction = { [weak self] rel in self?.insertVaultNote(relativePath: rel) }
        controller.disconnectVaultAction = { [weak self] in self?.disconnectVault() }

        // Route canvas keyboard shortcuts (tool keys, arrows, delete, "/", …) to
        // the canvas whichever chrome panel happens to be key — but never while
        // typing in a text field. ⌘-combos keep the normal responder chain
        // (performKeyEquivalent), so grouping/undo/etc. still work.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window.isEditing else { return event }
            // Panel toggles are handled app-wide, BEFORE dispatch: once the
            // rail/sidebar filter field owns the keyboard, the canvas never
            // sees ⌘B/⌘F — so a second press must be caught here to close.
            // Arrow keys silently add .function/.numericPad to the flags —
            // strip them or `mods == .command` never matches ⌘↑/⌘↓ (and
            // `.isEmpty` never matches plain ←/→).
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.function, .numericPad])
            let railKey = self.boardRail?.panel.isKeyWindow == true
            if mods == .command {
                switch event.charactersIgnoringModifiers {
                case "b": self.toggleRail(); return nil
                case "f": self.toggleSidebarSearch(); return nil
                default: break
                }
                // ⌘↑ / ⌘↓ flip through boards in the rail's display order.
                // Allowed while the rail's filter is focused; blocked in other
                // text fields (chat, rename), where ⌘arrows move the caret.
                if railKey || !self.isTextEditing() {
                    switch event.keyCode {
                    case 126: self.stepBoard(-1); return nil   // ⌘↑
                    case 125: self.stepBoard(1); return nil    // ⌘↓
                    default: break
                    }
                }
            }
            // Plain ←/→ while the rail is key: group collapse/expand (the rail
            // declines when its filter has text, keeping caret movement).
            if mods.isEmpty, railKey {
                switch event.keyCode {
                case 123: if self.controller.railKeyHandler?("left") == true { return nil }
                case 124: if self.controller.railKeyHandler?("right") == true { return nil }
                default: break
                }
            }
            guard !self.isTextEditing(), !event.modifierFlags.contains(.command) else { return event }
            self.canvas.keyDown(with: event)
            return nil
        }

        controller.addTab = { [weak self] in self?.addBoard() }
        controller.selectTab = { [weak self] i in self?.selectBoard(i) }
        controller.renameTab = { [weak self] i, name in self?.renameBoard(i, name) }
        controller.closeTab = { [weak self] i in self?.closeBoard(i) }
        controller.moveTab = { [weak self] from, to in self?.moveBoard(from, to) }
        controller.exportTab = { [weak self] i, kind in self?.exportBoard(i, kind) }

        // Board browser (left rail).
        controller.toggleRailAction = { [weak self] in self?.toggleRail() }
        controller.selectBoardById = { [weak self] id in self?.selectBoardById(id) }
        controller.renameBoardById = { [weak self] id, name in
            guard let self, let i = self.boards.firstIndex(where: { $0.id == id }) else { return }
            self.renameBoard(i, name)
        }
        controller.closeBoardById = { [weak self] id in
            guard let self, let i = self.boards.firstIndex(where: { $0.id == id }) else { return }
            // Deleting from the rail is permanent (no undo) and the board's
            // contents may not be visible — confirm first.
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("Delete “%@”?", self.boards[i].name)
            alert.informativeText = L("This permanently deletes the board and everything on it. It can't be undone.")
            alert.addButton(withTitle: L("Delete"))
            alert.addButton(withTitle: L("Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            self.closeBoard(i)
        }
        controller.exportBoardById = { [weak self] id, kind in
            guard let self, let i = self.boards.firstIndex(where: { $0.id == id }) else { return }
            self.exportBoard(i, kind)
        }
        controller.duplicateBoardById = { [weak self] id in self?.duplicateBoard(id) }
        controller.newGroupAction = { [weak self] in self?.newBoardGroup() }
        controller.newGroupWithBoardAction = { [weak self] bid in
            guard let self else { return }
            let group = self.newBoardGroup()
            self.moveBoardInRail(bid, toGroup: group.id, before: nil)
        }
        controller.renameGroupAction = { [weak self] id, name in self?.renameBoardGroup(id, name) }
        controller.deleteGroupAction = { [weak self] id in self?.deleteBoardGroup(id) }
        controller.toggleGroupCollapsedAction = { [weak self] id in self?.toggleGroupCollapsed(id) }
        controller.moveBoardAction = { [weak self] bid, gid, before in
            self?.moveBoardInRail(bid, toGroup: gid, before: before)
        }
        boardRail = LeftRailWindow(controller: controller)

        menuBar = MenuBarController(
            onToggleEdit: { [weak self] in self?.toggleEdit() },
            onQuit: { [weak self] in self?.saveNow(); NSApp.terminate(nil) },
            onSetEditOpacity: { [weak self] v in
                self?.canvas.editBoardOpacity = v; self?.canvas.needsDisplay = true
            },
            onSetBoardPattern: { [weak self] p in self?.canvas.boardPattern = p },
            onToggleKeepIcons: { [weak self] _ in
                // Re-apply the window level immediately if currently editing.
                guard let self, self.window.isEditing else { return }
                self.window.setEditing(true)
            },
            onTogglePalette: { [weak self] in self?.togglePalette() },
            onExportPNG: { [weak self] in self?.export(.png) },
            onExportSVG: { [weak self] in self?.export(.svg) },
            onExportHTML: { [weak self] in self?.export(.html) },
            onLinkFile: { [weak self] in self?.linkFile() },
            onSetLinkColor: { [weak self] _ in self?.canvas.needsDisplay = true },
            onOpenFile: { [weak self] in self?.openExcalidrawFile() },
            onSearch: { [weak self] in self?.openSearch() },
            onConnectVault: { [weak self] in self?.connectVault() },
            onInsertVaultNote: { [weak self] in self?.insertVaultNote() },
            onManageMCP: { [weak self] in self?.manageMCP() },
            onCheckForUpdates: { [weak self] in self?.updaterController.checkForUpdates(nil) }
        )

        registerHotKeys()

        controller.openShortcutsAction = { [weak self] in self?.cheatSheet.toggle() }
        controller.configureHotkeysAction = { [weak self] in
            self?.shortcuts = ShortcutsWindow()
            self?.shortcuts.onChange = { [weak self] in self?.registerHotKeys() }
            self?.shortcuts.show()
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Start in Edit Mode so a launch is immediately visible (palette +
        // border appear); otherwise a menu-bar app with a transparent idle
        // board looks like nothing happened.
        toggleEdit()

        if let url = pendingOpenURL { pendingOpenURL = nil; openExcalidraw(url) }

        restoreCamera(currentBoard)   // reopen the last tab where you left it
        syncAINotesVault()            // AI reads the active board's vault
        if ProcessInfo.processInfo.environment["WS_DEMO"] == "1" {
            seedCalendarDemo()
        } else if !AppPaths.isDemoBuild {
            seedWelcomeIfNeeded()
            promptLaunchAtLoginIfNeeded()
        }

        // Dev self-check: open the calendar settings panel shortly after launch.
        if ProcessInfo.processInfo.environment["WS_OPEN_SETTINGS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                NotificationCenter.default.post(name: .bigCalendarOpenSettings, object: SettingsTab.general.rawValue)
            }
        }

        // Dev diagnostic: `WS_DIAG=<file>` writes footprint + CPU for the first
        // 9 s (launch + first snapshot render) and the following 9 s (idle).
        if let diag = ProcessInfo.processInfo.environment["WS_DIAG"], !diag.isEmpty {
            let cpu0 = ProcessMetrics.cpuSeconds()
            let fp0 = ProcessMetrics.footprintMB()
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                let cpu1 = ProcessMetrics.cpuSeconds(), fp1 = ProcessMetrics.footprintMB()
                DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                    let cpu2 = ProcessMetrics.cpuSeconds(), fp2 = ProcessMetrics.footprintMB()
                    let text = String(format: "start: %.1f MB\n0-9s (launch+render): footprint %.1f MB, cpu %.3f s (%.1f%%)\n9-18s (idle): footprint %.1f MB, cpu %.3f s (%.1f%%)\n",
                                      fp0, fp1, cpu1 - cpu0, (cpu1 - cpu0) / 9 * 100,
                                      fp2, cpu2 - cpu1, (cpu2 - cpu1) / 9 * 100)
                    try? text.write(toFile: diag, atomically: true, encoding: .utf8)
                }
            }
        }
    }

    /// Demo build only: first launch on an empty board drops a calendar widget
    /// (the original Big Desktop Calendar) with sample content, plus a headline,
    /// so the component is visible at once.
    private func seedCalendarDemo() {
        guard scene.elements.isEmpty else { return }
        let screen = window.frame
        let cardW = min(1120, screen.width - 160)
        let cardH = cardW * 880 / 1400
        let x = (screen.width - cardW) / 2
        let y = (screen.height - cardH) / 2 + 22

        var els: [Element] = []
        els.append(Element(type: "text", x: x, y: y - 62, width: cardW, height: 40,
                           strokeColor: "#1e1e1e", opacity: 100,
                           text: L("Plan the week, see the year"),
                           fontSize: 30, fontFamily: 1, textAlign: "left", verticalAlign: "top"))
        els.append(Element(type: "text", x: x, y: y - 26, width: cardW, height: 24,
                           strokeColor: "#868e96", opacity: 100,
                           text: L("Double-click the calendar to edit it"),
                           fontSize: 14, fontFamily: 1, textAlign: "left", verticalAlign: "top"))
        var cal = Element(type: "calendar", x: x, y: y, width: cardW, height: cardH)
        cal.calendarData = CalendarPayload.demo().jsonString()
        els.append(cal)

        scene.load(els)
        boards[0].elements = els
        canvas.boardDidChange()
        saveNow()

        // Demo self-check: WS_OPEN_EDITOR=1 opens the live calendar window right
        // away (what a double-click does), so the demo can be verified head-on.
        if ProcessInfo.processInfo.environment["WS_OPEN_EDITOR"] == "1" {
            let id = cal.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.canvas.editCalendar(id)
            }
        }
    }

    /// First run only: seed a hand-drawn welcome board — onboarding made of
    /// ordinary elements the user deletes like anything else. Lands on the
    /// first board if it's still empty, otherwise on its own "Welcome" tab.
    private func seedWelcomeIfNeeded() {
        guard !Settings.welcomeSeeded else { return }
        Settings.welcomeSeeded = true
        let els = WelcomeBoard.elements(center: canvas.sceneCenter())
        if boards.count == 1 && scene.elements.isEmpty {
            scene.load(els)
            boards[0].elements = els
            canvas.boardDidChange()
        } else {
            boards[currentBoard].elements = scene.elements
            boards.append(BoardDoc(name: L("Welcome"), elements: els))
            currentBoard = boards.count - 1
            scene.load(els)
            canvas.boardDidChange()
            controller.tabs = boards.map(\.name)
            controller.currentTab = currentBoard
        }
        saveNow()
    }

    /// First launch only: offer to open Whitespace automatically at login,
    /// then to keep itself updated automatically (in that order).
    private func promptLaunchAtLoginIfNeeded() {
        let needLogin = !Settings.askedLaunchAtLogin && !LoginItem.isEnabled
        let needUpdates = !Settings.askedAutoUpdates
        guard needLogin || needUpdates else { return }
        Settings.askedLaunchAtLogin = true
        Settings.askedAutoUpdates = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            // The canvas sits on the desktop layer, so a plain modal can hide
            // behind the active app. Briefly become a regular app so the prompts
            // are guaranteed frontmost, then drop back to menu-bar-only — unless
            // this is the first session, which keeps its Dock icon throughout.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            if needLogin {
                let alert = NSAlert()
                alert.messageText = L("Open Whitespace at login?")
                alert.informativeText = L("Whitespace lives in your menu bar and on the desktop. Launch it automatically each time you log in? You can change this anytime from the menu-bar menu.")
                alert.addButton(withTitle: L("Open at Login"))
                alert.addButton(withTitle: L("Not Now"))
                if alert.runModal() == .alertFirstButtonReturn {
                    LoginItem.setEnabled(true)
                    self.menuBar.refreshLoginItem()
                }
            }
            if needUpdates {
                let alert = NSAlert()
                alert.messageText = L("Keep Whitespace up to date automatically?")
                alert.informativeText = L("New versions download in the background and install on relaunch — no interruptions. You can change this anytime from the menu-bar menu.")
                alert.addButton(withTitle: L("Enable Auto-Updates"))
                alert.addButton(withTitle: L("Not Now"))
                let updater = self.updaterController.updater
                if alert.runModal() == .alertFirstButtonReturn {
                    updater.automaticallyChecksForUpdates = true
                    updater.automaticallyDownloadsUpdates = true
                } else {
                    // Answered here — Sparkle shouldn't re-ask with its own
                    // permission dialog later.
                    updater.automaticallyChecksForUpdates = false
                }
            }
            if !self.firstSessionDock { NSApp.setActivationPolicy(.accessory) }
        }
    }

    private func registerHotKeys() {
        HotKeyCenter.shared.register(id: 1, keyCode: Settings.editKeyCode,
                                     modifiers: Settings.editMods) { [weak self] in self?.toggleEdit() }
        HotKeyCenter.shared.register(id: 2, keyCode: Settings.paletteKeyCode,
                                     modifiers: Settings.paletteMods) { [weak self] in self?.togglePalette() }
        // ⌘I summons the AI prompt. NOTE: global — overrides italics in other
        // apps while Whitespace runs (user's explicit choice).
        HotKeyCenter.shared.register(id: 3, keyCode: UInt32(kVK_ANSI_I),
                                     modifiers: UInt32(cmdKey)) { [weak self] in
            self?.chat.toggleFromHotkey()
        }
    }

    /// The screen the cursor is currently on (the desktop the user is using).
    private static func activeScreen() -> NSScreen? {
        let loc = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(loc, $0.frame, false) } ?? NSScreen.main
    }

    private func toggleEdit() {
        let editing = !window.isEditing
        if editing, let screen = Self.activeScreen() {
            // Launch the whiteboard on whichever display the cursor is on.
            window.fit(to: screen)
        }
        window.setEditing(editing)
        canvas.isEditing = editing
        menuBar.setEditing(editing)
        if editing {
            window.makeFirstResponder(canvas)
            if !paletteHidden { showChrome() }
        } else {
            hideChrome()
            saveNow()
            // Optionally hide the whole canvas (clean desktop) instead of leaving
            // the drawings on the wallpaper.
            if !Settings.stayOnWallpaper { window.orderOut(nil) }
        }
    }

    /// Full chrome, tied to entering/leaving edit mode: the palette (top toolbar
    /// + inspector) plus the right sidebar and transient overlays.
    private func showChrome() {
        setPalette(true)
        if Settings.sidebarPinned { setSidebar(true) }   // pinned → reopens with the chrome
    }
    private func hideChrome() {
        setPalette(false)
        sidebar?.hide(); canvas.setSearchHighlights([]); controller.sidebarVisible = false
        boardRail?.hide(); controller.railVisible = false
    }

    /// Just the tool palette — top toolbar + inspector (and transient overlays).
    /// Deliberately does NOT touch the right sidebar, so ⌥⌘Q leaves it open.
    private func setPalette(_ show: Bool) {
        if show {
            topToolbar.show(); inspector.show()
            chat?.show()
        } else {
            topToolbar.hide(); inspector.hide()
            cheatSheet.hide(); searchWindow?.close()
            chat?.hide()
        }
    }

    /// Toggle the right sidebar (search / library / vault) from the top-toolbar
    /// button. Opening slides the panel in; closing clears any search highlight.
    private func setSidebar(_ show: Bool) {
        guard sidebar != nil else { return }
        if show { refreshVault(); sidebar.show() } else { sidebar.hide(); canvas.setSearchHighlights([]) }
        controller.sidebarVisible = show
    }

    /// ⌘F: open the sidebar (if hidden) and switch it to the Search tab. Bumping
    /// the tick tells `SidebarView` to select Search even if it was left on
    /// Library or Vault. Deliberately doesn't force keyboard focus, to keep the
    /// glass panel's frosted (inactive) look.
    private func openSidebarSearch() {
        guard sidebar != nil else { return }
        if !sidebar.isVisible { setSidebar(true) }
        controller.sidebarSearchTick += 1
    }

    /// ⌘F is a toggle: closed → open on the Search tab; open → close.
    private func toggleSidebarSearch() {
        guard sidebar != nil else { return }
        if sidebar.isVisible { setSidebar(false) } else { openSidebarSearch() }
    }

    /// Capture the current canvas selection as a named custom stencil in the
    /// personal library (Library tab), persisted across launches.
    private func saveSelectionToLibrary() {
        guard let elements = canvas.captureSelectionAsStencil(), !elements.isEmpty else {
            NSSound.beep(); return
        }
        let alert = NSAlert()
        alert.messageText = L("Save to Library")
        alert.informativeText = L("Name this stencil so you can drop it again later.")
        alert.addButton(withTitle: L("Save"))
        alert.addButton(withTitle: L("Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = L("e.g. Auth flow")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let stencil = CustomStencil(id: UUID().uuidString,
                                    name: typed.isEmpty ? L("Untitled") : typed,
                                    elements: elements)
        var lib = controller.customStencils
        lib.append(stencil)
        controller.customStencils = lib
        PersonalLibraryStore.save(lib)
    }

    /// Import one or more Excalidraw library files (.excalidrawlib) — or whole
    /// .excalidraw drawings — as custom stencils in the personal library.
    private func importLibrary() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.message = L("Choose Excalidraw library files (.excalidrawlib)")
        var types: [UTType] = [.json]
        if let t = UTType(filenameExtension: "excalidrawlib") { types.insert(t, at: 0) }
        if let t = UTType(filenameExtension: "excalidraw") { types.append(t) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK else { return }
        let imported = panel.urls.flatMap { LibraryImport.stencils(from: $0) }
        guard !imported.isEmpty else {
            NSSound.beep()
            let a = NSAlert()
            a.messageText = L("Nothing to import")
            a.informativeText = L("That file didn't contain any library items Whitespace could read.")
            a.runModal()
            return
        }
        // Skip stencils already in the library (same name + same element count),
        // so re-importing a pack doesn't duplicate everything.
        var lib = controller.customStencils
        var seen = Set(lib.map { "\($0.name.lowercased())|\($0.elements.count)" })
        var added = 0, skipped = 0
        for s in imported {
            let key = "\(s.name.lowercased())|\(s.elements.count)"
            if seen.contains(key) { skipped += 1; continue }
            seen.insert(key)
            lib.append(s)
            added += 1
        }
        controller.customStencils = lib
        PersonalLibraryStore.save(lib)
        if skipped > 0 {
            let a = NSAlert()
            a.messageText = L(added == 1 ? "Imported %@ stencil" : "Imported %@ stencils", String(added))
            a.informativeText = L("Skipped %@ already in your library.", String(skipped))
            a.runModal()
        }
    }

    /// Remove a saved custom stencil and persist the change.
    private func deleteCustomStencil(_ id: String) {
        var lib = controller.customStencils
        lib.removeAll { $0.id == id }
        controller.customStencils = lib
        PersonalLibraryStore.save(lib)
        StencilThumbnails.invalidate(id)
    }

    /// Hide/show the whole tool palette (both panels) while staying in drawing
    /// mode (⌥⌘Q).
    private func togglePalette() {
        guard window.isEditing else { return }
        paletteHidden.toggle()
        setPalette(!paletteHidden)   // sidebar stays as-is — ⌥⌘Q only hides the palette
        menuBar.setPaletteHidden(paletteHidden)
    }

    private func scheduleAutosave() {
        autosaveItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.saveNow() }
        autosaveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    private func saveNow() {
        guard !boards.isEmpty else { return }
        boards[currentBoard].elements = scene.elements
        stashCamera()   // persist the current tab's viewport too
        Workspace.save(WorkspaceData(boards: boards, current: currentBoard, groups: boardGroups))
        syncRail()   // every board mutation ends here — keep the rail in step
    }

    // MARK: Tabs / boards

    /// Stash the live viewport into the current board before we leave it.
    private func stashCamera() {
        guard boards.indices.contains(currentBoard) else { return }
        let cam = canvas.cameraState
        boards[currentBoard].viewX = Double(cam.offset.x)
        boards[currentBoard].viewY = Double(cam.offset.y)
        boards[currentBoard].zoom = Double(cam.zoom)
    }

    /// Restore a board's saved viewport (leaving the camera untouched if it has
    /// none yet, so brand-new boards keep the default view).
    private func restoreCamera(_ index: Int) {
        guard boards.indices.contains(index),
              let x = boards[index].viewX, let y = boards[index].viewY,
              let z = boards[index].zoom else { return }
        // Clamp zoom — a corrupted/zero value would divide-by-zero every hit-test.
        let zoom = max(Camera.minZoom, min(Camera.maxZoom, CGFloat(z)))
        canvas.cameraState = (CGPoint(x: x, y: y), zoom)
    }

    private func selectBoard(_ index: Int) {
        guard index >= 0, index < boards.count, index != currentBoard else { return }
        boards[currentBoard].elements = scene.elements   // stash current
        stashCamera()
        currentBoard = index
        scene.load(boards[index].elements)
        canvas.boardDidChange()
        restoreCamera(index)
        controller.currentTab = index
        // Defer the disk write (encoding EVERY board synchronously made each
        // click pay the whole workspace's JSON cost); sync the rail highlight now.
        syncRail()
        scheduleAutosave()
        syncAINotesVault()   // AI reads this board's vault
        if controller.sidebarVisible { refreshVault() }   // vault is per-board
    }

    private func addBoard() {
        boards[currentBoard].elements = scene.elements
        stashCamera()
        let board = BoardDoc(name: "\(L("Board")) \(boards.count + 1)")
        boards.append(board)
        currentBoard = boards.count - 1
        scene.load(board.elements)
        canvas.boardDidChange()
        controller.tabs = boards.map(\.name)
        controller.currentTab = currentBoard
        saveNow()
    }

    /// Open a `.excalidraw` file as a new board. The load is lossless: embedded
    /// images are materialized, and every field we don't model is kept in the
    /// board's sidecar so a later save/export hands it back to Excalidraw intact.
    private func openExcalidraw(_ url: URL) {
        let doc = DocumentStore.loadFull(from: url)
        let elements = doc.elements
        boards[currentBoard].elements = scene.elements
        stashCamera()   // keep the board we're leaving's viewport
        let name = url.deletingPathExtension().lastPathComponent
        var board = BoardDoc(name: name.isEmpty ? L("Opened") : name, elements: elements)
        if !doc.sidecar.isEmpty { board.sidecar = doc.sidecar }
        boards.append(board)
        currentBoard = boards.count - 1
        scene.load(elements)
        canvas.boardDidChange()
        controller.tabs = boards.map(\.name)
        controller.currentTab = currentBoard
        saveNow()
    }

    private func openExcalidrawFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if let t = UTType(filenameExtension: "excalidraw") {
            panel.allowedContentTypes = [t, .json]
        }
        panel.message = L("Open an .excalidraw file as a new board")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { openExcalidraw(url) }
    }

    private func moveBoard(_ from: Int, _ to: Int) {
        guard from != to, boards.indices.contains(from), boards.indices.contains(to) else { return }
        boards[currentBoard].elements = scene.elements
        stashCamera()   // reorder doesn't change what board you're on — keep its viewport
        let curId = boards[currentBoard].id
        let moved = boards.remove(at: from)
        boards.insert(moved, at: to)
        currentBoard = boards.firstIndex { $0.id == curId } ?? to
        controller.tabs = boards.map(\.name)
        controller.currentTab = currentBoard
        saveNow()
    }

    private func exportBoard(_ index: Int, _ kind: String) {
        guard boards.indices.contains(index) else { return }
        let elements = index == currentBoard ? scene.elements : boards[index].elements
        guard Export.contentBounds(elements) != nil else {
            let alert = NSAlert()
            alert.messageText = L("Nothing to export")
            alert.informativeText = L("“%@” is empty.", boards[index].name)
            alert.runModal(); return
        }
        let panel = NSSavePanel()
        let name = boards[index].name
        panel.nameFieldStringValue = "\(name).\(kind)"
        panel.allowedContentTypes = [
            kind == "png" ? .png : kind == "html" ? .html : kind == "ipynb" ? Self.ipynbType
                : kind == "excalidraw" ? (UTType(filenameExtension: "excalidraw") ?? .json) : .svg,
        ]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch kind {
        case "png": try? Export.png(elements)?.write(to: url, options: .atomic)
        case "html": try? Export.html(elements, title: name)?.write(to: url, atomically: true, encoding: .utf8)
        case "ipynb": try? Notebook.exportIPYNB(elements)?.write(to: url, options: .atomic)
        case "excalidraw": DocumentStore.save(elements, to: url, sidecar: boards[index].sidecar)
        default: try? Export.svg(elements)?.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func renameBoard(_ index: Int, _ name: String) {
        guard index >= 0, index < boards.count else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        boards[index].name = trimmed.isEmpty ? boards[index].name : trimmed
        controller.tabs = boards.map(\.name)
        saveNow()
    }

    private func closeBoard(_ index: Int) {
        guard boards.count > 1, index >= 0, index < boards.count else { return }
        // Flush in-flight edits + viewport first — otherwise closing a DIFFERENT
        // tab reloads the current board from its stale stored copy.
        if index != currentBoard { boards[currentBoard].elements = scene.elements; stashCamera() }
        boards.remove(at: index)
        if index < currentBoard {
            currentBoard -= 1                       // same board, shifted down
        } else {
            currentBoard = min(currentBoard, boards.count - 1)
        }
        scene.load(boards[currentBoard].elements)
        canvas.boardDidChange()
        restoreCamera(currentBoard)   // land on the destination board's viewport
        controller.tabs = boards.map(\.name)
        controller.currentTab = currentBoard
        saveNow()
    }

    // MARK: Board browser (left rail)

    /// Mirror boards/groups into the controller for the rail view. Equatable
    /// guards keep SwiftUI from re-diffing on every autosave when nothing moved.
    private func syncRail() {
        let rb = boards.map {
            RailBoard(id: $0.id, name: $0.name, groupId: $0.groupId, modified: $0.modified ?? 0)
        }
        let rg = boardGroups.map { RailGroup(id: $0.id, name: $0.name, collapsed: $0.collapsed) }
        if controller.railBoards != rb { controller.railBoards = rb }
        if controller.railGroups != rg { controller.railGroups = rg }
        let cur = boards.indices.contains(currentBoard) ? boards[currentBoard].id : nil
        if controller.currentBoardId != cur { controller.currentBoardId = cur }
    }

    private func toggleRail() {
        guard boardRail != nil, window.isEditing else { return }
        if boardRail.isVisible {
            boardRail.hide()
            controller.railVisible = false
            // Hand the keyboard back to the canvas so tool keys work right away.
            window.makeKey()
            window.makeFirstResponder(canvas)
        } else {
            syncRail()
            boardRail.show()
            controller.railVisible = true
        }
    }

    private func selectBoardById(_ id: String) {
        guard let i = boards.firstIndex(where: { $0.id == id }) else { return }
        selectBoard(i)
    }

    /// Board indexes in the rail's display order: ungrouped first, then each
    /// EXPANDED group's members (collapsed groups are filed away — stepping
    /// skips them; open the rail and → to expand), each block sorted by the
    /// current rail sort mode.
    private func railDisplayOrder() -> [Int] {
        let mode = Settings.boardSortMode
        func sorted(_ idxs: [Int]) -> [Int] {
            switch mode {
            case "name":
                return idxs.sorted {
                    boards[$0].name.localizedCaseInsensitiveCompare(boards[$1].name) == .orderedAscending
                }
            case "recent":
                return idxs.sorted { (boards[$0].modified ?? 0) > (boards[$1].modified ?? 0) }
            default:
                return idxs
            }
        }
        var order = sorted(boards.indices.filter { boards[$0].groupId == nil })
        for g in boardGroups where !g.collapsed {
            order += sorted(boards.indices.filter { boards[$0].groupId == g.id })
        }
        return order
    }

    /// ⌘↑ / ⌘↓: previous/next board. With the rail open, the rail drives the
    /// step (it pauses on collapsed group headers instead of switching through
    /// their hidden boards); closed, step directly, skipping collapsed groups.
    private func stepBoard(_ delta: Int) {
        if boardRail?.isVisible == true,
           controller.railKeyHandler?(delta > 0 ? "cmdDown" : "cmdUp") == true {
            return
        }
        let order = railDisplayOrder()
        guard order.count > 1 else { return }
        let pos = order.firstIndex(of: currentBoard) ?? 0
        selectBoard(order[(pos + delta + order.count) % order.count])
    }

    /// Copy a board (elements, vault binding, viewport) as "<name> copy",
    /// inserted right after the original in the same group, and switch to it —
    /// same landing behavior as New Board, so it's immediately ready to rename.
    private func duplicateBoard(_ id: String) {
        guard let i = boards.firstIndex(where: { $0.id == id }) else { return }
        boards[currentBoard].elements = scene.elements   // flush live edits first
        var copy = boards[i]
        copy.id = UUID().uuidString
        copy.name += " copy"
        copy.modified = Date().timeIntervalSince1970 * 1000
        boards.insert(copy, at: i + 1)
        if i < currentBoard { currentBoard += 1 }        // inserted above → shifted down
        controller.tabs = boards.map(\.name)
        controller.currentTab = currentBoard
        selectBoard(i + 1)   // land on the copy (selectBoard saves + syncs the rail)
    }

    /// Create a new (empty) group with a non-colliding default name.
    @discardableResult
    private func newBoardGroup() -> BoardGroup {
        var n = boardGroups.count + 1
        while boardGroups.contains(where: { $0.name == L("Group %@", String(n)) }) { n += 1 }
        let group = BoardGroup(name: L("Group %@", String(n)))
        boardGroups.append(group)
        saveNow()
        return group
    }

    private func renameBoardGroup(_ id: String, _ name: String) {
        guard let i = boardGroups.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { boardGroups[i].name = trimmed }
        saveNow()
    }

    /// Delete a group; its boards become ungrouped (never deleted).
    private func deleteBoardGroup(_ id: String) {
        boardGroups.removeAll { $0.id == id }
        for i in boards.indices where boards[i].groupId == id { boards[i].groupId = nil }
        saveNow()
    }

    private func toggleGroupCollapsed(_ id: String) {
        guard let i = boardGroups.firstIndex(where: { $0.id == id }) else { return }
        boardGroups[i].collapsed.toggle()
        saveNow()
    }

    /// The AI/MCP `boards` tool: every rail capability, addressed by board
    /// index and group NAME (models think in names, not internal ids).
    private func manageBoards(_ action: String, _ args: [String: Any]) -> String {
        let index = (args["index"] as? NSNumber)?.intValue ?? args["index"] as? Int
        let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespaces)
        let groupArg = (args["group"] as? String)?.trimmingCharacters(in: .whitespaces)
        func board(_ i: Int?) -> Int? { i.flatMap { boards.indices.contains($0) ? $0 : nil } }
        func group(_ n: String?) -> BoardGroup? {
            n.flatMap { gn in boardGroups.first { $0.name == gn } }
        }
        let groupList = boardGroups.isEmpty ? "none"
            : boardGroups.map(\.name).joined(separator: ", ")

        switch action {
        case "list":
            let names = Dictionary(uniqueKeysWithValues: boardGroups.map { ($0.id, $0.name) })
            var out = boards.enumerated().map { i, b in
                var line = "\(i)\(i == currentBoard ? " (current)" : ""): \(b.name)"
                if let g = b.groupId, let gn = names[g] { line += " [group: \(gn)]" }
                return line
            }.joined(separator: "\n")
            out += "\ngroups: \(groupList)"
            return out
        case "switch":
            guard let i = board(index) else { return "error: bad index" }
            selectBoard(i)
            return "switched to \(boards[i].name)"
        case "new":
            addBoard()
            return "created \(boards[currentBoard].name) (now current)"
        case "rename":
            guard let i = board(index) else { return "error: bad index" }
            guard let name, !name.isEmpty else { return "error: missing name" }
            renameBoard(i, name)
            return "renamed board \(i) to \(name)"
        case "duplicate":
            guard let i = board(index) else { return "error: bad index" }
            duplicateBoard(boards[i].id)
            return "duplicated as \(boards[currentBoard].name) (now current)"
        case "close":
            guard let i = board(index) else { return "error: bad index" }
            guard boards.count > 1 else { return "error: can't close the last board" }
            let closing = boards[i].name
            closeBoard(i)
            return "closed \(closing)"
        case "new_group":
            let g = newBoardGroup()
            if let name, !name.isEmpty { renameBoardGroup(g.id, name) }
            return "created group \(name?.isEmpty == false ? name! : g.name)"
        case "rename_group":
            guard let g = group(groupArg) else { return "error: no group named '\(groupArg ?? "")' (groups: \(groupList))" }
            guard let name, !name.isEmpty else { return "error: missing name" }
            renameBoardGroup(g.id, name)
            return "renamed group to \(name)"
        case "delete_group":
            guard let g = group(groupArg) else { return "error: no group named '\(groupArg ?? "")' (groups: \(groupList))" }
            deleteBoardGroup(g.id)
            return "deleted group \(g.name) — its boards are now ungrouped"
        case "move_to_group":
            guard let i = board(index) else { return "error: bad index" }
            let moving = boards[i].name
            if let groupArg, !groupArg.isEmpty {
                guard let g = group(groupArg) else {
                    return "error: no group named '\(groupArg)' — create it with new_group (groups: \(groupList))"
                }
                moveBoardInRail(boards[i].id, toGroup: g.id, before: nil)
                return "moved \(moving) into \(g.name)"
            }
            moveBoardInRail(boards[i].id, toGroup: nil, before: nil)
            return "ungrouped \(moving)"
        default:
            return "error: unknown action '\(action)'"
        }
    }

    /// Rail drag-sort: land `boardId` in `gid` (nil = ungrouped) immediately
    /// before `before` (nil = end). Manual order is the boards array order.
    private func moveBoardInRail(_ boardId: String, toGroup gid: String?, before: String?) {
        guard let from = boards.firstIndex(where: { $0.id == boardId }) else { return }
        boards[currentBoard].elements = scene.elements
        stashCamera()   // reorder doesn't change the visible board — keep its viewport
        let curId = boards[currentBoard].id
        var moved = boards.remove(at: from)
        moved.groupId = gid
        if let before, let bi = boards.firstIndex(where: { $0.id == before }) {
            boards.insert(moved, at: bi)
        } else if let gid, let last = boards.lastIndex(where: { $0.groupId == gid }) {
            // Dropped on the group header → end of THAT group, not the array end.
            boards.insert(moved, at: last + 1)
        } else {
            boards.append(moved)
        }
        currentBoard = boards.firstIndex { $0.id == curId } ?? 0
        controller.tabs = boards.map(\.name)
        controller.currentTab = currentBoard
        saveNow()
    }

    private enum ExportKind { case png, svg, html, ipynb, excalidraw }

    private static let ipynbType = UTType(filenameExtension: "ipynb") ?? .json

    /// What an export writes: just the current selection if anything is
    /// selected (with the bound labels of any selected shape so text isn't
    /// dropped), otherwise the whole board. Export crops to content bounds, so
    /// a subset exports as exactly that section.
    private func elementsToExport() -> [Element] {
        let sel = scene.selection
        guard !sel.isEmpty else { return scene.elements }
        return scene.elements.filter { e in
            sel.contains(e.id) || (e.containerId.map(sel.contains) ?? false)
        }
    }

    private func export(_ kind: ExportKind) {
        let elements = elementsToExport()
        guard Export.contentBounds(elements) != nil else {
            let alert = NSAlert()
            alert.messageText = L("Nothing to export")
            alert.informativeText = L("Draw something first, then export.")
            alert.runModal()
            return
        }
        let selecting = !scene.selection.isEmpty
        let boardName = boards.indices.contains(currentBoard) ? boards[currentBoard].name : "whiteboard"
        let name = selecting ? L("%@ selection", boardName) : boardName
        let ext: String
        let type: UTType
        switch kind {
        case .png: ext = "png"; type = .png
        case .html: ext = "html"; type = .html
        case .ipynb: ext = "ipynb"; type = Self.ipynbType
        case .svg: ext = "svg"; type = .svg
        case .excalidraw:
            ext = "excalidraw"; type = UTType(filenameExtension: "excalidraw") ?? .json
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name).\(ext)"
        panel.allowedContentTypes = [type]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch kind {
        case .png:
            try? Export.png(elements)?.write(to: url, options: .atomic)
        case .svg:
            try? Export.svg(elements)?.write(to: url, atomically: true, encoding: .utf8)
        case .html:
            try? Export.html(elements, title: name)?.write(to: url, atomically: true, encoding: .utf8)
        case .ipynb:
            try? Notebook.exportIPYNB(elements)?.write(to: url, options: .atomic)
        case .excalidraw:
            DocumentStore.save(elements, to: url,
                               sidecar: boards.indices.contains(currentBoard) ? boards[currentBoard].sidecar : nil)
        }
    }

    /// ⌘E: the Liquid Glass wheel with one wedge per export format.
    private func openExportWheel() {
        let options = [
            ChartWheelOption(type: "vault", title: L("Vault")),
            ChartWheelOption(type: "png", title: "PNG"),
            ChartWheelOption(type: "svg", title: "SVG"),
            ChartWheelOption(type: "html", title: "HTML"),
            ChartWheelOption(type: "ipynb", title: "Notebook"),
            ChartWheelOption(type: "excalidraw", title: "Excalidraw"),
        ]
        exportWheel.present(options: options,
                            hubTitle: L("Export board"),
                            hubSymbol: "square.and.arrow.up") { [weak self] choice in
            guard let self, let choice else { return }
            switch choice {
            case "vault": self.saveToVault()
            case "png": self.export(.png)
            case "svg": self.export(.svg)
            case "html": self.export(.html)
            case "ipynb": self.export(.ipynb)
            case "excalidraw": self.export(.excalidraw)
            default: break
            }
        }
    }

    /// Resolve the vault export folder, setting it up on first use. Returns nil
    /// if the user cancels the one-time picker.
    private func vaultExportFolder() -> URL? {
        let fm = FileManager.default
        // Reuse a previously chosen folder if it still exists.
        let saved = Settings.vaultExportFolder
        if !saved.isEmpty {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: saved, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: saved)
            }
        }
        // First use: default to <board's connected vault>/Whitespace, else
        // ~/Notes/Whitespace; let the user confirm or pick another spot once.
        let boardVault = boards.indices.contains(currentBoard) ? boards[currentBoard].vaultPath : nil
        let base = boardVault.map { URL(fileURLWithPath: $0) }
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Notes")
        let suggested = base.appendingPathComponent("Whitespace")

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Save Here")
        panel.message = L("Choose where Whitespace saves boards to your vault (created once, reused after).")
        panel.directoryURL = fm.fileExists(atPath: base.path) ? base : fm.homeDirectoryForCurrentUser
        panel.nameFieldStringValue = "Whitespace"
        NSApp.activate(ignoringOtherApps: true)
        let chosen = panel.runModal() == .OK ? (panel.url ?? suggested) : nil
        guard let dest = chosen else { return nil }
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        Settings.vaultExportFolder = dest.path
        return dest
    }

    /// "Save to Vault": write a PNG (renders inline in Obsidian) plus the
    /// .excalidraw source (re-editable) into the vault export folder, named by
    /// board + date, never overwriting.
    private func saveToVault() {
        let elements = elementsToExport()
        guard Export.contentBounds(elements) != nil else {
            let a = NSAlert(); a.messageText = L("Nothing to save")
            a.informativeText = L("Draw something first."); a.runModal(); return
        }
        guard let dir = vaultExportFolder() else { return }
        let boardName = boards.indices.contains(currentBoard) ? boards[currentBoard].name : "whiteboard"
        let name = scene.selection.isEmpty ? boardName : L("%@ selection", boardName)
        let stamp = Self.vaultDateFormatter.string(from: Date())
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let base = "\(safe) \(stamp)"

        // Never clobber: append a counter if the base already exists.
        let fm = FileManager.default
        var stem = base, n = 2
        while fm.fileExists(atPath: dir.appendingPathComponent("\(stem).png").path)
            || fm.fileExists(atPath: dir.appendingPathComponent("\(stem).excalidraw").path) {
            stem = "\(base) (\(n))"; n += 1
        }
        let png = dir.appendingPathComponent("\(stem).png")
        let src = dir.appendingPathComponent("\(stem).excalidraw")
        try? Export.png(elements)?.write(to: png, options: .atomic)
        DocumentStore.save(elements, to: src,
                           sidecar: boards.indices.contains(currentBoard) ? boards[currentBoard].sidecar : nil)

        // Confirm quietly with a reveal option.
        let a = NSAlert()
        a.messageText = L("Saved to your vault")
        a.informativeText = "\(stem).png (+ .excalidraw source)\nin \(dir.path)"
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Reveal in Finder"))
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([png])
        }
    }

    private static let vaultDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HHmm"
        return f
    }()

    /// Import a `.ipynb` and lay its code cells out on the current board.
    private func openNotebook() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = [Self.ipynbType, .json]
        panel.message = L("Choose a Jupyter notebook to import")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let cells = Notebook.importIPYNB(data, at: CGPoint(x: 80, y: 80))
        guard !cells.isEmpty else { return }
        canvas.addImportedCells(cells)
    }

    // MARK: Cross-board search

    /// Open the Liquid Glass search panel over all boards (⌘F).
    private func openSearch() {
        boards[currentBoard].elements = scene.elements   // include unsaved edits
        NSApp.activate(ignoringOtherApps: true)
        searchWindow.show()
    }

    /// Case-insensitive match against every element's text + link, across all
    /// boards. Returns hits with the board and element to jump to.
    private func searchBoards(_ query: String) -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        var hits: [SearchHit] = []
        for (bi, board) in boards.enumerated() {
            for e in board.elements {
                let text = e.text ?? ""
                let link = e.link ?? ""
                guard text.lowercased().contains(q) || link.lowercased().contains(q) else { continue }
                // Which field matched drives both the snippet and the group bucket.
                let matchedLink = link.lowercased().contains(q) && !text.lowercased().contains(q)
                let raw = matchedLink ? link : text
                let snippet = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ")
                let kind: String
                switch e.type {
                case "cell": kind = L("Code")
                case "frame": kind = L("Frame")
                case "image", "link": kind = L("Link")
                default: kind = matchedLink ? L("Link") : (e.type == "text" ? L("Text") : L("Shape"))
                }
                hits.append(SearchHit(boardIndex: bi, boardName: board.name,
                                      elementId: e.id, snippet: snippet.isEmpty ? "(untitled)" : snippet,
                                      kind: kind))
            }
        }
        return hits
    }

    /// Switch to the hit's board (same path as selecting a tab) and center it.
    private func jumpToHit(_ hit: SearchHit) {
        if hit.boardIndex != currentBoard { selectBoard(hit.boardIndex) }
        controller.focusElementAction?(hit.elementId)
    }

    // MARK: Obsidian vault

    /// Bind the current board to an Obsidian vault folder (persisted per board).
    private func connectVault() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("Connect")
        panel.message = L("Choose your Obsidian vault folder")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        boards[currentBoard].vaultPath = url.path
        saveNow()
        refreshVault()
        syncAINotesVault()
    }

    /// Unbind the current board's vault (back to the empty "Connect vault…" state).
    private func disconnectVault() {
        guard boards.indices.contains(currentBoard) else { return }
        boards[currentBoard].vaultPath = nil
        saveNow()
        refreshVault()
        syncAINotesVault()
    }

    /// Point the AI's notes vault at the current board's connected vault (or
    /// ~/Notes if none), so the assistant reads the same vault the sidebar shows.
    private func syncAINotesVault() {
        let path = boards.indices.contains(currentBoard) ? boards[currentBoard].vaultPath : nil
        NotesVault.root = path.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Notes")
    }

    /// Scan the current board's vault for `.md` notes and publish them to the
    /// sidebar's Vault tab (capped so a huge vault can't stall the list).
    private func refreshVault() {
        guard boards.indices.contains(currentBoard),
              let vaultPath = boards[currentBoard].vaultPath else {
            controller.vaultName = nil; controller.vaultPath = nil; controller.vaultNotes = []; return
        }
        let vaultURL = URL(fileURLWithPath: vaultPath).standardizedFileURL
        controller.vaultName = vaultURL.lastPathComponent
        controller.vaultPath = vaultURL.path
        let base = vaultURL.path
        var notes: [VaultNote] = []
        let fm = FileManager.default
        if let en = fm.enumerator(at: vaultURL, includingPropertiesForKeys: [.isRegularFileKey],
                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let u as URL in en {
                guard u.pathExtension.lowercased() == "md" else { continue }
                let p = u.standardizedFileURL.path
                var rel = p.hasPrefix(base + "/") ? String(p.dropFirst(base.count + 1)) : u.lastPathComponent
                if rel.hasSuffix(".md") { rel = String(rel.dropLast(3)) }
                notes.append(VaultNote(id: rel, name: u.deletingPathExtension().lastPathComponent,
                                       folder: (rel as NSString).deletingLastPathComponent))
                if notes.count >= 2000 { break }
            }
        }
        notes.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        controller.vaultNotes = notes
    }

    /// Build an `obsidian://open` link for a vault-relative note path and drop it
    /// as a link node. Shared by the sidebar's Vault tab.
    private func insertVaultNote(relativePath rel: String) {
        guard boards.indices.contains(currentBoard),
              let vaultPath = boards[currentBoard].vaultPath else { return }
        let vaultName = URL(fileURLWithPath: vaultPath).lastPathComponent
        let allowed = CharacterSet.urlQueryAllowed
        let vaultEnc = vaultName.addingPercentEncoding(withAllowedCharacters: allowed) ?? vaultName
        let fileEnc = rel.addingPercentEncoding(withAllowedCharacters: allowed) ?? rel
        let link = "obsidian://open?vault=\(vaultEnc)&file=\(fileEnc)"
        canvas.addLink(link: link, name: (rel as NSString).lastPathComponent)
    }

    /// Pick a note from the connected vault and drop it as an `obsidian://` link.
    private func insertVaultNote() {
        guard boards.indices.contains(currentBoard),
              let vaultPath = boards[currentBoard].vaultPath else {
            let alert = NSAlert()
            alert.messageText = L("No vault connected")
            alert.informativeText = L("Connect an Obsidian vault to this board first (Connect Obsidian Vault…).")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }
        let vaultURL = URL(fileURLWithPath: vaultPath)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = vaultURL
        if let md = UTType(filenameExtension: "md") { panel.allowedContentTypes = [md] }
        panel.prompt = L("Insert")
        panel.message = L("Choose a note from the vault")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let noteURL = panel.url else { return }

        // obsidian://open?vault=<folderName>&file=<relativePathWithoutExtension>
        let vaultName = vaultURL.lastPathComponent
        let vaultBase = vaultURL.standardizedFileURL.path
        let notePath = noteURL.standardizedFileURL.path
        var relative = notePath.hasPrefix(vaultBase + "/")
            ? String(notePath.dropFirst(vaultBase.count + 1))
            : noteURL.lastPathComponent
        if relative.hasSuffix(".md") { relative = String(relative.dropLast(3)) }

        let allowed = CharacterSet.urlQueryAllowed
        let vaultEnc = vaultName.addingPercentEncoding(withAllowedCharacters: allowed) ?? vaultName
        let fileEnc = relative.addingPercentEncoding(withAllowedCharacters: allowed) ?? relative
        let link = "obsidian://open?vault=\(vaultEnc)&file=\(fileEnc)"
        canvas.addLink(link: link, name: noteURL.deletingPathExtension().lastPathComponent)
    }

    /// Pick a file/folder with the native panel and drop a linked node.
    private func linkFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("Link")
        panel.message = L("Choose a file or folder to link onto the whiteboard")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            canvas.addFileNode(path: url.path)
        }
    }

    private func insertImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = L("Choose an image to place on the whiteboard")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { canvas.addImage(path: url.path) }
    }

    /// Prompt for a URL and drop a 🔗 link node.
    private func linkURL() {
        let alert = NSAlert()
        alert.messageText = L("Link a URL")
        alert.informativeText = L("Web (https://…) or app link (obsidian://…).")
        alert.addButton(withTitle: L("Link"))
        alert.addButton(withTitle: L("Cancel"))
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        tf.placeholderString = "https://…"
        alert.accessoryView = tf
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = tf
        if alert.runModal() == .alertFirstButtonReturn {
            let url = tf.stringValue.trimmingCharacters(in: .whitespaces)
            guard !url.isEmpty else { return }
            let name = URL(string: url)?.host ?? url
            canvas.addLink(link: url, name: name)
        }
    }

    /// True when a text field / editor is focused, so "/" should type normally.
    private func isTextEditing() -> Bool {
        (NSApp.keyWindow?.firstResponder as? NSText) != nil
    }

    @objc private func screensChanged() {
        if let screen = NSScreen.main { window.fit(to: screen) }
    }
}
