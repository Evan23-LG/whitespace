import Foundation
import Carbon.HIToolbox

/// User-configurable preferences, persisted in `UserDefaults`. Exposed in the
/// menu-bar menu so the board appearance can be flipped without a rebuild.
/// Caseless enum (no stored state) — every value reads/writes UserDefaults.
enum Settings {
    private static var defaults: UserDefaults { .standard }

    private enum Key {
        static let idleOpacity = "idleBoardOpacity"
        static let editOpacity = "editBoardOpacity"
        static let keepIcons = "keepDesktopIcons"
        static let linkColor = "linkColor"
        static let linkStyle = "linkStyle"
        static let stayOnWallpaper = "stayOnWallpaper"
        static let editKeyCode = "editKeyCode", editMods = "editMods"
        static let paletteKeyCode = "paletteKeyCode", paletteMods = "paletteMods"
        static let saveKeyCode = "saveKeyCode", saveMods = "saveMods"
        static let newBoardKeyCode = "newBoardKeyCode", newBoardMods = "newBoardMods"
        static let sidebarPinned = "sidebarPinned"
        static let boardSortMode = "boardSortMode"
        static let boardPattern = "boardPattern"
        static let askedLaunchAtLogin = "askedLaunchAtLogin"
        static let askedAutoUpdates = "askedAutoUpdates"
        static let vaultExportFolder = "vaultExportFolder"
        static let mcpEnabled = "mcpEnabled"
        static let currentStyle = "currentStyle"
        static let welcomeSeeded = "welcomeSeeded"
        static let hasLaunchedBefore = "hasLaunchedBefore"
        static let customColors = "customPaletteColors"
        static let customGradients = "customPaletteGradients"
        static let aiProvider = "aiProvider"
        static let aiModel = "aiModel"
        static let aiBaseURL = "aiBaseURL"
        static let aiCustomProtocol = "aiCustomProtocol"
    }

    /// User-defined palette colors (hex strings), appended to the inspector's
    /// built-in swatch rows and listed by the MCP `palette` tool.
    static var customColors: [String] {
        get { defaults.stringArray(forKey: Key.customColors) ?? [] }
        set { defaults.set(newValue, forKey: Key.customColors) }
    }
    /// User-defined gradients, encoded "fromHex>toHex@angleDegrees"
    /// (e.g. "#a5d8ff>#d0bfff@90").
    static var customGradients: [String] {
        get { defaults.stringArray(forKey: Key.customGradients) ?? [] }
        set { defaults.set(newValue, forKey: Key.customGradients) }
    }

    // BYOK AI chat. The API key itself lives in the Keychain (KeychainStore),
    // keyed by provider — only non-secret config is stored here.
    /// "anthropic" | "openai" | "ollama" | "custom"
    static var aiProvider: String {
        get { defaults.string(forKey: Key.aiProvider) ?? "anthropic" }
        set { defaults.set(newValue, forKey: Key.aiProvider) }
    }
    /// Model id for the chosen provider (free text; per-provider default if empty).
    static var aiModel: String {
        get { defaults.string(forKey: Key.aiModel) ?? "" }
        set { defaults.set(newValue, forKey: Key.aiModel) }
    }
    /// Base URL override — used by the "custom" provider (and editable for ollama).
    static var aiBaseURL: String {
        get { defaults.string(forKey: Key.aiBaseURL) ?? "" }
        set { defaults.set(newValue, forKey: Key.aiBaseURL) }
    }
    /// Wire protocol for the "custom" provider: "anthropic" | "openai".
    static var aiCustomProtocol: String {
        get { defaults.string(forKey: Key.aiCustomProtocol) ?? "openai" }
        set { defaults.set(newValue, forKey: Key.aiCustomProtocol) }
    }

    /// Whether the first-run welcome board has been seeded (once, ever).
    static var welcomeSeeded: Bool {
        get { defaults.bool(forKey: Key.welcomeSeeded) }
        set { defaults.set(newValue, forKey: Key.welcomeSeeded) }
    }

