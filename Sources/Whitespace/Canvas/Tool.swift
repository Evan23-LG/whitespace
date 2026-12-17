import Foundation

enum Tool: String, CaseIterable {
    case hand, select, rectangle, ellipse, diamond, arrow, line, freedraw, text, eraser
    case frame, lasso, laser

    /// Tools shown in the main toolbar row (the rest live in the "more" menu).
    static let primary: [Tool] = [.hand, .select, .rectangle, .ellipse, .diamond,
                                  .arrow, .line, .freedraw, .text, .eraser]

    var creates: Bool { [.rectangle, .ellipse, .diamond, .arrow, .line, .freedraw, .text, .frame].contains(self) }

    /// Keyboard shortcut (Excalidraw-style single keys).
    var key: Character {
        switch self {
        case .hand: return "h"
        case .select: return "v"
        case .rectangle: return "r"
        case .ellipse: return "o"
        case .diamond: return "d"
        case .arrow: return "a"
        case .line: return "l"
        case .freedraw: return "p"
        case .text: return "t"
        case .eraser: return "e"
        case .frame: return "f"
        case .lasso: return "q"
        case .laser: return "k"
        }
    }

    var symbol: String {
        switch self {
        case .hand: return "hand.raised"
        case .select: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .diamond: return "diamond"
        case .arrow: return "arrow.right"
        case .line: return "line.diagonal"
        case .freedraw: return "pencil"
        case .text: return "textformat"
        case .eraser: return "eraser"
        case .frame: return "grid"
        case .lasso: return "lasso"
        case .laser: return "wand.and.rays"
        }
    }

    var label: String {
        switch self {
        case .frame: return L("Frame")
        case .lasso: return L("Lasso selection")
        case .laser: return L("Laser pointer")
        default: return rawValue.capitalized
        }
    }
}

/// The active drawing style applied to newly created elements (the inspector
/// edits this and the current selection). Codable so the last-used style
/// persists across launches — set the pen up once and it's the default.
struct CurrentStyle: Codable, Equatable {
    var strokeColor = "#1e1e1e"
    var backgroundColor = "transparent"
    /// Gradient fill: second stop (nil = solid) + direction in degrees.
    /// Optionals so styles saved by older builds still decode.
    var backgroundGradient: String?
    var gradientAngle: Double?
    var fillStyle: FillStyle = .hachure
    var strokeWidth: Double = 2
    var strokeStyle: StrokeStyle = .solid
    var roughness: Double = 1
    var opacity: Double = 100
    var fontSize: Double = 20
    var fontFamily: Int = 1             // 1 hand-drawn, 2 normal, 3 code, 5 fancy
    var rounded: Bool = true            // edges: rounded vs sharp
    var elbowArrow: Bool = false        // arrow type: elbow vs straight
    var startArrowhead: String = "none"
    var endArrowhead: String = "arrow"
    var pressureSensitive: Bool = true  // pen: width varies with speed vs. uniform
}
