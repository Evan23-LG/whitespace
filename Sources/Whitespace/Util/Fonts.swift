import AppKit

/// Hand-drawn text font. The real Excalifont (OFL, converted from Excalidraw's
/// woff2) ships in Resources and is registered at launch, so text metrics match
/// Excalidraw exactly; macOS hand-style faces remain as fallbacks.
enum Fonts {
    private static let candidates = ["Excalifont", "Bradley Hand", "Chalkboard SE", "Noteworthy"]

    static let xiaolaiDownload = URL(string: "https://github.com/lxgw/kose-font/releases/download/v3.126/Xiaolai-Regular.ttf")!
    static var hasXiaolai: Bool { NSFont(name: "Xiaolai", size: 12) != nil }

    /// Register the bundled Excalifont with Core Text (process scope). Looks in
    /// the app bundle first, then repo-relative paths so dev-harness CLI runs
    /// (`--render-stencils` etc.) get the same metrics.
    static func registerBundled() {
        guard NSFont(name: "Excalifont", size: 12) == nil else { return }   // already available
        var urls: [URL] = []
        if let u = Bundle.main.url(forResource: "Excalifont", withExtension: "ttf") { urls.append(u) }
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        urls.append(exe.appendingPathComponent("../../Resources/Excalifont.ttf").standardizedFileURL)
        urls.append(URL(fileURLWithPath: "Resources/Excalifont.ttf"))
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) { return }
        }
    }

    static func handDrawn(size: CGFloat) -> NSFont {
        for name in candidates {
            if let font = NSFont(name: name, size: size) {
                guard let xiaolai = NSFont(name: "Xiaolai", size: size) else { return font }
                let descriptor = font.fontDescriptor.addingAttributes([.cascadeList: [xiaolai.fontDescriptor]])
                return NSFont(descriptor: descriptor, size: size) ?? font
            }
        }
        return NSFont.systemFont(ofSize: size)
    }

    /// A selectable font, shown by name in its own typeface in the picker.
    struct Option: Identifiable {
        let id: Int
        let nameKey: String
        var name: String { L(nameKey) }
        let psName: String  // PostScript/family name to load
    }

    /// Bundled and system fonts. Preserve existing family IDs in saved boards.
    static var options: [Option] { allOptions.filter { $0.psName != "Xiaolai" || hasXiaolai } }
    private static let allOptions: [Option] = [
        .init(id: 1, nameKey: "Hand-drawn", psName: "Excalifont"),
        .init(id: 1001, nameKey: "Xiaolai", psName: "Xiaolai"),
        .init(id: 9, nameKey: "Chalkboard", psName: "Chalkboard SE"),
        .init(id: 7, nameKey: "Noteworthy", psName: "Noteworthy"),
        .init(id: 6, nameKey: "Marker Felt", psName: "Marker Felt"),
        .init(id: 2, nameKey: "Helvetica", psName: "Helvetica Neue"),
        .init(id: 10, nameKey: "Avenir Next", psName: "Avenir Next"),
        .init(id: 11, nameKey: "Georgia", psName: "Georgia"),
        .init(id: 5, nameKey: "Futura", psName: "Futura"),
        .init(id: 8, nameKey: "Snell Roundhand", psName: "SnellRoundhand"),
        .init(id: 3, nameKey: "Menlo (code)", psName: "Menlo"),
    ]

    static func option(_ id: Int) -> Option { allOptions.first { $0.id == id } ?? allOptions[0] }

    static func font(family: Int, size: CGFloat) -> NSFont {
        if family == 1 { return handDrawn(size: size) }
        return NSFont(name: option(family).psName, size: size) ?? handDrawn(size: size)
    }

    /// SVG font-family stack for export.
    static func cssFamily(_ family: Int) -> String {
        family == 1 ? "Excalifont, Xiaolai, sans-serif" : "\(option(family).psName), sans-serif"
    }

    /// Locate the bundled Excalifont TTF (app bundle first, then dev-harness
    /// repo-relative paths — same search as `registerBundled`).
    private static func excalifontURL() -> URL? {
        var urls: [URL] = []
        if let u = Bundle.main.url(forResource: "Excalifont", withExtension: "ttf") { urls.append(u) }
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        urls.append(exe.appendingPathComponent("../../Resources/Excalifont.ttf").standardizedFileURL)
        urls.append(URL(fileURLWithPath: "Resources/Excalifont.ttf"))
        return urls.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// An `@font-face` rule with Excalifont base64-embedded, so exported SVG/HTML
    /// renders the hand-drawn font anywhere — the font isn't installed system-wide,
    /// only bundled in the app. Every other export font is a macOS system face,
    /// so only this one needs embedding. Empty string if the TTF can't be found.
    /// Computed once (the font never changes at runtime) so repeated exports
    /// don't re-read ~100 KB from disk on the main thread.
    static let embeddedFontFaceCSS: String = {
        guard let url = excalifontURL(), let data = try? Data(contentsOf: url) else { return "" }
        let b64 = data.base64EncodedString()
        return "@font-face{font-family:\"Excalifont\";font-style:normal;font-weight:400;"
            + "src:url(data:font/ttf;base64,\(b64)) format(\"truetype\");}"
    }()
}
