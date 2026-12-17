import SwiftUI

/// The Claude Code effort/ultrathink shimmer, ported to SwiftUI. Palette and
/// timings match the CLI: a soft 7-hue rainbow, a 3-character bright hotspot
/// sweeping left→right at 50 ms/char, and a border whose hues march at 150 ms.
enum Shimmer {
    static let rainbow: [Color] = [
        Color(red: 235/255, green: 95/255, blue: 87/255),
        Color(red: 245/255, green: 139/255, blue: 87/255),
        Color(red: 250/255, green: 195/255, blue: 95/255),
        Color(red: 145/255, green: 200/255, blue: 130/255),
        Color(red: 130/255, green: 170/255, blue: 220/255),
        Color(red: 155/255, green: 130/255, blue: 200/255),
        Color(red: 200/255, green: 130/255, blue: 180/255),
    ]
    static let rainbowBright: [Color] = [
        Color(red: 250/255, green: 155/255, blue: 147/255),
        Color(red: 255/255, green: 185/255, blue: 137/255),
        Color(red: 255/255, green: 225/255, blue: 155/255),
        Color(red: 185/255, green: 230/255, blue: 180/255),
        Color(red: 180/255, green: 205/255, blue: 240/255),
        Color(red: 195/255, green: 180/255, blue: 230/255),
        Color(red: 230/255, green: 180/255, blue: 210/255),
    ]
}

/// Per-character rainbow text with a bright hotspot sweeping through — the
/// "ultrathink" keyword effect. The sweep runs 10 characters past each end so
/// it rests briefly between passes, exactly like the CLI.
struct ShimmerText: View {
    let text: String
    var font: Font = .system(size: 12, weight: .semibold)
    /// Per-character palettes; defaults to the rainbow. Pass single-color
    /// arrays for a monochrome shimmer (the CLI's purple "xhigh" effect).
    var base: [Color] = Shimmer.rainbow
    var bright: [Color] = Shimmer.rainbowBright

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { ctx in
            let chars = Array(text)
            let cycle = max(chars.count + 20, 1)
            let hotspot = Int(ctx.date.timeIntervalSinceReferenceDate / 0.05) % cycle - 10
            HStack(spacing: 0) {
                ForEach(chars.indices, id: \.self) { i in
                    Text(String(chars[i]))
                        .foregroundStyle(abs(i - hotspot) <= 1
                                         ? bright[i % bright.count]
                                         : base[i % base.count])
                }
            }
            .font(font)
        }
    }
}

/// Marching rainbow border — the CLI's effort-change flash. Hues shift one
/// step every 150 ms; overlay it while the agent is working.
struct RainbowBorder: View {
    var cornerRadius: CGFloat = 26
    var lineWidth: CGFloat = 2

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.15)) { ctx in
            let step = Int(ctx.date.timeIntervalSinceReferenceDate / 0.15) % 7
            let colors = (0..<8).map { Shimmer.rainbow[($0 + step) % 7] }
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing),
                    lineWidth: lineWidth)
        }
    }
}

/// The thinking glyph: a hand-drawn outline that smoothly morphs through the
/// board's own vocabulary — ellipse → rectangle → diamond → arrowhead — while
/// its color glides through the tool-palette hues. Each shape holds for a
/// beat, then eases into the next with a gentle wobble.
struct MorphingGlyph: View {
    var size: CGFloat = 18

    private static let samples = 48
    private static let shapes: [[CGPoint]] = [
        ellipsePoints(),
        polygonPoints([(0.08, 0.14), (0.92, 0.14), (0.92, 0.86), (0.08, 0.86)]),   // rectangle
        polygonPoints([(0.5, 0.04), (0.96, 0.5), (0.5, 0.96), (0.04, 0.5)]),       // diamond
        polygonPoints([(0.5, 0.06), (0.94, 0.84), (0.06, 0.84)]),                  // arrowhead
    ]
    /// Destination ring for each morph pair (i → i+1), start-index-rotated so
    /// the interpolation takes the shortest path (flubber's alignment trick:
    /// github.com/veltman/flubber).
    private static let morphTargets: [[CGPoint]] = shapes.indices.map { i in
        aligned(shapes[i], shapes[(i + 1) % shapes.count])
    }

