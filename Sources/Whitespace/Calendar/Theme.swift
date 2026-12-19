import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Highlighter pens: yellow, pink, green, blue, orange, violet.
let tagPalette: [Color] = [
    Color(hex: 0xFFD83D), Color(hex: 0xFF7FA8), Color(hex: 0x7ED67E),
    Color(hex: 0x6CBEFF), Color(hex: 0xFFA94D), Color(hex: 0xB79CFF),
]

/// Quick picks in the color editor (any other color comes from the system color picker).
let tagPresets: [UInt32] = [
    0xFF9A3C, 0xFF5B5B, 0xB565E0, 0xFFE45C, 0xA8E83A,   // the classic five
    0x7EE2B8, 0xFFA07A, 0xC7B3FF, 0x8FD3FF, 0xFF5FA8,   // the expanded pack
    0x6CBEFF, 0x9AA5B1,
]

/// Dark ink used on top of sticker colors, whatever the theme.
let markerInk = Color(hex: 0x1E1C19)

/// Handwriting that reads like a Sharpie.
let sharpieFont = "MarkerFelt-Wide"

extension Color {
    init?(hexString: String) {
        guard let v = UInt32(hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { return nil }
        self.init(hex: v)
    }

    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }

    /// Whether dark text reads better than white on this color.
    var prefersDarkText: Bool {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent > 0.5
    }

    /// Black marker reads on almost every sticker; only really dark ones get white.
    var markerOnTop: Color {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent > 0.28 ? Color(hex: 0x141414) : .white
    }
}

enum ThemeID: String, CaseIterable, Identifiable {
    case bigwall, wallNeutral, wallGray, wallPink, paper, glass, swiss, tinted
    var id: String { rawValue }
    var name: String {
        switch self {
        case .bigwall: L("Big wall calendar")
        case .wallNeutral: L("Big wall · Neutral")
        case .wallGray: L("Big wall · Gray")
        case .wallPink: L("Big wall · Pink")
        case .paper: L("Paper planner")
        case .glass: L("Midnight glass")
        case .swiss: L("Swiss grid")
        case .tinted: L("Wallpaper tinted")
        }
    }
    var dark: Bool { self == .glass || self == .tinted }
}

/// Colors pulled from the wallpaper, for the tinted theme.
struct WallpaperTint {
    let accent: Color
    let shade: Color
}

struct Theme {
    let id: ThemeID
    let paper: Color?        // solid page; nil = blurred wallpaper
    let overlay: Color       // laid over the wallpaper
    let ink: Color
    let inkSoft: Color
    let line: Color
    let cellFill: Color
    let weekendFill: Color
    let weekendInk: Color
    let accent: Color
    let onAccent: Color
    let card: Color
    let field: Color
    let dim: Color           // covers days that don't match a search
    let cellInset: CGFloat   // 0 = ruled grid, >0 = separate tiles
    let cellRadius: CGFloat
    let serif: Bool
    let handwriting: Bool
    let todayFilled: Bool
    let tagOpacity: Double
    var wall: Color? = nil          // set = the calendar is a poster hanging on this color
    var display: String? = nil      // font for the title and month names
    var numberFont: String? = nil   // font for the little day numbers
    var quarterRules = true
    /// Whitespace auto-contrast: when ink is flipped for the backdrop, `dark`
    /// follows the effective palette (also drives `marker`, shadows, colorScheme).
    var contrastDark: Bool? = nil

    var dark: Bool { contrastDark ?? id.dark }
    var poster: Bool { wall != nil }
    /// Handwriting is black dry-erase marker (white on the dark looks).
    var marker: Color { dark ? Color.white.opacity(0.93) : Color(hex: 0x141414) }