    /// True after the first session. The first launch runs as a REGULAR app
    /// (Dock icon) so launching visibly does something; afterwards Whitespace
    /// is the usual Dock-less menu-bar app.
    static var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: Key.hasLaunchedBefore) }
        set { defaults.set(newValue, forKey: Key.hasLaunchedBefore) }
    }

    /// Last-used drawing style (stroke, sloppiness, pen pressure, …), restored
    /// at launch so your setup is the default — nil until first saved.
    static var savedStyle: CurrentStyle? {
        get {
            defaults.data(forKey: Key.currentStyle)
                .flatMap { try? JSONDecoder().decode(CurrentStyle.self, from: $0) }
        }
        set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.currentStyle)
        }
    }

    /// Whether the first-run "open at login?" prompt has been shown (so it only
    /// appears once). The actual on/off state lives in `LoginItem` / the system.
    static var askedLaunchAtLogin: Bool {
        get { defaults.bool(forKey: Key.askedLaunchAtLogin) }
        set { defaults.set(newValue, forKey: Key.askedLaunchAtLogin) }
    }

    /// Whether the first-run "enable auto-updates?" prompt has been shown.
    /// The actual on/off state lives in Sparkle's own defaults.
    static var askedAutoUpdates: Bool {
        get { defaults.bool(forKey: Key.askedAutoUpdates) }
        set { defaults.set(newValue, forKey: Key.askedAutoUpdates) }
    }

    /// Board-browser rail sort: "manual" (drag order) | "name" | "recent".
    static var boardSortMode: String {
        get { defaults.string(forKey: Key.boardSortMode) ?? "manual" }
        set { defaults.set(newValue, forKey: Key.boardSortMode) }
    }

    /// Folder where "Save to Vault" writes exports (PNG + .excalidraw source).
    /// Empty until the user picks it on first use; then reused silently.
    static var vaultExportFolder: String {
        get { defaults.string(forKey: Key.vaultExportFolder) ?? "" }
        set { defaults.set(newValue, forKey: Key.vaultExportFolder) }
    }

    /// Whether the local MCP server (external models operate the board) is on.
    static var mcpEnabled: Bool {
        get { defaults.bool(forKey: Key.mcpEnabled) }
        set { defaults.set(newValue, forKey: Key.mcpEnabled) }
    }

    /// Whiteboard background pattern shown while editing: "dots", "grid", or
    /// "none". Drawn under the elements and pans/zooms with the canvas.
    static var boardPattern: String {
        get { defaults.string(forKey: Key.boardPattern) ?? "dots" }
        set { defaults.set(newValue, forKey: Key.boardPattern) }
    }

    /// When pinned, the right sidebar auto-opens on entering edit mode and stays
    /// put; unpinned, it only appears when toggled and hides with the chrome.
    static var sidebarPinned: Bool {
        get { defaults.bool(forKey: Key.sidebarPinned) }
        set { defaults.set(newValue, forKey: Key.sidebarPinned) }
    }

    // Global hotkeys (Carbon keyCode + modifier mask). Defaults: ⌥⌘W / ⌥⌘Q.
    static var editKeyCode: UInt32 {
        get { defaults.object(forKey: Key.editKeyCode) == nil ? UInt32(kVK_ANSI_W) : UInt32(defaults.integer(forKey: Key.editKeyCode)) }
        set { defaults.set(Int(newValue), forKey: Key.editKeyCode) }
    }
    static var editMods: UInt32 {
        get { defaults.object(forKey: Key.editMods) == nil ? UInt32(cmdKey | optionKey) : UInt32(defaults.integer(forKey: Key.editMods)) }
        set { defaults.set(Int(newValue), forKey: Key.editMods) }
    }
    static var paletteKeyCode: UInt32 {
        get { defaults.object(forKey: Key.paletteKeyCode) == nil ? UInt32(kVK_ANSI_Q) : UInt32(defaults.integer(forKey: Key.paletteKeyCode)) }
        set { defaults.set(Int(newValue), forKey: Key.paletteKeyCode) }
    }
    static var paletteMods: UInt32 {
        get { defaults.object(forKey: Key.paletteMods) == nil ? UInt32(cmdKey | optionKey) : UInt32(defaults.integer(forKey: Key.paletteMods)) }
        set { defaults.set(Int(newValue), forKey: Key.paletteMods) }
    }

    // In-app (edit-mode) shortcuts, rebindable in Configure Hotkeys. Defaults:
    // ⌘S save now, ⌘T new board. These are NOT global — they only fire while
    // the canvas has focus, so they never hijack other apps' ⌘S/⌘T.
    static var saveKeyCode: UInt32 {
        get { defaults.object(forKey: Key.saveKeyCode) == nil ? UInt32(kVK_ANSI_S) : UInt32(defaults.integer(forKey: Key.saveKeyCode)) }
        set { defaults.set(Int(newValue), forKey: Key.saveKeyCode) }
    }
    static var saveMods: UInt32 {
        get { defaults.object(forKey: Key.saveMods) == nil ? UInt32(cmdKey) : UInt32(defaults.integer(forKey: Key.saveMods)) }
        set { defaults.set(Int(newValue), forKey: Key.saveMods) }
    }
    static var newBoardKeyCode: UInt32 {
        get { defaults.object(forKey: Key.newBoardKeyCode) == nil ? UInt32(kVK_ANSI_T) : UInt32(defaults.integer(forKey: Key.newBoardKeyCode)) }
        set { defaults.set(Int(newValue), forKey: Key.newBoardKeyCode) }
    }
    static var newBoardMods: UInt32 {
        get { defaults.object(forKey: Key.newBoardMods) == nil ? UInt32(cmdKey) : UInt32(defaults.integer(forKey: Key.newBoardMods)) }
        set { defaults.set(Int(newValue), forKey: Key.newBoardMods) }
    }

    /// Color used to render linked file/folder nodes (just "– name" text).
    static var linkColor: String {
        get { defaults.string(forKey: Key.linkColor) ?? "#6965db" }
        set { defaults.set(newValue, forKey: Key.linkColor) }
    }

    /// How file/folder link nodes render: "preview" (QuickLook card),
    /// "icon" (icon + name), or "text" (colored, underlined name only).
    static var linkStyle: String {
        get { defaults.string(forKey: Key.linkStyle) ?? "preview" }
        set { defaults.set(newValue, forKey: Key.linkStyle) }
    }

    /// When true, the board never rises above the Finder desktop-icon layer, so
    /// your folders stay visible. Tradeoff: while editing below the icon layer,
    /// clicks on empty desktop go to Finder, so drawing is limited — best used
    /// as a "view my notes among my icons" mode.
    static var keepDesktopIcons: Bool {
        get { defaults.bool(forKey: Key.keepIcons) }
        set { defaults.set(newValue, forKey: Key.keepIcons) }
    }

    /// When true (default), leaving Edit Mode (⌥⌘W) keeps your drawings visible on
    /// the wallpaper. When false, ⌥⌘W hides the whole canvas — back to a clean
    /// desktop — and ⌥⌘W brings it all back.
    static var stayOnWallpaper: Bool {
        get { defaults.object(forKey: Key.stayOnWallpaper) == nil ? true : defaults.bool(forKey: Key.stayOnWallpaper) }
        set { defaults.set(newValue, forKey: Key.stayOnWallpaper) }
    }

    // NOTE: read with `double(forKey:)` — `object(forKey:) as? CGFloat` fails to
    // cast the stored NSNumber, so it always returned the default (the bug where
    // the gear's "When idle" setting never seemed to change).

    /// Backdrop opacity when not editing. 0 = drawings float on the wallpaper.
    static var idleBoardOpacity: CGFloat {
        get { defaults.object(forKey: Key.idleOpacity) == nil ? 0.0 : CGFloat(defaults.double(forKey: Key.idleOpacity)) }
        set { defaults.set(Double(newValue), forKey: Key.idleOpacity) }
    }

    /// Backdrop opacity while editing. A light wash so it reads as a canvas.
    static var editBoardOpacity: CGFloat {
        get { defaults.object(forKey: Key.editOpacity) == nil ? 0.85 : CGFloat(defaults.double(forKey: Key.editOpacity)) }
        set { defaults.set(Double(newValue), forKey: Key.editOpacity) }
    }
}