    /// Rotate ring `b`'s starting point to minimize total squared distance to
    /// ring `a`, so point k always travels to its nearest counterpart.
    private static func aligned(_ a: [CGPoint], _ b: [CGPoint]) -> [CGPoint] {
        var bestOffset = 0
        var bestScore = CGFloat.greatestFiniteMagnitude
        for offset in 0..<b.count {
            var score: CGFloat = 0
            for k in 0..<a.count {
                let q = b[(k + offset) % b.count]
                score += (a[k].x - q.x) * (a[k].x - q.x) + (a[k].y - q.y) * (a[k].y - q.y)
            }
            if score < bestScore { bestScore = score; bestOffset = offset }
        }
        return (0..<b.count).map { b[($0 + bestOffset) % b.count] }
    }
    /// Board stroke palette (blue, green, yellow, violet) as RGB for lerping.
    private static let palette: [(CGFloat, CGFloat, CGFloat)] = [
        (0.10, 0.44, 0.76), (0.18, 0.62, 0.27), (0.94, 0.55, 0.00), (0.41, 0.40, 0.86),
    ]

    private static func ellipsePoints() -> [CGPoint] {
        (0..<samples).map { i in
            let a = -CGFloat.pi / 2 + 2 * .pi * CGFloat(i) / CGFloat(samples)
            return CGPoint(x: 0.5 + 0.45 * cos(a), y: 0.5 + 0.45 * sin(a))
        }
    }

    /// Resample a polygon's perimeter into a fixed point count (by arc length)
    /// so any shape can lerp point-for-point into any other.
    private static func polygonPoints(_ corners: [(CGFloat, CGFloat)]) -> [CGPoint] {
        let pts = corners.map { CGPoint(x: $0.0, y: $0.1) }
        let segs = (0..<pts.count).map { (pts[$0], pts[($0 + 1) % pts.count]) }
        let lens = segs.map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = lens.reduce(0, +)
        return (0..<samples).map { i in
            var d = total * CGFloat(i) / CGFloat(samples)
            for (seg, len) in zip(segs, lens) {
                if d <= len {
                    let f = len == 0 ? 0 : d / len
                    return CGPoint(x: seg.0.x + (seg.1.x - seg.0.x) * f,
                                   y: seg.0.y + (seg.1.y - seg.0.y) * f)
                }
                d -= len
            }
            return pts[0]
        }
    }

    var body: some View {
        TimelineView(.animation) { ctx in
            glyph(at: ctx.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: size, height: size)
    }

    private func glyph(at t: Double) -> some View {
        let period = 1.5
        let n = Self.shapes.count
        let phase = t.truncatingRemainder(dividingBy: period * Double(n)) / period
        let i = Int(phase) % n
        let j = (i + 1) % n
        let f = phase - Double(i)
        // Hold for 60% of the beat, morph through the last 40% (smoothstep).
        var m: CGFloat = 0
        if f >= 0.6 {
            let u = CGFloat((f - 0.6) / 0.4)
            m = u * u * (3 - 2 * u)
        }
        let morph = m
        let wobble = sin(t * 2.2) * 0.07

        return Canvas { g, sz in
            var path = Path()
            let a = Self.shapes[i], b = Self.morphTargets[i]
            for k in 0..<Self.samples {
                let p = CGPoint(x: (a[k].x + (b[k].x - a[k].x) * morph) * sz.width,
                                y: (a[k].y + (b[k].y - a[k].y) * morph) * sz.height)
                if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            let ca = Self.palette[i % Self.palette.count]
            let cb = Self.palette[j % Self.palette.count]
            let c = Color(red: ca.0 + (cb.0 - ca.0) * morph,
                          green: ca.1 + (cb.1 - ca.1) * morph,
                          blue: ca.2 + (cb.2 - ca.2) * morph)
            g.stroke(path, with: .color(c),
                     style: SwiftUI.StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .rotationEffect(.radians(wobble))
    }
}

/// The assistant's mark: the bundled magic-crayon artwork.
struct MagicCrayon: View {
    var size: CGFloat = 18

    private static let image: NSImage? = Bundle.main
        .url(forResource: "MagicCrayon", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Group {
            if let img = Self.image {
                Image(nsImage: img).resizable().interpolation(.high)
            } else {
                // Fallback if the asset is missing (e.g. dev harness).
                Image(systemName: "pencil.tip")
                    .resizable()
                    .foregroundStyle(Color(red: 105/255, green: 101/255, blue: 219/255))
            }
        }
        .scaledToFit()
        .frame(width: size, height: size)
    }
}

/// Live status while the agent works: whiteboard-flavored phase verbs while it
/// thinks, friendly tool names while it executes — rendered with the shimmer.
struct BusyStatus: View {
    @ObservedObject private var localization = Localization.shared
    let raw: String?

    private static let verbs = [
        "Thinking", "Sketching ideas", "Sharpening pencils", "Mixing pastels",
        "Snapping to grid", "Measuring the canvas", "Erasing stray marks",
        "Reticulating splines", "Steadying the ruler",
    ]
    private static let toolVerbs: [String: String] = [
        "get_board": "Reading the board", "create_shape": "Sketching shapes",
        "create_text": "Inking text", "create_arrow": "Wiring arrows",
        "create_freedraw": "Doodling", "create_frame": "Framing a zone",
        "add_link": "Attaching a link", "create_cell": "Writing code",
        "run_cell": "Running code", "run_graph": "Running the graph",
        "create_chart": "Charting data", "create_table": "Laying out a table",
        "list_stencils": "Browsing the library", "insert_stencil": "Placing a component",
        "update_elements": "Restyling", "delete_elements": "Erasing",
        "show_user": "Framing the view", "boards": "Flipping boards",
        "search_notes": "Searching your notes", "read_note": "Reading a note",
    ]

    /// Brand-purple shimmer (base + lighter sweep), matching the CLI's purple
    /// effort effect rather than the full rainbow.
    private static let purple = [Color(red: 105/255, green: 101/255, blue: 219/255)]
    private static let purpleBright = [Color(red: 175/255, green: 171/255, blue: 255/255)]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2.6)) { ctx in
            ShimmerText(text: L(label(for: ctx.date)) + "…",
                        font: .system(size: 12, weight: .semibold),
                        base: Self.purple, bright: Self.purpleBright)
        }
    }

    private func label(for date: Date) -> String {
        if let raw, raw.hasPrefix("▸ ") {
            let tool = String(raw.dropFirst(2))
            return Self.toolVerbs[tool] ?? tool
        }
        let tick = Int(date.timeIntervalSinceReferenceDate / 2.6)
        return Self.verbs[tick % Self.verbs.count]
    }
}

/// Renders assistant replies as real Markdown so **bold**, *italic*, `code`,
/// bullets, and headings display formatted instead of showing raw syntax.
/// Parses inline markdown per line (block markdown would collapse newlines).
struct MarkdownText: View {
    let source: String
    var color: Color = .primary