    func title(_ size: CGFloat) -> Font {
        if let display { return .custom(display, size: size) }
        return .system(size: size, weight: .heavy, design: serif ? .serif : .default)
    }
    func month(_ size: CGFloat) -> Font {
        if let display { return .custom(display, size: size * 1.3) }
        return label(size, .heavy)
    }
    func number(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        if let numberFont { return .custom(numberFont, size: size * 1.15) }
        return label(size, weight)
    }
    func label(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: serif ? .serif : .default)
    }
    func note(_ size: CGFloat) -> Font {
        handwriting ? .custom(sharpieFont, size: size * 1.05) : .system(size: size, weight: .semibold)
    }

    /// The wall-calendar poster: white paper with one ink color for the grid, title and months, hung on a wall.
    private static func wallEdition(_ id: ThemeID, ink hex: UInt32, line: UInt32, weekend: UInt32, wall: UInt32) -> Theme {
        let ink = Color(hex: hex)
        return Theme(id: id, paper: .white, overlay: .clear,
                     ink: ink, inkSoft: ink.opacity(0.62), line: Color(hex: line, opacity: 0.8),
                     cellFill: .clear, weekendFill: Color(hex: weekend),
                     weekendInk: ink, accent: ink, onAccent: .white,
                     card: .white, field: ink.opacity(0.07), dim: Color.white.opacity(0.8),
                     cellInset: 0, cellRadius: 0, serif: false, handwriting: true, todayFilled: true, tagOpacity: 0.5,
                     wall: Color(hex: wall), display: "Impact", numberFont: "DINCondensed-Bold", quarterRules: false)
    }

    static func resolve(_ id: ThemeID, tint: WallpaperTint?) -> Theme {
        switch id {
        case .bigwall:
            return wallEdition(id, ink: 0x0D6EB5, line: 0x2E86C8, weekend: 0xDCEAF7, wall: 0x2470C2)
        case .wallNeutral:   // the tan edition
            return wallEdition(id, ink: 0x8C6A43, line: 0xB0916A, weekend: 0xF2EADF, wall: 0xC8B497)
        case .wallGray:
            return wallEdition(id, ink: 0x4F5862, line: 0x7D8791, weekend: 0xE9ECEF, wall: 0x69727C)
        case .wallPink:
            return wallEdition(id, ink: 0xD23F7C, line: 0xE87AA6, weekend: 0xFBE4EE, wall: 0xE7709F)
        case .paper:
            let ink = Color(hex: 0x1E1C19)
            return Theme(id: id, paper: Color(hex: 0xF3EEE2), overlay: .clear,
                         ink: ink, inkSoft: ink.opacity(0.5), line: ink.opacity(0.16),
                         cellFill: .clear, weekendFill: Color(hex: 0x8A6A3A, opacity: 0.07),
                         weekendInk: Color(hex: 0xC9352B), accent: Color(hex: 0xD6342A), onAccent: .white,
                         card: Color(hex: 0xFBF8F1), field: ink.opacity(0.05), dim: Color(hex: 0xF3EEE2, opacity: 0.78),
                         cellInset: 0, cellRadius: 0, serif: true, handwriting: true, todayFilled: false, tagOpacity: 0.5)
        case .swiss:
            let ink = Color(hex: 0x111111)
            return Theme(id: id, paper: Color(hex: 0xFAFAF8), overlay: .clear,
                         ink: ink, inkSoft: ink.opacity(0.48), line: ink.opacity(0.2),
                         cellFill: .clear, weekendFill: ink.opacity(0.045),
                         weekendInk: Color(hex: 0xE3261B), accent: Color(hex: 0xE3261B), onAccent: .white,
                         card: .white, field: ink.opacity(0.05), dim: Color(hex: 0xFAFAF8, opacity: 0.8),
                         cellInset: 0, cellRadius: 0, serif: false, handwriting: false, todayFilled: true, tagOpacity: 0.45)
        case .glass:
            return Theme(id: id, paper: nil, overlay: .black.opacity(0.5),
                         ink: .white.opacity(0.94), inkSoft: .white.opacity(0.5), line: .white.opacity(0.07),
                         cellFill: .white.opacity(0.065), weekendFill: .white.opacity(0.03),
                         weekendInk: .white.opacity(0.55), accent: Color(hex: 0xFF5C4D), onAccent: .white,
                         card: Color(hex: 0x232026, opacity: 0.98), field: .white.opacity(0.07), dim: .black.opacity(0.55),
                         cellInset: 1.5, cellRadius: 5, serif: false, handwriting: false, todayFilled: true, tagOpacity: 0.38)
        case .tinted:
            let accent = tint?.accent ?? Color(hex: 0x7FD6C2)
            let shade = tint?.shade ?? Color(hex: 0x10262B)
            return Theme(id: id, paper: nil, overlay: shade.opacity(0.62),
                         ink: .white.opacity(0.94), inkSoft: .white.opacity(0.55), line: .white.opacity(0.08),
                         cellFill: .white.opacity(0.07), weekendFill: .white.opacity(0.03),
                         weekendInk: accent, accent: accent, onAccent: Color(hex: 0x111111),
                         card: shade.opacity(0.98), field: .white.opacity(0.08), dim: .black.opacity(0.55),
                         cellInset: 1.5, cellRadius: 7, serif: false, handwriting: false, todayFilled: true, tagOpacity: 0.4)
        }
    }
}

