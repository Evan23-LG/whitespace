import CoreGraphics
import Foundation

/// The first-run welcome board: onboarding drawn in the app's own medium.
/// A handful of hand-drawn elements seeded onto the very first board — the
/// user deletes them like any other drawing. No modals, no tour.
enum WelcomeBoard {
    /// Elements laid out around `center` (the visible view center at seed time).
    static func elements(center: CGPoint) -> [Element] {
        var els: [Element] = []
        let ox = center.x - 720, oy = center.y - 420   // design frame: 1440×840
        func at(_ x: Double, _ y: Double) -> (Double, Double) { (ox + x, oy + y) }

        func text(_ s: String, _ x: Double, _ y: Double, size: Double = 20,
                  color: String = "#1e1e1e", width: Double = 600) {
            let (px, py) = at(x, y)
            var e = Element(type: "text", x: px, y: py, width: width,
                            height: size * 1.25 * Double(s.components(separatedBy: "\n").count))
            e.text = s; e.fontSize = size; e.fontFamily = 1; e.strokeColor = color
            els.append(e)
        }

        func arrow(_ pts: [[Double]], _ x: Double, _ y: Double, color: String = "#6965db") {
            let (px, py) = at(x, y)
            var e = Element(type: "arrow", x: px, y: py, width: 0, height: 0,
                            strokeColor: color, strokeWidth: 2.5)
            e.points = pts
            e.roundness = Element.Roundness(type: 2)
            e.endArrowhead = "arrow"
            els.append(e)
        }

        // ── Headline ────────────────────────────────────────────────────
        text(L("Welcome to Whitespace"), 430, 150, size: 46)
        text(L("Your desktop is the whiteboard now."), 460, 225, size: 22, color: "#868e96")

        // Up toward the floating toolbar.
        arrow([[0, 0], [-14, -56], [6, -108]], 730, 128)
        text(L("your tools"), 750, 55, size: 16, color: "#6965db")

        // Up-right toward the menu-bar scribble.
        arrow([[0, 0], [110, -48], [214, -92]], 1020, 132)
        text(L("Whitespace lives in the menu bar\n(the scribble icon)"), 950, 160, size: 16, color: "#6965db", width: 320)
        text(L("Want an AI model to draw here? That menu →\nAI Model Connection (MCP) sets it up."), 950, 225, size: 16, color: "#6965db", width: 340)

        // ── Hotkey sticky note ──────────────────────────────────────────
        let (cx, cy) = at(455, 315)
        var card = Element(type: "rectangle", x: cx, y: cy, width: 470, height: 205,
                           strokeColor: "#e9b949", backgroundColor: "#fff9db",
                           fillStyle: .solid, strokeWidth: 1.5)
        card.roundness = Element.Roundness(type: 3)
        els.append(card)
        text(L("The three keys that matter"), 480, 335, size: 17, color: "#a07d1c")
        text(L("⌥⌘W   show / hide the whiteboard\n⌥⌘Q   hide the tool panels\n  ?      every shortcut"), 480, 375, size: 20, width: 430)

        // ── The medium, demonstrated ────────────────────────────────────
        els.append(Element(type: "rectangle", x: ox + 480, y: oy + 580, width: 110, height: 72,
                           backgroundColor: "#a5d8ff", fillStyle: .hachure))
        els.append(Element(type: "ellipse", x: ox + 625, y: oy + 580, width: 105, height: 72,
                           backgroundColor: "#b2f2bb", fillStyle: .hachure))
        els.append(Element(type: "diamond", x: ox + 765, y: oy + 576, width: 110, height: 80,
                           backgroundColor: "#d0bfff", fillStyle: .hachure))
        var squiggle = Element(type: "freedraw", x: ox + 915, y: oy + 600, strokeColor: "#e8590c")
        squiggle.points = (0..<36).map { i in
            let t = Double(i) / 5.5
            return [t * 16, sin(t * 1.8) * 22 + 22]
        }
        squiggle.simulatePressure = true
        els.append(squiggle)
        text(L("rough shapes, a real pen — paste data for charts, ⌘E to export"), 480, 690, size: 16, color: "#868e96", width: 640)
        text(L("Make the board yours: menu bar scribble → Board Appearance —\nsolid white, translucent, or clear, plus dots / grid backgrounds."), 480, 725, size: 16, color: "#868e96", width: 640)

        // ── Sign-off ────────────────────────────────────────────────────
        text(L("This note is just drawings. Select it and press ⌫ when you're ready."), 460, 790, size: 17, color: "#868e96", width: 640)

        return els
    }
}
