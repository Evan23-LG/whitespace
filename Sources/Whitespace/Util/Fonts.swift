import AppKit

/// Hand-drawn text font. The real Excalifont (OFL, converted from Excalidraw's
/// woff2) ships in Resources and is registered at launch, so text metrics match
/// Excalidraw exactly; macOS hand-style faces remain as fallbacks.
enum Fonts {
    private static let candidates = ["Excalifont", "Bradley Hand", "Chalkboard SE", "Noteworthy"]

    static let xiaolaiDownload = URL(string: "https://github.com/lxgw/kose-font/releases/download/v3.126/Xiaolai-Regular.ttf")!
    static var hasXiaolai: Bool { NSFont(name: "Xiaolai", size: 12) != nil }

    static func registerBundled() {
        for name in ["Excalifont", "Xiaolai-Regular"] {
            if let url = fontURL(name) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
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
        let name: String
        let psName: String  // PostScript/family name to load
    }

    /// Bundled and system fonts. Preserve existing family IDs in saved boards.
    static let options: [Option] = [
        .init(id: 1, name: "Hand-drawn", psName: "Excalifont"),
        .init(id: 1001, name: "Xiaolai", psName: "Xiaolai"),
        .init(id: 9, name: "Chalkboard", psName: "Chalkboard SE"),
        .init(id: 7, name: "Noteworthy", psName: "Noteworthy"),
        .init(id: 6, name: "Marker Felt", psName: "Marker Felt"),
        .init(id: 2, name: "Helvetica", psName: "Helvetica Neue"),
        .init(id: 10, name: "Avenir Next", psName: "Avenir Next"),
        .init(id: 11, name: "Georgia", psName: "Georgia"),
        .init(id: 5, name: "Futura", psName: "Futura"),
        .init(id: 8, name: "Snell Roundhand", psName: "SnellRoundhand"),
        .init(id: 3, name: "Menlo (code)", psName: "Menlo"),
    ]

    static func option(_ id: Int) -> Option { options.first { $0.id == id } ?? options[0] }

    static func font(family: Int, size: CGFloat) -> NSFont {
        if family == 1 { return handDrawn(size: size) }
        return NSFont(name: option(family).psName, size: size) ?? handDrawn(size: size)
    }

    /// SVG font-family stack for export.
    static func cssFamily(_ family: Int) -> String {
        family == 1 ? "Excalifont, Xiaolai, sans-serif" : "\(option(family).psName), sans-serif"
    }

    private static func fontURL(_ name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: "ttf") { return url }
        // A packaged Lite app must never register fonts from its working directory.
        guard Bundle.main.bundleURL.pathExtension != "app" else { return nil }
        let file = "Resources/\(name).ttf"
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        return [URL(fileURLWithPath: file), exe.appendingPathComponent("../../" + file).standardizedFileURL]
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static let embeddedFontFaceCSS = embed("Excalifont", file: "Excalifont")

    static func embed(_ family: String, file: String) -> String {
        guard let url = fontURL(file), let data = try? Data(contentsOf: url) else { return "" }
        return "@font-face{font-family:\"\(family)\";font-style:normal;font-weight:400;"
            + "src:url(data:font/ttf;base64,\(data.base64EncodedString())) format(\"truetype\");}"
    }
}
