import AppKit

/// Offline diagram compiler. A Mermaid-flavored flowchart source is parsed
/// into a graph, laid out with a layered (Sugiyama-style) algorithm, and
/// emitted as native rough elements — the agent writes structure, the engine
/// solves geometry. No web view, no bundled JS, no network.
///
/// Supported syntax (one statement per line):
///   flowchart TD | TB | LR          direction (also `graph TD`)
///   A[Rect label]                    rectangle
///   B(Rounded label)                 rounded rectangle
///   C((Ellipse label))               ellipse
///   D{Decision?}                     diamond
///   A --> B                          edge
///   A -->|label| B                   labeled edge
///   A -.-> B                         dashed edge
///   A --> B --> C                    chains
///   subgraph Name … end              members get a titled frame
///   %% comment                       ignored
enum DiagramLayout {

    struct ParseError: Error { let message: String }

    private struct Node {
        var id: String
        var label: String
        var shape: String          // rectangle | rounded | ellipse | diamond
        var subgraph: String?
        var w = 0.0, h = 0.0
        var layer = 0
        var order = 0.0
        var cx = 0.0, cy = 0.0     // final center
    }

    private struct Edge {
        var from: String
        var to: String
        var label: String?
        var dashed: Bool
    }

    // MARK: Parse

    static func elements(source: String, center: CGPoint) throws -> [Element] {
        var direction = "TD"
        var nodes: [String: Node] = [:]
        var nodeOrder: [String] = []            // stable insertion order
        var edges: [Edge] = []
        var currentSubgraph: String?

        func ensureNode(_ raw: String) throws -> String {
            let (id, label, shape) = try parseNodeRef(raw)
            if var existing = nodes[id] {
                // A later mention may add the label/shape ("A --> B[Label]").
                if label != id || shape != "rectangle" {
                    existing.label = label; existing.shape = shape
                    if existing.subgraph == nil { existing.subgraph = currentSubgraph }
                    nodes[id] = existing
                }
                return id
            }
            nodes[id] = Node(id: id, label: label, shape: shape, subgraph: currentSubgraph)
            nodeOrder.append(id)
            return id
        }

        for rawLine in source.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("%%") { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("flowchart") || lower.hasPrefix("graph") {
                let dir = line.split(separator: " ").dropFirst().first.map(String.init)?.uppercased() ?? "TD"
                direction = (dir == "LR" || dir == "RL") ? "LR" : "TD"
                continue
            }
            if lower.hasPrefix("subgraph") {
                var name = String(line.dropFirst("subgraph".count)).trimmingCharacters(in: .whitespaces)
                // `subgraph id [Title]` → Title
                if let l = name.firstIndex(of: "["), let r = name.lastIndex(of: "]"), l < r {
                    name = String(name[name.index(after: l)..<r])
                }
                currentSubgraph = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                continue
            }
            if lower == "end" { currentSubgraph = nil; continue }
            if ["classdef", "class ", "style ", "linkstyle", "click "].contains(where: { lower.hasPrefix($0) }) {
                continue
            }

            // Tokenize the line into node chunks separated by arrow tokens.
            // Longest tokens first so "-.->" isn't eaten by "-->"-ish parses.
            line = line
                .replacingOccurrences(of: "-.->", with: "\u{1}d\u{2}")
                .replacingOccurrences(of: "==>", with: "\u{1}s\u{2}")
                .replacingOccurrences(of: "-->", with: "\u{1}s\u{2}")
                .replacingOccurrences(of: "-.-", with: "\u{1}d\u{2}")
                .replacingOccurrences(of: "---", with: "\u{1}s\u{2}")
            let parts = line.components(separatedBy: "\u{1}")
            if parts.count == 1 {
                _ = try ensureNode(parts[0])                     // bare node line
                continue
            }
            var prev = try ensureNode(parts[0])
            for chunk in parts.dropFirst() {
                guard let sep = chunk.firstIndex(of: "\u{2}") else { continue }
                let dashed = chunk[..<sep] == "d"
                var rest = String(chunk[chunk.index(after: sep)...]).trimmingCharacters(in: .whitespaces)
                var edgeLabel: String?
                if rest.hasPrefix("|"), let close = rest.dropFirst().firstIndex(of: "|") {
                    edgeLabel = String(rest[rest.index(after: rest.startIndex)..<close])
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    rest = String(rest[rest.index(after: close)...]).trimmingCharacters(in: .whitespaces)
                }
                let next = try ensureNode(rest)
                edges.append(Edge(from: prev, to: next, label: edgeLabel, dashed: dashed))
                prev = next
            }
        }

        guard !nodes.isEmpty else { throw ParseError(message: "no nodes found — expected lines like 'A[Start] --> B{Done?}'") }

        // MARK: Size — measure real text so boxes fit their labels.
        let font = Fonts.font(family: 1, size: 16)
        for id in nodeOrder {
            var n = nodes[id]!
            let lines = n.label
                .replacingOccurrences(of: "<br>", with: "\n")
                .replacingOccurrences(of: "<br/>", with: "\n")
                .components(separatedBy: "\n")
            let widest = lines.map {
                NSAttributedString(string: $0, attributes: [.font: font]).size().width
            }.max() ?? 40
            let textH = Double(lines.count) * 16 * 1.25
            switch n.shape {
            case "diamond":
                n.w = max(Double(widest) * 1.7 + 40, 170)
                n.h = max(textH * 2.4 + 20, 110)
            case "ellipse":
                n.w = max(Double(widest) * 1.35 + 40, 160)
                n.h = max(textH + 48, 70)
            default:
                n.w = max(Double(widest) + 44, 150)
                n.h = max(textH + 36, 58)
            }
            nodes[id] = n
        }

        // MARK: Layer — longest path over the DAG (cycles broken via DFS).
        var reversed = Set<Int>()                                 // edge indexes treated as reversed
        do {
            var state = [String: Int]()                           // 0 new, 1 in-stack, 2 done
            func dfs(_ u: String) {
                state[u] = 1
                for (i, e) in edges.enumerated() where e.from == u && !reversed.contains(i) {
                    let s = state[e.to] ?? 0
                    if s == 0 { dfs(e.to) } else if s == 1 { reversed.insert(i) }   // back edge
                }
                state[u] = 2
            }
            for id in nodeOrder where (state[id] ?? 0) == 0 { dfs(id) }
        }
        func endpoints(_ i: Int) -> (String, String) {
            let e = edges[i]
            return reversed.contains(i) ? (e.to, e.from) : (e.from, e.to)
        }
        for _ in 0..<(nodes.count + 1) {                          // relax; bounded passes
            var changed = false
            for i in edges.indices {
                let (u, v) = endpoints(i)
                if nodes[v]!.layer < nodes[u]!.layer + 1 {
                    nodes[v]!.layer = nodes[u]!.layer + 1
                    changed = true
                }
            }
            if !changed { break }
        }

        // MARK: Order within layers — mean-of-neighbors sweeps to cut crossings.
        let layerCount = (nodes.values.map(\.layer).max() ?? 0) + 1
        var layers: [[String]] = Array(repeating: [], count: layerCount)
        for id in nodeOrder { layers[nodes[id]!.layer].append(id) }
        for ids in layers {
            for (i, id) in ids.enumerated() { nodes[id]!.order = Double(i) }
        }
        for sweep in 0..<4 {
            let down = sweep % 2 == 0
            for l in (down ? Array(1..<layerCount) : Array((0..<layerCount - 1)).reversed()) {
                for id in layers[l] {
                    let neighbors = edges.indices.compactMap { i -> String? in
                        let (u, v) = endpoints(i)
                        if down { return v == id && nodes[u]!.layer == l - 1 ? u : nil }
                        else { return u == id && nodes[v]!.layer == l + 1 ? v : nil }
                    }
                    if !neighbors.isEmpty {
                        nodes[id]!.order = neighbors.map { nodes[$0]!.order }.reduce(0, +) / Double(neighbors.count)
                    }
                }
                layers[l].sort { nodes[$0]!.order < nodes[$1]!.order }
                for (i, id) in layers[l].enumerated() { nodes[id]!.order = Double(i) }
            }
        }

        // MARK: Coordinates — sequential placement per layer, layers centered.
        let mainGap = 100.0, crossGap = 60.0
        var cross = 0.0                                            // main-axis cursor
        for ids in layers {
            let sizes = ids.map { nodes[$0]! }
            let mainExtent = sizes.map { direction == "TD" ? $0.h : $0.w }.max() ?? 0
            let total = sizes.map { direction == "TD" ? $0.w : $0.h }.reduce(0, +)
                + Double(max(ids.count - 1, 0)) * crossGap
            var run = -total / 2
            for id in ids {
                let n = nodes[id]!
                let extent = direction == "TD" ? n.w : n.h
                if direction == "TD" {
                    nodes[id]!.cx = run + extent / 2
                    nodes[id]!.cy = cross + mainExtent / 2
                } else {
                    nodes[id]!.cy = run + extent / 2
                    nodes[id]!.cx = cross + mainExtent / 2
                }
                run += extent + crossGap
            }
            cross += mainExtent + mainGap
        }

        // Recenter the whole graph on the requested board point.
        let allX = nodeOrder.map { nodes[$0]!.cx }, allY = nodeOrder.map { nodes[$0]!.cy }
        let midX = ((allX.min() ?? 0) + (allX.max() ?? 0)) / 2
        let midY = ((allY.min() ?? 0) + (allY.max() ?? 0)) / 2
        for id in nodeOrder {
            nodes[id]!.cx += Double(center.x) - midX
            nodes[id]!.cy += Double(center.y) - midY
        }

        // MARK: Emit — frames first (behind), then nodes, then edges.
        var out: [Element] = []
        var shapeIdFor: [String: String] = [:]                    // graph node id → shape element id
        let subgraphs = Dictionary(grouping: nodeOrder.compactMap { id -> (String, Node)? in
            guard let sg = nodes[id]!.subgraph else { return nil }
            return (sg, nodes[id]!)
        }, by: \.0)
        for (name, members) in subgraphs.sorted(by: { $0.key < $1.key }) {
            let xs0 = members.map { $0.1.cx - $0.1.w / 2 }, xs1 = members.map { $0.1.cx + $0.1.w / 2 }
            let ys0 = members.map { $0.1.cy - $0.1.h / 2 }, ys1 = members.map { $0.1.cy + $0.1.h / 2 }
            var f = Element(type: "frame",
                            x: (xs0.min() ?? 0) - 28, y: (ys0.min() ?? 0) - 44,
                            width: (xs1.max() ?? 0) - (xs0.min() ?? 0) + 56,
                            height: (ys1.max() ?? 0) - (ys0.min() ?? 0) + 72)
            f.text = name
            out.append(f)
        }

        let fills: [String: (bg: String, stroke: String)] = [
            "rectangle": ("#e7f5ff", "#1971c2"), "rounded": ("#e7f5ff", "#1971c2"),
            "diamond": ("#fff9db", "#f08c00"), "ellipse": ("#ebfbee", "#2f9e44"),
        ]
        for id in nodeOrder {
            let n = nodes[id]!
            let colors = fills[n.shape] ?? ("#f8f9fa", "#495057")
            var e = Element(type: n.shape == "rounded" ? "rectangle" : n.shape,
                            x: n.cx - n.w / 2, y: n.cy - n.h / 2, width: n.w, height: n.h,
                            strokeColor: colors.stroke, backgroundColor: colors.bg,
                            fillStyle: .solid)
            if n.shape == "rounded" { e.roundness = Element.Roundness(type: 3) }
            var t = Element(type: "text", x: e.x, y: e.y, width: n.w, height: n.h)
            t.text = n.label.replacingOccurrences(of: "<br>", with: "\n")
                            .replacingOccurrences(of: "<br/>", with: "\n")
            t.fontSize = 16; t.textAlign = "center"; t.verticalAlign = "middle"
            t.containerId = e.id
            shapeIdFor[id] = e.id
            out.append(e); out.append(t)
        }

        // Edges spanning one layer run direct; longer spans (and back edges)
        // are routed through side channels so they never tunnel through nodes.
        let graphMinX = nodeOrder.map { nodes[$0]!.cx - nodes[$0]!.w / 2 }.min() ?? 0
        let graphMaxX = nodeOrder.map { nodes[$0]!.cx + nodes[$0]!.w / 2 }.max() ?? 0
        let graphMinY = nodeOrder.map { nodes[$0]!.cy - nodes[$0]!.h / 2 }.min() ?? 0
        let graphMaxY = nodeOrder.map { nodes[$0]!.cy + nodes[$0]!.h / 2 }.max() ?? 0
        var rightLane = 0, leftLane = 0
        for e in edges {
            guard let a = nodes[e.from], let b = nodes[e.to] else { continue }
            let dx = b.cx - a.cx, dy = b.cy - a.cy
            var arrow = Element(type: "arrow", x: a.cx, y: a.cy, width: 0, height: 0,
                                strokeColor: "#495057")
            arrow.strokeStyle = e.dashed ? .dashed : .solid
            arrow.elbowed = true
            arrow.endArrowhead = "arrow"

            let span = abs(a.layer - b.layer)
            var labelAt: (x: Double, y: Double)
            if span <= 1 {
                // Direct hop: bind to the shapes so it follows drags; the
                // canvas router draws the elbow. Label sits beside the line.
                arrow.startBindingId = shapeIdFor[e.from]
                arrow.endBindingId = shapeIdFor[e.to]
                arrow.points = direction == "TD"
                    ? [[0, 0], [0, dy / 2], [dx, dy / 2], [dx, dy]]
                    : [[0, 0], [dx / 2, 0], [dx / 2, dy], [dx, dy]]
                labelAt = direction == "TD"
                    ? (x: a.cx + dx / 2 + 14, y: a.cy + dy / 2)
                    : (x: a.cx + dx / 2, y: a.cy + dy / 2 - 16)
                // Beside, not on, the line: shift by half the label's width
                // after it is sized below (handled via anchor offset there).
            } else if direction == "TD" {
                // Side channel: exact border-anchored geometry, deliberately
                // unbound so the canvas router can't collapse it onto the spine.
                let goRight = dy < 0 ? true : rightLane <= leftLane
                let chX: Double
                if goRight { rightLane += 1; chX = graphMaxX + 56 + Double(rightLane - 1) * 40 }
                else { leftLane += 1; chX = graphMinX - 56 - Double(leftLane - 1) * 40 }
                let sx = goRight ? a.cx + a.w / 2 : a.cx - a.w / 2   // exit side border
                let sy = a.cy
                let entering = b.cy > a.cy                            // arriving from above?
                let ey = entering ? b.cy - b.h / 2 : b.cy + b.h / 2   // entry border
                let approach = entering ? ey - 34 : ey + 34
                arrow.x = sx; arrow.y = sy
                arrow.points = [[0, 0],
                                [chX - sx, 0],
                                [chX - sx, approach - sy],
                                [b.cx - sx, approach - sy],
                                [b.cx - sx, ey - sy]]
                labelAt = (x: chX, y: sy + (ey - sy) / 2)
            } else {
                let goDown = dx < 0 ? true : rightLane <= leftLane
                let chY: Double
                if goDown { rightLane += 1; chY = graphMaxY + 56 + Double(rightLane - 1) * 40 }
                else { leftLane += 1; chY = graphMinY - 56 - Double(leftLane - 1) * 40 }
                let sy = goDown ? a.cy + a.h / 2 : a.cy - a.h / 2
                let sx = a.cx
                let entering = b.cx > a.cx
                let ex = entering ? b.cx - b.w / 2 : b.cx + b.w / 2
                let approach = entering ? ex - 34 : ex + 34
                arrow.x = sx; arrow.y = sy
                arrow.points = [[0, 0],
                                [0, chY - sy],
                                [approach - sx, chY - sy],
                                [approach - sx, b.cy - sy],
                                [ex - sx, b.cy - sy]]
                labelAt = (x: sx + (ex - sx) / 2, y: chY)
            }
            out.append(arrow)

            if let label = e.label, !label.isEmpty {
                // +32 keeps the bound-text wrap margin from folding the label.
                let lw = Double(label.count) * 12 * 0.62 + 32, lh = 20.0
                // Direct-edge labels sit beside the line, not across it.
                let ax = span <= 1 && direction == "TD" ? labelAt.x + lw / 2 : labelAt.x
                var t = Element(type: "text",
                                x: ax - lw / 2, y: labelAt.y - lh / 2,
                                width: lw, height: lh, strokeColor: "#495057")
                t.text = label; t.fontSize = 12
                t.textAlign = "center"; t.verticalAlign = "middle"
                t.containerId = arrow.id
                out.append(t)
            }
        }
        return out
    }

    /// "B(Rounded label)" → (id "B", label, shape). Bare ids label themselves.
    private static func parseNodeRef(_ raw: String) throws -> (String, String, String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw ParseError(message: "empty node reference") }
        guard let open = trimmed.firstIndex(where: { "[({".contains($0) }) else {
            return (trimmed, trimmed, "rectangle")
        }
        let id = String(trimmed[..<open]).trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { throw ParseError(message: "node needs an id before its bracket: \(trimmed)") }
        var body = String(trimmed[open...])
        var shape = "rectangle"
        if body.hasPrefix("((") { shape = "ellipse"; body = String(body.dropFirst(2).dropLast(2)) }
        else if body.hasPrefix("(") { shape = "rounded"; body = String(body.dropFirst().dropLast()) }
        else if body.hasPrefix("{") { shape = "diamond"; body = String(body.dropFirst().dropLast()) }
        else if body.hasPrefix("[") { shape = "rectangle"; body = String(body.dropFirst().dropLast()) }
        let label = body.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        return (id, label.isEmpty ? id : label, shape)
    }
}
