import SwiftUI
import UniformTypeIdentifiers

/// Excalidraw-style left inspector: a header carrying the board tabs + gear menu,
/// then the style inspector. Edits `CanvasController.style` and pushes changes
/// onto the current selection. The tools row lives separately in `TopToolbarView`.
struct InspectorView: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var controller: CanvasController
    @AppStorage("editBoardOpacity") private var editBoardOpacity = 0.85
    @AppStorage("linkColor") private var linkColor = "#6965db"
    @AppStorage("linkStyle") private var linkStyle = "preview"
    @AppStorage("stayOnWallpaper") private var stayOnWallpaper = true
    @State private var editingTab: Int?
    @State private var renameText = ""
    @State private var showStrokePicker = false
    @State private var showBgPicker = false
    @FocusState private var renameFocused: Bool

    private let strokeSwatches = ["#1e1e1e", "#e03131", "#2f9e44", "#1971c2", "#f08c00", "#6965db"]
    private let bgSwatchesBuiltIn = ["transparent", "#ffc9c9", "#b2f2bb", "#a5d8ff", "#ffec99", "#d0bfff"]
    /// Built-in fills plus any user-defined palette colors (Settings/MCP `palette` tool).
    private var bgSwatches: [String] { bgSwatchesBuiltIn + Settings.customColors }
    private let shortcutHints: [(key: String, label: String)] = [
        ("V", "Select"), ("R", "Rect"), ("O", "Oval"), ("A", "Arrow"),
        ("T", "Text"), ("P", "Draw"), ("⌘Z", "Undo"), ("⌫", "Delete"),
        ("Space", "Pan"), ("/", "Link")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                tabBar
                gearMenu
            }
            Divider()
            inspector
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .frame(width: 244)
        .liquidGlassPanel(cornerRadius: 20)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(controller.tabs.enumerated()), id: \.offset) { i, name in
                    if editingTab == i {
                        TextField(L("Name"), text: $renameText, onCommit: { commitRename(i) })
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                            .frame(width: 96)
                            .focused($renameFocused)
                            .onAppear {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { renameFocused = true }
                            }
                            .onExitCommand { editingTab = nil }
                    } else {
                        let active = i == controller.currentTab
                        HStack(spacing: 5) {
                            Text(name)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .lineLimit(1)
                            if active {
                                Button { renameText = name; editingTab = i } label: {
                                    Image(systemName: "pencil").font(.system(size: 9))
                                }
                                .buttonStyle(.plain)
                                .help(L("Rename board"))
                                if controller.tabs.count > 1 {
                                    Button { controller.closeTab?(i) } label: {
                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                    .help(L("Delete board"))
                                }
                            }
                        }
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(active ? Color(hex: 0x6965db) : Color.white.opacity(0.14))
                        .foregroundStyle(active ? .white : .primary)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                        // Single tap only — no double-tap gesture competing, so
                        // switching is instant. Rename via right-click.
                        .onTapGesture { controller.selectTab?(i) }
                        .onDrag { NSItemProvider(object: String(i) as NSString) }
                        .onDrop(of: [.text], isTargeted: nil) { providers in
                            providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
                                if let s = obj as? String, let from = Int(s) {
                                    DispatchQueue.main.async { controller.moveTab?(from, i) }
                                }
                            }
                            return true
                        }
                        .contextMenu {
                            Button(L("Rename")) { renameText = name; editingTab = i }
                            Button(L("Export as PNG…")) { controller.exportTab?(i, "png") }
                            Button(L("Export as SVG…")) { controller.exportTab?(i, "svg") }
                            Button(L("Export as HTML…")) { controller.exportTab?(i, "html") }
                            Button(L("Export as Notebook…")) { controller.exportTab?(i, "ipynb") }
                            Button(L("Export as Excalidraw…")) { controller.exportTab?(i, "excalidraw") }
                            if controller.tabs.count > 1 {
                                Button(L("Delete"), role: .destructive) { controller.closeTab?(i) }
                            }
                        }
                    }
                }
                Button { controller.addTab?() } label: {
                    Image(systemName: "plus").frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L("New board"))
            }
            .padding(.vertical, 1)
        }
        .frame(height: 26)
    }

    // Read the live AppStorage binding for checkmarks, including changes from
    // the status menu. The controller also applies each choice to the canvas.
    private func setting<T>(_ value: Binding<T>, apply: @escaping (T) -> Void) -> Binding<T> {
        Binding(get: { value.wrappedValue }, set: { newValue in
            value.wrappedValue = newValue
            apply(newValue)
        })
    }

    private var gearMenu: some View {
        Menu {
            Picker(L("White Board Transparency Settings"), selection: setting($editBoardOpacity) { controller.setEditOpacity?(CGFloat($0)) }) {
                Text(L("Light wash")).tag(0.85)
                Text(L("Solid white")).tag(1.0)
                Text(L("Transparent")).tag(0.0)
            }
            Picker(L("Link color"), selection: setting($linkColor) { controller.setLinkColorAction?($0) }) {
                Text(L("Purple")).tag("#6965db")
                Text(L("Blue")).tag("#1971c2")
                Text(L("Green")).tag("#2f9e44")
                Text(L("Red")).tag("#e03131")
                Text(L("Orange")).tag("#f08c00")
                Text(L("Gray")).tag("#868e96")
                Text(L("Black")).tag("#1e1e1e")
            }
            Picker(L("File links"), selection: setting($linkStyle) { controller.setLinkStyleAction?($0) }) {
                Text(L("Preview")).tag("preview")
                Text(L("Icon + name")).tag("icon")
                Text(L("Colored text")).tag("text")
            }
            Picker(L("When hidden (⌥⌘W)"), selection: setting($stayOnWallpaper) { controller.setStayOnWallpaperAction?($0) }) {
                Text(L("Stay on wallpaper")).tag(true)
                Text(L("Hide everything")).tag(false)
            }
            Divider()
            Button(L("Keyboard Shortcuts…")) { controller.openShortcutsAction?() }
            Button(L("Configure Hotkeys…")) { controller.configureHotkeysAction?() }
            Divider()
            Button(L("Export as Notebook (.ipynb)…")) { controller.exportNotebookAction?() }
            Button(L("Open Notebook (.ipynb)…")) { controller.openNotebookAction?() }
            Divider()
            Picker(L("Language"), selection: $localization.language) {
                ForEach(AppLanguage.allCases) { language in
                    Text(language.name).tag(language)
                }
            }
        } label: {
            Image(systemName: "gearshape").frame(width: 22, height: 22)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("Settings"))
    }

    /// Element type the inspector should reflect: the selection, else the tool.
    private var contextType: String { controller.selectionType ?? controller.tool.rawValue }
    private var showsFill: Bool { ["rectangle", "diamond", "ellipse", "line"].contains(contextType) }
    private var isArrow: Bool { contextType == "arrow" }
    private var isText: Bool { contextType == "text" }
    private var isPen: Bool { contextType == "freedraw" }
    /// Text and file/link/folder nodes both carry an editable label font.
    private var isTextual: Bool { contextType == "text" || contextType == "file" }
    private var isStrokable: Bool { contextType != "text" && contextType != "file" }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                section(L("Stroke")) {
                    HStack(spacing: 6) {
                        swatchRow(strokeSwatches, selected: controller.style.strokeColor) {
                            controller.style.strokeColor = $0; apply()
                        }
                        colorWheelButton(.stroke, show: $showStrokePicker)
                    }
                }
                if showsFill {
                    section(L("Background")) {
                        HStack(spacing: 6) {
                            swatchRow(bgSwatches, selected: controller.style.backgroundColor) {
                                controller.style.backgroundColor = $0
                                controller.style.backgroundGradient = nil   // solid swatch clears gradient
                                apply()
                            }
                            colorWheelButton(.background, show: $showBgPicker)
                        }
                    }
                    section(L("Fill")) {
                        Picker("", selection: Binding<FillStyle>(
                            get: { controller.style.fillStyle },
                            set: { controller.style.fillStyle = $0; apply() })) {
                            ForEach(FillStyle.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
                        }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Group {
                if isStrokable {
                    section(L("Stroke width")) {
                        Slider(value: Binding(
                            get: { controller.style.strokeWidth },
                            set: { controller.style.strokeWidth = $0; apply() }), in: 1...8)
                    }
                    section(L("Stroke style")) {
                        IconSegment(options: [
                            (.solid, AnyView(StrokeStyleGlyph(style: .solid))),
                            (.dashed, AnyView(StrokeStyleGlyph(style: .dashed))),
                            (.dotted, AnyView(StrokeStyleGlyph(style: .dotted))),
                        ], selection: Binding<StrokeStyle>(
                            get: { controller.style.strokeStyle },
                            set: { controller.style.strokeStyle = $0; apply() }))
                    }
                    section(L("Sloppiness")) {
                        TextSegment(options: [
                            (value: 0.0, label: L("Architect")), (value: 1.0, label: L("Artist")),
                            (value: 2.0, label: L("Cartoonist")),
                        ], selection: Binding<Double>(
                            get: { controller.style.roughness },
                            set: { controller.style.roughness = $0; apply() }))
                    }
                }
            }
            Group {
                if isPen {
                    section(L("Pressure")) {
                        TextSegment(options: [(value: true, label: L("Variable")), (value: false, label: L("Uniform"))],
                                    selection: Binding<Bool>(
                                        get: { controller.style.pressureSensitive },
                                        set: { controller.style.pressureSensitive = $0; apply() }))
                    }
                }
                if ["rectangle", "diamond", "line", "arrow"].contains(contextType) {
                    let isEdge = contextType == "line" || contextType == "arrow"
                    section(isEdge ? L("Curve") : L("Edges")) {
                        TextSegment(options: [(value: false, label: isEdge ? L("Straight") : L("Sharp")),
                                              (value: true, label: isEdge ? L("Curved") : L("Round"))],
                                    selection: Binding<Bool>(
                                        get: { controller.style.rounded },
                                        set: { controller.style.rounded = $0; apply() }))
                    }
                }
                if isArrow {
                    section(L("Arrow type")) {
                        IconSegment(options: [
                            (false, AnyView(ArrowTypeGlyph(elbow: false))),
                            (true, AnyView(ArrowTypeGlyph(elbow: true))),
                        ], selection: Binding<Bool>(
                            get: { controller.style.elbowArrow },
                            set: { controller.style.elbowArrow = $0; apply() }))
                    }
                    section(L("Arrowheads")) {
                        VStack(alignment: .leading, spacing: 6) {
                            arrowheadSegment(start: true)
                            arrowheadSegment(start: false)
                        }
                    }
                }
                if isTextual {
                    section(L("Font")) {
                        Menu {
                            ForEach(Fonts.options.filter { $0.psName != "Xiaolai" || Fonts.hasXiaolai }) { opt in
                                Button { controller.style.fontFamily = opt.id; apply(changingFont: true) } label: {
                                    Text(L(opt.name)).font(.custom(opt.psName, size: 14))
                                }
                            }
                            if !Fonts.hasXiaolai {
                                Divider()
                                Link(L("Download Xiaolai…"), destination: Fonts.xiaolaiDownload)
                            }
                        } label: {
                            let cur = Fonts.option(controller.style.fontFamily)
                            Text(L(cur.name))
                                .font(.custom(cur.psName, size: 14))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .menuStyle(.borderlessButton)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Color.gray.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    section("\(L("Text size")) — \(Int(controller.style.fontSize)) pt") {
                        Slider(value: Binding(
                            get: { controller.style.fontSize },
                            set: { controller.style.fontSize = $0; apply(changingFont: true) }), in: 8...72)
                    }
                }
            }
            section("\(L("Opacity")) — \(Int(controller.style.opacity))") {
                Slider(value: Binding(
                    get: { controller.style.opacity },
                    set: { controller.style.opacity = $0; apply() }), in: 0...100)
            }
            if controller.selectionCount >= 2 {
                section(L("Align")) { alignRow }
            }
            shortcutStrip
            bottomBar
        }
        .font(.system(size: 12))
    }

    private func section<Content: View>(_ title: String,
                                         @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            label(title)
            content()
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 6) {
            Button { controller.clearBoardAction?() } label: {
                Label(L("Clear"), systemImage: "eraser")
            }
            Spacer()
            if controller.hasSelection {
                Button { controller.sendSelectionToBack?() } label: { Image(systemName: "arrow.down.to.line") }
                    .help(L("Send to back"))
                Button { controller.sendSelectionBackward?() } label: { Image(systemName: "arrow.down") }
                    .help(L("Send backward"))
                Button { controller.bringSelectionForward?() } label: { Image(systemName: "arrow.up") }
                    .help(L("Bring forward"))
                Button { controller.bringSelectionToFront?() } label: { Image(systemName: "arrow.up.to.line") }
                    .help(L("Bring to front"))
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.top, 4)
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
    }

    private func swatchRow(_ colors: [String], selected: String,
                           action: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(colors, id: \.self) { hex in
                Button { action(hex) } label: {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(swatchColor(hex))
                        .frame(width: 22, height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 5)
                            .stroke(selected == hex ? Color(hex: 0x6965db) : Color.gray.opacity(0.4),
                                    lineWidth: selected == hex ? 2 : 1))
                }.buttonStyle(.plain)
            }
        }
    }

    /// The "any color" well: rainbow ring (or the live gradient when one is
    /// active) that opens the full picker — spectrum, dropper, hex, palette
    /// editing, gradients.
    private func colorWheelButton(_ target: ColorPickerPopover.Target,
                                  show: Binding<Bool>) -> some View {
        Button { show.wrappedValue.toggle() } label: {
            Group {
                if target == .background, let g = controller.style.backgroundGradient {
                    LinearGradient(colors: [swatchColor(controller.style.backgroundColor), swatchColor(g)],
                                   startPoint: .leading, endPoint: .trailing)
                } else {
                    AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                    center: .center)
                }
            }
            .frame(width: 22, height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.gray.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .help(L("Custom color, dropper, and gradients…"))
        .popover(isPresented: show, arrowEdge: .trailing) {
            ColorPickerPopover(controller: controller, target: target) { apply() }
        }
    }

    private func swatchColor(_ hex: String) -> Color {
        if hex == "transparent" { return Color.white.opacity(0.15) }
        return Color(hex: hexInt(hex))
    }

    private func hexInt(_ s: String) -> Int {
        Int(s.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0x1e1e1e
    }

    private var alignRow: some View {
        HStack(spacing: 4) {
            ForEach([
                ("left", "align.horizontal.left"), ("centerH", "align.horizontal.center"),
                ("right", "align.horizontal.right"), ("top", "align.vertical.top"),
                ("middleV", "align.vertical.center"), ("bottom", "align.vertical.bottom"),
                ("distH", "arrow.left.and.right"), ("distV", "arrow.up.and.down"),
            ], id: \.0) { mode, symbol in
                Button { controller.alignAction?(mode) } label: {
                    Image(systemName: symbol).frame(width: 26, height: 22)
                        .background(Color.gray.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var shortcutStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                Text("⌨")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                ForEach(shortcutHints, id: \.key) { hint in
                    shortcutChip(hint.key, L(hint.label))
                }
            }
        }
        .frame(height: 26)
    }

    private func shortcutChip(_ key: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            Text(key)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background(Color.gray.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func arrowheadSegment(start: Bool) -> some View {
        IconSegment(options: [
            (value: "none", icon: AnyView(ArrowheadGlyph(type: "none"))),
            (value: "arrow", icon: AnyView(ArrowheadGlyph(type: "arrow"))),
            (value: "triangle", icon: AnyView(ArrowheadGlyph(type: "triangle"))),
            (value: "dot", icon: AnyView(ArrowheadGlyph(type: "dot"))),
            (value: "bar", icon: AnyView(ArrowheadGlyph(type: "bar"))),
        ], selection: Binding<String>(
            get: { start ? controller.style.startArrowhead : controller.style.endArrowhead },
            set: {
                if start { controller.style.startArrowhead = $0 } else { controller.style.endArrowhead = $0 }
                apply()
            }))
    }

    private func commitRename(_ i: Int) {
        controller.renameTab?(i, renameText)
        editingTab = nil
    }

    private func apply(changingFont: Bool = false) {
        if controller.hasSelection { controller.applyStyleToSelection?(changingFont) }
    }
}

extension Color {
    init(hex: Int) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255)
    }
}