    init(_ source: String, color: Color = .primary) {
        self.source = source
        self.color = color
    }

    private struct Line: Identifiable { let id = UUID(); let text: AttributedString; let bullet: Bool; let heading: Bool }

    private var lines: [Line] {
        source.split(separator: "\n", omittingEmptySubsequences: false).map { raw in
            var s = String(raw)
            var bullet = false, heading = false
            let trimmed = s.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                bullet = true
                s = String(trimmed.dropFirst(2))
            } else if let h = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                heading = true
                s = String(trimmed[h.upperBound...])
            }
            let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            let attr = (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
            return Line(text: attr, bullet: bullet, heading: heading)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { line in
                if line.text.characters.isEmpty {
                    Spacer().frame(height: 2)
                } else if line.bullet {
                    HStack(alignment: .top, spacing: 6) {
                        Text("•").foregroundStyle(Color(hex: 0x6965db))
                        Text(line.text)
                    }
                    .font(.system(size: 13))
                } else {
                    Text(line.text)
                        .font(.system(size: line.heading ? 14 : 13,
                                      weight: line.heading ? .semibold : .regular))
                }
            }
        }
        .foregroundStyle(color)
    }
}

/// Empty-field placeholder that types out a rotating prompt idea, holds, then
/// erases it — a gentle nudge toward what the assistant can do.
struct TypingPlaceholder: View {
    @ObservedObject private var localization = Localization.shared
    private static let ideas = [
        "Ask the board…",
        "Draw a login flow diagram",
        "Map a 3-tier web architecture",
        "Chart last quarter's revenue",
        "Turn my notes into a mind map",
        "Sketch a user onboarding funnel",
        "Diagram how OAuth works",
        "Lay out a database schema",
    ]

    @State private var shown = ""
    @State private var ideaIndex = 0
    @State private var charIndex = 0
    @State private var erasing = false

    var body: some View {
        Text(shown.isEmpty ? " " : shown)
            .font(.system(size: 13))
            .foregroundStyle(.secondary.opacity(0.55))
            .lineLimit(1)
            .onReceive(Timer.publish(every: 0.055, on: .main, in: .common).autoconnect()) { _ in tick() }
    }

    private func tick() {
        let full = L(Self.ideas[ideaIndex])
        if !erasing {
            if charIndex < full.count {
                charIndex += 1
                shown = String(full.prefix(charIndex))
                // Pause at the end before erasing.
                if charIndex == full.count { erasing = true; holdThenErase() }
            }
        }
    }

    private func holdThenErase() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            eraseStep()
        }
    }

    private func eraseStep() {
        guard erasing else { return }
        if charIndex > 0 {
            charIndex -= 1
            shown = String(L(Self.ideas[ideaIndex]).prefix(charIndex))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { eraseStep() }
        } else {
            erasing = false
            ideaIndex = (ideaIndex + 1) % Self.ideas.count
        }
    }
}