// MARK: - Whitespace: auto-contrast ink for transparent backgrounds

private func blendedColor(_ a: Color, _ b: Color, _ t: CGFloat) -> Color {
    guard let x = NSColor(a).usingColorSpace(.sRGB), let y = NSColor(b).usingColorSpace(.sRGB),
          let m = x.blended(withFraction: t, of: y) else { return a }
    return Color(nsColor: m)
}

extension Theme {
    /// Auto-contrast: return a copy whose ink palette suits a backdrop that
    /// needs light ink (`light == true`, i.e. a dark theme) or dark ink
    /// (`false`, a light theme). Unchanged when the theme already has that
    /// polarity, so opaque themes behave exactly as before.
    func forcingLightInk(_ light: Bool) -> Theme {
        if dark == light && contrastDark == nil { return self }
        if dark == light && contrastDark == light { return self }
        if light {
            let ink = Color.white.opacity(0.94)
            let soft = Color.white.opacity(0.58)
            let acc = blendedColor(accent, .white, 0.38)
            return Theme(id: id, paper: paper, overlay: overlay,
                         ink: ink, inkSoft: soft, line: Color.white.opacity(0.17),
                         cellFill: .clear, weekendFill: Color.white.opacity(0.06), weekendInk: soft,
                         accent: acc, onAccent: .white,
                         card: Color(hex: 0x232026), field: Color.white.opacity(0.07),
                         dim: Color.black.opacity(0.55),
                         cellInset: cellInset, cellRadius: cellRadius, serif: serif, handwriting: handwriting,
                         todayFilled: todayFilled, tagOpacity: tagOpacity,
                         wall: wall, display: display, numberFont: numberFont, quarterRules: quarterRules,
                         contrastDark: true)
        } else {
            let ink = Color(hex: 0x17181B)
            let acc = blendedColor(accent, Color(hex: 0x101010), 0.32)
            return Theme(id: id, paper: paper, overlay: overlay,
                         ink: ink, inkSoft: ink.opacity(0.64), line: ink.opacity(0.16),
                         cellFill: .clear, weekendFill: ink.opacity(0.045), weekendInk: ink.opacity(0.58),
                         accent: acc, onAccent: .white,
                         card: Color(hex: 0xFBF8F1), field: ink.opacity(0.06),
                         dim: Color.white.opacity(0.78),
                         cellInset: cellInset, cellRadius: cellRadius, serif: serif, handwriting: handwriting,
                         todayFilled: todayFilled, tagOpacity: tagOpacity,
                         wall: wall, display: display, numberFont: numberFont, quarterRules: quarterRules,
                         contrastDark: false)
        }
    }
}
