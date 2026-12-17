import AppKit
import SwiftUI

// Support types lifted from the original Big Desktop Calendar `App.swift`
// (the parts the calendar views reference). The desktop-window / menu-bar /
// wallpaper plumbing stays behind — inside Whitespace a calendar lives on the
// board or in a normal window, so the bridge carries neutral defaults.

/// Per-window link between the host and that screen's calendar: the space to
/// leave for the menu bar and Dock, and the right-click handler.
@MainActor
final class WindowBridge: ObservableObject {
    @Published var insets: EdgeInsets
    @Published var wallpaper: CGImage?
    @Published var tint: WallpaperTint?
    @Published var isEditing = false
    var overlayOpen = false   // a card, the drawer, or the sticker kit is open
    var wallpaperURL: URL?
    weak var editor: NSView?
    var rightClick: ((NSEvent, CGPoint) -> Bool)?
    let shiftHover = ShiftHover()
    var gridFrame: CGRect = .zero   // where the year grid is (window coordinates, top-left origin)
    init(insets: EdgeInsets) { self.insets = insets }

    static func insets(for screen: NSScreen) -> EdgeInsets {
        let f = screen.frame, v = screen.visibleFrame
        return EdgeInsets(top: f.maxY - v.maxY, leading: v.minX - f.minX, bottom: v.minY - f.minY, trailing: f.maxX - v.maxX)
    }
}

/// Where the pointer is on the calendar while Shift is held (window coordinates,
/// top-left origin), or nil. Kept apart from the bridge so only the hover bubble
/// redraws as the pointer moves.
@Observable @MainActor
final class ShiftHover {
    var point: CGPoint?
}

/// Lets the first click on an inactive window press the button under it.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Tabs of the original settings window. Whitespace does not host that window,
/// so the enum only keeps the original menu entries compiling; the notification
/// they post (`bigCalendarOpenSettings`) is simply unobserved here.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, look, stickers, calendars, desktop
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .look: "Look"
        case .stickers: "Stickers"
        case .calendars: "Calendars"
        case .desktop: "Desktop & Keys"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .look: "paintpalette"
        case .stickers: "square.on.square"
        case .calendars: "calendar"
        case .desktop: "keyboard"
        }
    }
}
