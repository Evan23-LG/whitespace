import AppKit
import SwiftUI

/// Full custom color picker, opened from the rainbow swatch at the end of the
/// inspector's Stroke / Background rows. Spectrum square + hue bar, hex field,
/// system eyedropper, editable custom palette (add / replace / delete / clear),
/// and — for backgrounds — a gradient builder (second stop + angle) with saved
/// gradient chips. Every change applies live to the style and selection.
struct ColorPickerPopover: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var controller: CanvasController
    let target: Target
    let apply: () -> Void

    enum Target { case stroke, background }
    private enum Stop { case main, gradientEnd }

    @State private var hue: Double = 0.6
    @State private var sat: Double = 0.7
    @State private var bri: Double = 0.9
    @State private var hexText = ""
    @State private var stop: Stop = .main
    @State private var customColors = Settings.customColors
    @State private var customGradients = Settings.customGradients

    private let builtIns = ["#1e1e1e", "#e03131", "#2f9e44", "#1971c2", "#f08c00",
                            "#6965db", "#ffc9c9", "#b2f2bb", "#a5d8ff", "#ffec99", "#d0bfff"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            spectrumSquare
            hueBar
            hexRow
            paletteSection
            if target == .background { gradientSection }
        }
        .padding(14)
        .frame(width: 248)
        .onAppear { load(currentHex()) }
    }

    // MARK: current color plumbing

    private var mainHex: String {
        target == .stroke ? controller.style.strokeColor : controller.style.backgroundColor
    }

    private func currentHex() -> String {
        let hex = stop == .main ? mainHex : (controller.style.backgroundGradient ?? mainHex)
        return NSColor.excalidraw(hex) != nil ? hex : "#a5d8ff"
    }

    /// Push HSB state into hex text + the live style.
    private func commit() {
        let hex = Self.hexString(h: hue, s: sat, b: bri)
        hexText = hex
        setColor(hex)
    }

    private func setColor(_ hex: String) {
        switch stop {
        case .main:
            if target == .stroke { controller.style.strokeColor = hex }
            else { controller.style.backgroundColor = hex }
        case .gradientEnd:
            controller.style.backgroundGradient = hex
        }
        apply()
    }

    /// Load a hex into the HSB controls without re-committing.
    private func load(_ hex: String) {
        let c = (NSColor.excalidraw(hex) ?? .black).usingColorSpace(.sRGB) ?? .black
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        hue = Double(h); sat = Double(s); bri = Double(b)
        hexText = hex
    }

    private static func hexString(h: Double, s: Double, b: Double) -> String {
        let c = NSColor(hue: h, saturation: s, brightness: b, alpha: 1)
            .usingColorSpace(.sRGB) ?? .black
        return String(format: "#%02x%02x%02x",
                      Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
    }

    private func swatchFill(_ hex: String) -> Color {
        hex == "transparent" ? Color.white.opacity(0.15)
            : Color(nsColor: NSColor.excalidraw(hex) ?? .black)
    }

    // MARK: sections

    private var header: some View {
        HStack(spacing: 8) {
            Text(target == .stroke ? L("Stroke color") : L("Fill color"))
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            if target == .background {
                Button(L("None")) {
                    controller.style.backgroundColor = "transparent"
                    apply()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .help(L("Transparent fill"))
            }
        }
    }

    private var spectrumSquare: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(hue: hue, saturation: 1, brightness: 1))
                LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                Circle()
                    .strokeBorder(.white, lineWidth: 2)
                    .background(Circle().fill(Color(hue: hue, saturation: sat, brightness: bri)))
                    .frame(width: 14, height: 14)
                    .offset(x: sat * geo.size.width - 7, y: (1 - bri) * geo.size.height - 7)
                    .shadow(radius: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                sat = min(1, max(0, v.location.x / geo.size.width))
                bri = min(1, max(0, 1 - v.location.y / geo.size.height))
                commit()
            })
        }
        .frame(height: 130)
    }

    private var hueBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                LinearGradient(colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) },
                               startPoint: .leading, endPoint: .trailing)
                    .clipShape(Capsule())
                Circle()
                    .strokeBorder(.white, lineWidth: 2)
                    .background(Circle().fill(Color(hue: hue, saturation: 1, brightness: 1)))
                    .frame(width: 14, height: 14)
                    .offset(x: hue * (geo.size.width - 14))
                    .shadow(radius: 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                hue = min(1, max(0, v.location.x / geo.size.width))
                commit()
            })
        }
        .frame(height: 14)
    }

    private var hexRow: some View {
        HStack(spacing: 8) {
            Button {
                NSColorSampler().show { picked in
                    guard let c = picked?.usingColorSpace(.sRGB) else { return }
                    let hex = String(format: "#%02x%02x%02x",
                                     Int(round(c.redComponent * 255)),
                                     Int(round(c.greenComponent * 255)),
                                     Int(round(c.blueComponent * 255)))
                    load(hex); setColor(hex)
                }
            } label: {
                Image(systemName: "eyedropper").font(.system(size: 12))
                    .frame(width: 26, height: 24)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(L("Pick a color from anywhere on screen"))
            TextField("#1e1e1e", text: $hexText)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                .onSubmit {
                    var t = hexText.trimmingCharacters(in: .whitespaces)
                    if !t.hasPrefix("#") { t = "#" + t }
                    guard NSColor.excalidraw(t) != nil else { return }
                    load(t); setColor(t)
                }
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(hue: hue, saturation: sat, brightness: bri))
                .frame(width: 26, height: 24)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.gray.opacity(0.4)))
        }
    }

    private var paletteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Palette")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                if !customColors.isEmpty {
                    Button(L("Clear custom")) {
                        customColors = []
                        Settings.customColors = []
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(20), spacing: 5), count: 9), spacing: 5) {
                ForEach(builtIns + customColors, id: \.self) { hex in
                    let isCustom = customColors.contains(hex)
                    Button { load(hex); setColor(hex) } label: {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(swatchFill(hex))
                            .frame(width: 20, height: 20)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.gray.opacity(0.35)))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if isCustom {
                            Button(L("Set to current color")) {
                                replaceCustom(hex, with: Self.hexString(h: hue, s: sat, b: bri))
                            }
                            Button(L("Delete"), role: .destructive) { removeCustom(hex) }
                        }
                    }
                }
                // Save the currently mixed color as a new swatch (shows in the
                // inspector row too — same store the MCP `palette` tool edits).
                Button {
                    let hex = Self.hexString(h: hue, s: sat, b: bri)
                    guard !customColors.contains(hex), !builtIns.contains(hex) else { return }
                    customColors.append(hex)
                    Settings.customColors = customColors
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help(L("Save the current color to the palette"))
            }
        }
    }

    private func replaceCustom(_ old: String, with new: String) {
        if let i = customColors.firstIndex(of: old) {
            customColors[i] = new
            Settings.customColors = customColors
        }
    }

    private func removeCustom(_ hex: String) {
        customColors.removeAll { $0 == hex }
        Settings.customColors = customColors
    }

    // MARK: gradient (background only)

    private var gradientOn: Bool { controller.style.backgroundGradient != nil }

    private var gradientSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text(L("Gradient")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { gradientOn },
                    set: { on in
                        if on {
                            if controller.style.backgroundColor == "transparent" {
                                controller.style.backgroundColor = Self.hexString(h: hue, s: sat, b: bri)
                            }
                            controller.style.backgroundGradient = "#d0bfff"
                            if controller.style.gradientAngle == nil { controller.style.gradientAngle = 90 }
                        } else {
                            controller.style.backgroundGradient = nil
                            if stop == .gradientEnd { stop = .main; load(currentHex()) }
                        }
                        apply()
                    }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if gradientOn {
                // Which stop the spectrum/hex/dropper edits.
                HStack(spacing: 6) {
                    stopChip(L("Start"), hex: mainHex, active: stop == .main) {
                        stop = .main; load(currentHex())
                    }
                    Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(.secondary)
                    stopChip(L("End"), hex: controller.style.backgroundGradient ?? "#d0bfff",
                             active: stop == .gradientEnd) {
                        stop = .gradientEnd; load(currentHex())
                    }
                    Spacer()
                    Button {
                        let g = "\(mainHex)>\(controller.style.backgroundGradient ?? "#d0bfff")@\(Int(controller.style.gradientAngle ?? 90))"
                        guard !customGradients.contains(g) else { return }
                        customGradients.append(g)
                        Settings.customGradients = customGradients
                    } label: {
                        Image(systemName: "plus.square.on.square").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .help(L("Save this gradient"))
                }
                let angle = controller.style.gradientAngle ?? 90
                LinearGradient(colors: [swatchFill(mainHex),
                                        swatchFill(controller.style.backgroundGradient ?? "#d0bfff")],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 10)
                    .clipShape(Capsule())
                HStack(spacing: 8) {
                    Slider(value: Binding(
                        get: { controller.style.gradientAngle ?? 90 },
                        set: { controller.style.gradientAngle = $0; apply() }), in: 0...360)
                    Text("\(Int(angle))°")
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }
            }
            if !customGradients.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 5), count: 5), spacing: 5) {
                    ForEach(customGradients, id: \.self) { g in
                        gradientChip(g)
                    }
                }
            }
        }
    }

    private func stopChip(_ label: String, hex: String, active: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(swatchFill(hex)).frame(width: 14, height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(.gray.opacity(0.4)))
                Text(label).font(.system(size: 10))
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(active ? Color(hex: 0x6965db).opacity(0.3) : .white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }

    /// Saved gradient ("from>to@angle"): click applies the whole fill.
    private func gradientChip(_ g: String) -> some View {
        let parts = g.split(separator: ">")
        let from = parts.first.map(String.init) ?? "#a5d8ff"
        let rest = parts.count > 1 ? parts[1].split(separator: "@") : []
        let to = rest.first.map(String.init) ?? "#d0bfff"
        let angle = rest.count > 1 ? Double(rest[1]) ?? 90 : 90
        return Button {
            controller.style.backgroundColor = from
            controller.style.backgroundGradient = to
            controller.style.gradientAngle = angle
            apply()
            if stop == .gradientEnd { load(to) } else { load(from) }
        } label: {
            LinearGradient(colors: [swatchFill(from), swatchFill(to)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: 34, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.gray.opacity(0.35)))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L("Delete"), role: .destructive) {
                customGradients.removeAll { $0 == g }
                Settings.customGradients = customGradients
            }
        }
        .help("\(from) → \(to) @ \(Int(angle))°")
    }
}
