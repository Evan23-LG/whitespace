import AppKit
import Foundation

/// The whiteboard's agent tool surface: every canvas capability exposed as a
/// model-callable tool — read the board, create shapes/text/arrows/frames,
/// drop stencils, charts, tables, code cells, edit and delete, manage boards.
/// Definitions are provider-neutral (AgentClient converts per protocol).
@MainActor
final class BoardTools {
    unowned let canvas: CanvasView
    unowned let controller: CanvasController
    let listBoards: () -> [String]
    let currentBoard: () -> Int
    let switchBoard: (Int) -> Void
    let newBoard: () -> Void
    /// Full board manager (rename/duplicate/close/groups), wired by the app.
    /// nil in the dev harness → the boards tool falls back to list/switch/new.
    let manage: ((String, [String: Any]) -> String)?

    /// Model-assigned refs → real element ids. The model labels shapes as it
    /// creates them ("client", "db"…) and references those labels in arrows in
    /// the SAME response — so a whole diagram draws in one API round instead of
    /// waiting for each shape's real id to come back. Reset per prompt.
    private var refMap: [String: String] = [:]
    func resetRefs() { refMap.removeAll() }
    /// Resolve a model-supplied id: a ref if we've seen one, else a real id.
    private func realId(_ v: String?) -> String? {
        guard let v else { return nil }
        return refMap[v] ?? v
    }

    /// Block on an explicit user confirmation before the assistant executes
    /// code. Shows the language and a preview of what will run. Returns true
    /// only if the user clicks Run.
    private static func confirmRun(language: String, code: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Let the assistant run \(language) code?"
        alert.informativeText = "The AI wants to execute code on your Mac:\n\n"
            + String(code.prefix(600)) + (code.count > 600 ? "\n…" : "")
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Don't Run")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Schemes the assistant is allowed to plant as clickable links. Blocks
    /// javascript:, osascript:, and other app-deeplink traps that would run on
    /// a double-click. Local file paths (no scheme) and https/obsidian are fine.
    private static func linkAllowed(_ target: String) -> Bool {
        guard let sep = target.range(of: "://") else {
            // No scheme → treated as a local file path; allowed.
            return !target.lowercased().hasPrefix("javascript:")
                && !target.lowercased().hasPrefix("data:")
        }
        let scheme = target[..<sep.lowerBound].lowercased()
        return ["https", "http", "obsidian", "file", "mailto"].contains(String(scheme))
    }

    init(canvas: CanvasView, controller: CanvasController,
         listBoards: @escaping () -> [String],
         currentBoard: @escaping () -> Int,
         switchBoard: @escaping (Int) -> Void,
         newBoard: @escaping () -> Void,
         manage: ((String, [String: Any]) -> String)? = nil) {
        self.canvas = canvas
        self.controller = controller
        self.listBoards = listBoards
        self.currentBoard = currentBoard
        self.switchBoard = switchBoard
        self.newBoard = newBoard
        self.manage = manage
    }

    // MARK: Definitions

    private static func obj(_ props: [String: Any], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": props, "required": required]
    }
    private static func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
    private static func num(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
    private static func strEnum(_ d: String, _ vals: [String]) -> [String: Any] {
        ["type": "string", "description": d, "enum": vals]
    }
    private static func idArray(_ d: String) -> [String: Any] {
        ["type": "array", "description": d, "items": ["type": "string"]]
    }

    static let definitions: [AgentToolDef] = [
        AgentToolDef(name: "get_board",
            description: "Read the current board: viewport center, selection, and every element with its id, type, position, size, text, and links. Multi-element composites (stencils, charts, tables) are collapsed to one `group` entry each with a union bounding box — pass `expand` with a group id to list that group's members individually. Call this FIRST whenever you need to know what's on the board or before editing existing elements.",
            schema: obj([
                "expand": str("Optional group id from a previous get_board — expands that one group into its member elements"),
            ])),
        AgentToolDef(name: "create_shape",
            description: "LAST RESORT — draw ONE shape. For any multi-element drawing use create_diagram (graphs; layout is computed for you) or import_elements (exact scenes as one JSON array) instead of chaining create_* calls. Coordinates are scene points, y grows downward; (x,y) is the TOP-LEFT corner. Use the label parameter for text inside the shape. Give a short unique `ref` and you can connect this shape with create_arrow in the SAME response — no need to wait for the id.",
            schema: obj([
                "shape": strEnum("Shape kind", ["rectangle", "ellipse", "diamond"]),
                "x": num("Top-left x"), "y": num("Top-left y"),
                "width": num("Width in points"), "height": num("Height in points"),
                "label": str("Optional text centered inside the shape"),
                "ref": str("Optional short handle (e.g. 'client') to reference this shape from arrows in the same response"),
                "strokeColor": str("Optional hex like #1e1e1e"),
                "backgroundColor": str("Optional fill hex like #a5d8ff, or 'transparent'"),
                "rounded": ["type": "boolean", "description": "Rounded corners (rectangles)"],
                "strokeWidth": num("Outline width in points (default 2)"),
                "strokeStyle": strEnum("Outline style (default solid)", ["solid", "dashed", "dotted"]),
                "backgroundGradient": str("Optional second fill hex — fills with a linear gradient from backgroundColor to this color"),
                "gradientAngle": num("Gradient direction in degrees: 0 = left→right, 90 = top→bottom (default 90)"),
            ], required: ["shape", "x", "y", "width", "height"])),
        AgentToolDef(name: "create_text",
            description: "Place ONE free-standing text element (not inside a shape — use a shape label for that). For scenes with several texts/shapes, use create_diagram or import_elements instead.",
            schema: obj([
                "text": str("The text"), "x": num("Top-left x"), "y": num("Top-left y"),
                "fontSize": num("Optional size, default 20"),
                "color": str("Optional hex color"),
            ], required: ["text", "x", "y"])),
        AgentToolDef(name: "create_arrow",
            description: "Draw ONE arrow or line — for whole diagrams use create_diagram (edges come free with the layout) or import_elements. EITHER give startElementId/endElementId to connect two elements — a real id OR a `ref` you assigned to a shape in this same response (the arrow binds and follows) — OR give explicit startX/startY/endX/endY points.",
            schema: obj([
                "startElementId": str("Id of the element the arrow starts from"),
                "endElementId": str("Id of the element the arrow points to"),
                "startX": num("Explicit start x"), "startY": num("Explicit start y"),
                "endX": num("Explicit end x"), "endY": num("Explicit end y"),
                "style": strEnum("arrow (default) or plain line", ["arrow", "line"]),
                "bend": strEnum("Connector geometry: straight (default, short direct hops), curved (organic flows, avoids crossings), elbow (right-angle, structured diagrams like org charts and system architecture)", ["straight", "curved", "elbow"]),
                "color": str("Optional hex color"),
                "label": str("Optional short text riding the arrow's midpoint (e.g. 'yes', 'on miss')"),
                "strokeWidth": num("Line width in points (default 2)"),
                "strokeStyle": strEnum("Line style — dashed reads as async/optional flow (default solid)", ["solid", "dashed", "dotted"]),
            ])),
        AgentToolDef(name: "create_freedraw",
            description: "Draw a freehand pen stroke through the given points, like hand-drawing.",
            schema: obj([
                "points": ["type": "array", "description": "Array of [x,y] pairs in scene points",
                           "items": ["type": "array", "items": ["type": "number"]]],
                "color": str("Optional hex color"),
            ], required: ["points"])),
        AgentToolDef(name: "create_frame",
            description: "Create a titled frame (a named region that groups what's inside it).",
            schema: obj([
                "x": num("Top-left x"), "y": num("Top-left y"),
                "width": num("Width"), "height": num("Height"),
                "title": str("Frame title"),
                "ref": str("Optional short handle to reference this from arrows in the same response"),
            ], required: ["x", "y", "width", "height"])),
        AgentToolDef(name: "add_link",
            description: "Add a clickable link node for a URL or a local file/folder path.",
            schema: obj([
                "target": str("URL (https://…) or absolute file path"),
                "name": str("Display name"),
                "x": num("Optional x (defaults to view center)"), "y": num("Optional y"),
            ], required: ["target"])),
        AgentToolDef(name: "create_cell",
            description: "Insert a runnable code cell. Cells execute on the user's machine when run and can be piped together with arrows into a dataflow graph.",
            schema: obj([
                "language": strEnum("Language", ["shell", "python", "javascript", "ruby"]),
                "code": str("Source code for the cell"),
                "ref": str("Optional short handle to reference this cell from arrows in the same response"),
            ], required: ["language", "code"])),
        AgentToolDef(name: "run_cell",
            description: "Execute a code cell by element id and return its output.",
            schema: obj(["id": str("Cell element id")], required: ["id"])),
        AgentToolDef(name: "run_graph",
            description: "Run all connected code cells in dependency order (the dataflow graph).",
            schema: obj([:])),
        AgentToolDef(name: "create_chart",
            description: "Create a hand-drawn chart from tabular data. Data is tab- or comma-separated with an optional header row, e.g. 'Month\\tRevenue\\nJan\\t52\\nFeb\\t61'.",
            schema: obj([
                "data": str("TSV/CSV data"),
                "chartType": strEnum("Chart type", ["bar", "line", "hbar", "step", "scatter", "lollipop"]),
                "x": num("Optional center x"), "y": num("Optional center y"),
            ], required: ["data", "chartType"])),
        AgentToolDef(name: "create_table",
            description: "Create a hand-drawn table from tabular data (TSV/CSV, first row = header).",
            schema: obj([
                "data": str("TSV/CSV data"),
                "x": num("Optional center x"), "y": num("Optional center y"),
            ], required: ["data"])),
        AgentToolDef(name: "list_stencils",
            description: "List the reusable stencils available to insert: bundled architecture components (servers, databases, queues, clouds…) and the user's saved stencils.",
            schema: obj([:])),
        AgentToolDef(name: "insert_stencil",
            description: "Drop a stencil from the library onto the board by id (see list_stencils). Optionally position its center at (x, y).",
            schema: obj([
                "id": str("Stencil id from list_stencils"),
                "x": num("Optional center x"), "y": num("Optional center y"),
                "ref": str("Optional short handle to reference this stencil from arrows in the same response"),
            ], required: ["id"])),
        AgentToolDef(name: "update_elements",
            description: "Edit existing elements: move, resize, relabel, restyle, rotate, lock. Only the provided fields change.",
            schema: obj([
                "updates": ["type": "array", "description": "One entry per element to change",
                    "items": obj([
                        "id": str("Element id"),
                        "x": num("New x"), "y": num("New y"),
                        "width": num("New width"), "height": num("New height"),
                        "text": str("New text/label"),
                        "strokeColor": str("New stroke hex"),
                        "backgroundColor": str("New fill hex or 'transparent'"),
                        "backgroundGradient": str("Second gradient hex, or 'none' to clear the gradient"),
                        "gradientAngle": num("Gradient direction in degrees"),
                        "strokeWidth": num("New outline width"),
                        "strokeStyle": strEnum("New outline style", ["solid", "dashed", "dotted"]),
                        "fontSize": num("New font size (text elements)"),
                        "angle": num("Rotation in RADIANS"),
                        "locked": ["type": "boolean"],
                    ], required: ["id"])],
            ], required: ["updates"])),
        AgentToolDef(name: "delete_elements",
            description: "Delete elements from the board by id.",
            schema: obj(["ids": idArray("Element ids to delete")], required: ["ids"])),
        AgentToolDef(name: "show_user",
            description: "Select elements and bring them into the user's view (zooms to fit). Use after creating something so the user sees it.",
            schema: obj(["ids": idArray("Element ids to highlight")], required: ["ids"])),
        AgentToolDef(name: "boards",
            description: "Manage boards (tabs) and their browser groups. Actions: list (indexes, current board, group membership), switch, new, rename, duplicate (lands on the copy), close (permanent — cannot be undone), new_group, rename_group, delete_group (boards become ungrouped), move_to_group.",
            schema: obj([
                "action": strEnum("What to do", ["list", "switch", "new", "rename", "duplicate",
                                                 "close", "new_group", "rename_group",
                                                 "delete_group", "move_to_group"]),
                "index": num("Board index (0-based, from 'list') for switch/rename/duplicate/close/move_to_group"),
                "name": str("New name, for rename / new_group / rename_group"),
                "group": str("Group name: the target for rename_group/delete_group, or the destination for move_to_group (omit or \"\" to ungroup)"),
            ], required: ["action"])),
        AgentToolDef(name: "list_notes",
            description: "Review the user's Obsidian vault file structure (folders and .md files, indented). Call this FIRST when the request touches the user's notes to see what's there and decide which folder/file to open — then read_note or search_notes within it. Pass a folder to drill in.",
            schema: obj([
                "folder": str("Optional folder to list under (e.g. 'Projects'); omit for the top level"),
            ])),
        AgentToolDef(name: "search_notes",
            description: "Search the user's Obsidian notes vault. Queries are routed to one vault section by folder-name match before any content is scanned; unrouted queries match filenames only and the result lists the available sections so you can re-search with 'folder'. Use when the request references the user's own notes, projects, companies, or plans.",
            schema: obj([
                "query": str("Search terms (matched against filenames and, within a routed section, note content)"),
                "folder": str("Optional section to search, e.g. 'Daily', 'Knowledge/Baldwin', 'Projects/<name>' — use a section name from a previous result"),
            ], required: ["query"])),
        AgentToolDef(name: "read_note",
            description: "Read one note from the user's vault by the relative path returned from search_notes.",
            schema: obj(["path": str("Vault-relative path, e.g. Projects/Foo/plan.md")],
                        required: ["path"])),
        AgentToolDef(name: "measure_text",
            description: "Measure the rendered size of a text string at a font size BEFORE placing it — size boxes to fit their labels instead of guessing.",
            schema: obj([
                "text": str("The text to measure (may contain newlines)"),
                "fontSize": num("Font size in points (default 20)"),
                "maxWidth": num("Optional wrap width — text wraps to this and grows downward"),
            ], required: ["text"])),
        AgentToolDef(name: "render_board",
            description: "Render the current board (or a region of it) to a PNG file and return the file path. READ the returned file to SEE the board — use this to visually verify layout after drawing, then fix overlaps/misalignment with update_elements.",
            schema: obj([
                "x": num("Optional region top-left x"), "y": num("Optional region top-left y"),
                "width": num("Optional region width"), "height": num("Optional region height"),
            ])),
        AgentToolDef(name: "palette",
            description: "Manage the reusable color palette: list built-in + custom colors and gradients, add a custom color or gradient (they also appear as swatches in the app's inspector), or remove one.",
            schema: obj([
                "action": strEnum("What to do", ["list", "add_color", "add_gradient", "remove"]),
                "value": str("Hex color for add_color/remove (e.g. #40c057), or gradient 'fromHex>toHex@angleDegrees' for add_gradient (e.g. '#a5d8ff>#d0bfff@90')"),
            ], required: ["action"])),
        AgentToolDef(name: "create_diagram",
            description: "THE DEFAULT way to draw. Any multi-node diagram (flowchart, state machine, architecture graph) should be ONE call here — never a chain of create_shape/create_arrow calls. Write the diagram as Mermaid-flavored text and a built-in layout engine solves all geometry — no coordinates needed. Syntax, one statement per line: 'flowchart TD' (or LR); nodes A[Rect] B(Rounded) C((Ellipse)) D{Diamond}; edges A --> B, A -->|label| B, A -.-> B (dashed), chains A --> B --> C; 'subgraph Name' … 'end' draws a titled frame around members. Returns the group box.",
            schema: obj([
                "source": str("The diagram source text (see syntax in the tool description)"),
                "x": num("Optional center x (defaults to view center)"),
                "y": num("Optional center y"),
            ], required: ["source"])),
        AgentToolDef(name: "import_elements",
            description: "Inject a complete scene in ONE call: a JSON array of Excalidraw-shaped elements (type, x, y, width, height, text, strokeColor, backgroundColor, points, containerId, startBindingId/endBindingId, groupIds, …). Use your own ids — they are remapped to fresh ones with all internal references preserved, and your original ids stay usable as arrow refs afterward. Prefer create_diagram for graphs (it computes layout); use this when you need exact control of every element.",
            schema: obj([
                "elements": str("JSON array of element objects, e.g. [{\"type\":\"rectangle\",\"id\":\"a\",\"x\":0,\"y\":0,\"width\":200,\"height\":80,\"backgroundColor\":\"#a5d8ff\"},{\"type\":\"arrow\",\"startBindingId\":\"a\",\"endBindingId\":\"b\",\"points\":[[0,0],[0,120]]}]"),
            ], required: ["elements"])),
    ]

    // MARK: Execution

    /// Run one tool call; the returned string goes back to the model verbatim.
    func execute(_ name: String, _ argsJSON: String) -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(argsJSON.utf8)) as? [String: Any]) ?? [:]
        func d(_ k: String) -> Double? { (args[k] as? NSNumber)?.doubleValue }
        func s(_ k: String) -> String? { args[k] as? String }
        func b(_ k: String) -> Bool { (args[k] as? Bool) ?? false }
        let scene = canvas.scene

        switch name {
        case "get_board":
            return boardJSON(expand: s("expand"))

        case "create_shape":
            guard let shape = s("shape"), let x = d("x"), let y = d("y"),
                  let w = d("width"), let h = d("height") else { return "error: missing required fields" }
            var e = Element(type: shape == "rectangle" ? "rectangle" : shape,
                            x: x, y: y, width: w, height: h,
                            strokeColor: s("strokeColor") ?? "#1e1e1e",
                            backgroundColor: s("backgroundColor") ?? "transparent",
                            fillStyle: .solid)
            if b("rounded") { e.roundness = Element.Roundness(type: 3) }
            if let sw = d("strokeWidth") { e.strokeWidth = sw }
            if let ss = s("strokeStyle"), let style = StrokeStyle(rawValue: ss) { e.strokeStyle = style }
            if let grad = s("backgroundGradient"), !grad.isEmpty {
                e.backgroundGradient = grad
                e.gradientAngle = d("gradientAngle") ?? 90
            }
            var els = [e]
            if let label = s("label"), !label.isEmpty {
                var t = Element(type: "text", x: x, y: y, width: w, height: h)
                t.text = label; t.fontSize = 16; t.textAlign = "center"; t.verticalAlign = "middle"
                t.containerId = e.id
                els.append(t)
            }
            canvas.agentAdd(els)
            if let ref = s("ref") { refMap[ref] = e.id }
            return "created shape id=\(e.id) box=(\(Int(x)),\(Int(y)) \(Int(w))×\(Int(h)))"

        case "create_text":
            guard let text = s("text"), let x = d("x"), let y = d("y") else { return "error: missing fields" }
            let size = d("fontSize") ?? 20
            var e = Element(type: "text", x: x, y: y, width: Double(text.count) * size * 0.6 + 8,
                            height: size * 1.25 * Double(text.components(separatedBy: "\n").count),
                            strokeColor: s("color") ?? "#1e1e1e")
            e.text = text; e.fontSize = size
            canvas.agentAdd([e])
            return "created text id=\(e.id) box=(\(Int(e.x)),\(Int(e.y)) \(Int(e.width))×\(Int(e.height)))"

        case "create_arrow":
            let scene = canvas.scene
            var start: CGPoint, end: CGPoint
            // Endpoints may be a real id or a ref the model assigned earlier in
            // this same response.
            let startEl = realId(s("startElementId")).flatMap { scene.element($0) }
            let endEl = realId(s("endElementId")).flatMap { scene.element($0) }
            if let se = startEl { start = CGPoint(x: se.boundingRect.midX, y: se.boundingRect.midY) }
            else if let sx = d("startX"), let sy = d("startY") { start = CGPoint(x: sx, y: sy) }
            else { return "error: give startElementId or startX/startY" }
            if let ee = endEl { end = CGPoint(x: ee.boundingRect.midX, y: ee.boundingRect.midY) }
            else if let ex = d("endX"), let ey = d("endY") { end = CGPoint(x: ex, y: ey) }
            else { return "error: give endElementId or endX/endY" }

            var e = Element(type: "arrow", x: start.x, y: start.y, width: 0, height: 0,
                            strokeColor: s("color") ?? "#1e1e1e")
            let dx = end.x - start.x, dy = end.y - start.y
            e.points = [[0, 0], [dx, dy]]
            switch s("bend") ?? (b("curved") ? "curved" : "straight") {
            case "curved":
                e.roundness = Element.Roundness(type: 2)
                let mx = dx / 2, my = dy / 2
                e.points = [[0, 0], [mx - my * 0.3, my + mx * 0.3], [dx, dy]]
            case "elbow":
                e.elbowed = true
                // Orthogonal route, dominant axis first.
                e.points = abs(dx) >= abs(dy)
                    ? [[0, 0], [dx / 2, 0], [dx / 2, dy], [dx, dy]]
                    : [[0, 0], [0, dy / 2], [dx, dy / 2], [dx, dy]]
            default:
                break
            }
            e.endArrowhead = (s("style") == "line") ? nil : "arrow"
            e.startBindingId = startEl?.id
            e.endBindingId = endEl?.id
            if let sw = d("strokeWidth") { e.strokeWidth = sw }
            if let ss = s("strokeStyle"), let style = StrokeStyle(rawValue: ss) { e.strokeStyle = style }
            var arrowEls = [e]
            if let label = s("label"), !label.isEmpty {
                // Label rides the arrow midpoint: a bound text with its own
                // frame centered between the endpoints.
                let size = 13.0
                let lw = Double(label.count) * size * 0.62 + 32   // headroom for the wrap margin
                let lh = size * 1.5
                var t = Element(type: "text",
                                x: (start.x + end.x) / 2 - lw / 2,
                                y: (start.y + end.y) / 2 - lh / 2,
                                width: lw, height: lh,
                                strokeColor: s("color") ?? "#495057")
                t.text = label; t.fontSize = size
                t.textAlign = "center"; t.verticalAlign = "middle"
                t.containerId = e.id
                arrowEls.append(t)
            }
            canvas.agentAdd(arrowEls, select: false)
            if startEl != nil || endEl != nil { canvas.agentRebuildArrow(e.id) }
            return "created \(s("style") ?? "arrow") id=\(e.id)"

        case "create_freedraw":
            guard let raw = args["points"] as? [[Any]], raw.count >= 2 else { return "error: need ≥2 points" }
            let pts = raw.compactMap { p -> [Double]? in
                guard p.count >= 2, let x = (p[0] as? NSNumber)?.doubleValue,
                      let y = (p[1] as? NSNumber)?.doubleValue else { return nil }
                return [x, y]
            }
            guard let first = pts.first else { return "error: bad points" }
            var e = Element(type: "freedraw", x: first[0], y: first[1],
                            strokeColor: s("color") ?? "#1e1e1e")
            e.points = pts.map { [$0[0] - first[0], $0[1] - first[1]] }
            e.simulatePressure = true
            canvas.agentAdd([e], select: false)
            return "created freedraw id=\(e.id)"

        case "create_frame":
            guard let x = d("x"), let y = d("y"), let w = d("width"), let h = d("height") else {
                return "error: missing fields"
            }
            var e = Element(type: "frame", x: x, y: y, width: w, height: h)
            e.text = s("title") ?? "Frame"
            canvas.agentAdd([e], select: false)
            if let ref = s("ref") { refMap[ref] = e.id }
            return "created frame id=\(e.id)"

        case "add_link":
            guard let target = s("target") else { return "error: missing target" }
            guard Self.linkAllowed(target) else {
                return "error: refused to add a link with that scheme (only https, file paths, obsidian, mailto allowed)"
            }
            let center = (d("x") != nil && d("y") != nil)
                ? CGPoint(x: d("x")!, y: d("y")!) : canvas.sceneCenter()
            canvas.addLink(link: target, name: s("name") ?? (target as NSString).lastPathComponent, at: center)
            return "added link to \(target)"

        case "create_cell":
            guard let lang = s("language"), let code = s("code") else { return "error: missing fields" }
            canvas.insertCell(language: lang)
            guard let id = scene.selection.first else { return "error: cell not created" }
            canvas.agentMutate { scene.update(id: id) { $0.text = code } }
            if let ref = s("ref") { refMap[ref] = id }
            return "created \(lang) cell id=\(id) — use run_cell to execute"

        case "run_cell":
            guard let id = realId(s("id")), let e = scene.element(id), e.type == "cell" else {
                return "error: no cell with that id"
            }
            // Executing code the model wrote or chose is the one irreversible,
            // security-sensitive action it can take — gate it behind an explicit
            // user confirmation so prompt-injected content can't silently run
            // code on the user's machine.
            guard Self.confirmRun(language: e.cellLanguage ?? "code", code: e.text ?? "") else {
                return "user declined to run the cell"
            }
            canvas.agentRunCell(id)
            return "cell \(id) started — its output appears on the board under the cell (re-run get_board to read cellOutput)"

        case "run_graph":
            let cells = scene.elements.filter { $0.type == "cell" && !$0.isDeleted }
            guard Self.confirmRun(language: "graph",
                                  code: "Runs all \(cells.count) connected code cells on this board.") else {
                return "user declined to run the graph"
            }
            canvas.runGraph()
            return "graph run started"

        case "create_chart":
            guard let data = s("data"), let type = s("chartType"),
                  let sheet = ChartMaker.parse(data) else { return "error: data didn't parse as a table" }
            let center = (d("x") != nil && d("y") != nil)
                ? CGPoint(x: d("x")!, y: d("y")!) : canvas.sceneCenter()
            let els = ChartMaker.elements(sheet, type: type, center: center)
            canvas.agentAdd(els)
            let cbox = els.dropFirst().reduce(els[0].boundingRect) { $0.union($1.boundingRect) }
            return "created \(type) chart (\(els.count) elements) box=(\(Int(cbox.minX)),\(Int(cbox.minY)) \(Int(cbox.width))×\(Int(cbox.height)))"

        case "create_table":
            guard let data = s("data"), let cells = ChartMaker.cells(data) else {
                return "error: data didn't parse as a table"
            }
            let center = (d("x") != nil && d("y") != nil)
                ? CGPoint(x: d("x")!, y: d("y")!) : canvas.sceneCenter()
            let els = TableMaker.elements(cells, center: center)
            canvas.agentAdd(els)
            let tbox = els.dropFirst().reduce(els[0].boundingRect) { $0.union($1.boundingRect) }
            return "created table (\(cells.count) rows) box=(\(Int(tbox.minX)),\(Int(tbox.minY)) \(Int(tbox.width))×\(Int(tbox.height)))"

        case "list_stencils":
            var lines = StencilLibrary.systemDesign.map { "\($0.id): \($0.name)" }
            lines += controller.customStencils.map { "\($0.id): \($0.name) (user)" }
            lines += ["pill: start/end pill", "curved: curved connector"]
            return lines.joined(separator: "\n")

        case "insert_stencil":
            guard let id = s("id") else { return "error: missing id" }
            canvas.insertStencil(id)
            let ids = Array(scene.selection)
            if let x = d("x"), let y = d("y"), !ids.isEmpty {
                let els = scene.elements.filter { ids.contains($0.id) }
                let box = els.dropFirst().reduce(els[0].boundingRect) { $0.union($1.boundingRect) }
                let dx = x - box.midX, dy = y - box.midY
                canvas.agentMutate {
                    for eid in ids { scene.update(id: eid) { $0.x += dx; $0.y += dy } }
                }
            }
            // Give the stencil's elements a shared group so get_board can
            // collapse it to one entry and the user can move it as a unit.
            let gid = UUID().uuidString
            canvas.agentMutate {
                for eid in ids {
                    scene.update(id: eid) { if $0.groupIds.isEmpty { $0.groupIds = [gid] } }
                }
            }
            // A stencil is several elements; ref points at the group's first so
            // an arrow binds to the component's anchor shape.
            if let ref = s("ref"), let anchor = ids.first { refMap[ref] = anchor }
            let sEls = scene.elements.filter { ids.contains($0.id) }
            let sBox = sEls.isEmpty ? .zero
                : sEls.dropFirst().reduce(sEls[0].boundingRect) { $0.union($1.boundingRect) }
            return "inserted stencil \(id) (\(ids.count) elements, group=\(gid)) box=(\(Int(sBox.minX)),\(Int(sBox.minY)) \(Int(sBox.width))×\(Int(sBox.height)))"

        case "update_elements":
            guard let updates = args["updates"] as? [[String: Any]] else { return "error: missing updates" }
            var changed = 0
            canvas.agentMutate {
                for u in updates {
                    guard let id = realId(u["id"] as? String), scene.element(id) != nil else { continue }
                    scene.update(id: id) { e in
                        if let v = (u["x"] as? NSNumber)?.doubleValue { e.x = v }
                        if let v = (u["y"] as? NSNumber)?.doubleValue { e.y = v }
                        if let v = (u["width"] as? NSNumber)?.doubleValue { e.width = v }
                        if let v = (u["height"] as? NSNumber)?.doubleValue { e.height = v }
                        if let v = u["text"] as? String { e.text = v }
                        if let v = u["strokeColor"] as? String { e.strokeColor = v }
                        if let v = u["backgroundColor"] as? String { e.backgroundColor = v }
                        if let v = u["backgroundGradient"] as? String {
                            e.backgroundGradient = (v.isEmpty || v == "none") ? nil : v
                        }
                        if let v = (u["gradientAngle"] as? NSNumber)?.doubleValue { e.gradientAngle = v }
                        if let v = (u["strokeWidth"] as? NSNumber)?.doubleValue { e.strokeWidth = v }
                        if let v = u["strokeStyle"] as? String, let ss = StrokeStyle(rawValue: v) { e.strokeStyle = ss }
                        if let v = (u["fontSize"] as? NSNumber)?.doubleValue { e.fontSize = v }
                        if let v = (u["angle"] as? NSNumber)?.doubleValue { e.angle = v }
                        if let v = u["locked"] as? Bool { e.locked = v }
                    }
                    changed += 1
                }
            }
            return "updated \(changed) element(s)"

        case "delete_elements":
            guard let ids = args["ids"] as? [String] else { return "error: missing ids" }
            var removed = 0
            canvas.agentMutate {
                for id in ids.compactMap({ realId($0) }) where scene.element(id) != nil {
                    scene.remove(id: id); removed += 1
                }
            }
            return "deleted \(removed) element(s)"

        case "show_user":
            guard let ids = args["ids"] as? [String] else { return "error: missing ids" }
            canvas.agentShow(ids.compactMap { realId($0) })
            return "shown"

        case "boards":
            let action = s("action") ?? ""
            // The app wires the full board-manager (groups, rename, duplicate,
            // close…); the dev harness runs without it and keeps the basics.
            if let manage { return manage(action, args) }
            switch action {
            case "list":
                let names = listBoards()
                let cur = currentBoard()
                return names.enumerated().map { "\($0.offset)\($0.offset == cur ? " (current)" : ""): \($0.element)" }
                    .joined(separator: "\n")
            case "switch":
                guard let i = d("index").map(Int.init), i >= 0, i < listBoards().count else {
                    return "error: bad index"
                }
                switchBoard(i)
                return "switched to board \(i)"
            case "new":
                newBoard()
                return "created new board"
            default:
                return "error: action must be list/switch/new"
            }

        case "list_notes":
            return "vault: \(NotesVault.root.lastPathComponent)\n" + NotesVault.tree(under: s("folder"))

        case "search_notes":
            guard let query = s("query"), !query.isEmpty else { return "error: missing query" }
            let result = NotesVault.search(query, scope: s("folder"))
            var out = result.scope.map { "scope: \($0)\n" }
                ?? "scope: whole vault, filenames only (pass 'folder' to search content)\n"
            out += result.hits.isEmpty
                ? "no notes matched \"\(query)\""
                : result.hits.map { "\($0.relativePath) — \($0.snippet)" }.joined(separator: "\n")
            if result.scope == nil {
                out += "\nsections: " + result.sections.joined(separator: ", ")
            }
            return out

        case "read_note":
            guard let path = s("path"), !path.isEmpty else { return "error: missing path" }
            return NotesVault.read(path) ?? "error: note not found or unreadable: \(path)"

        case "measure_text":
            guard let text = s("text"), !text.isEmpty else { return "error: missing text" }
            let size = CGFloat(d("fontSize") ?? 20)
            let font = Fonts.font(family: 1, size: size)
            let attr = NSAttributedString(string: text, attributes: [.font: font])
            let maxW = CGFloat(d("maxWidth") ?? 100_000)
            let rect = attr.boundingRect(
                with: NSSize(width: maxW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin])
            // Board text uses a 1.25 line height; boundingRect uses the font's
            // natural one — scale so the answer matches what will render.
            let lines = max(1.0, (rect.height / font.boundingRectForFont.height).rounded(.up))
            let h = lines * size * 1.25
            return "size=\(Int(ceil(rect.width)))×\(Int(ceil(h))) (fontSize \(Int(size)), \(Int(lines)) line\(lines > 1 ? "s" : ""))"

        case "render_board":
            var rEls = scene.elements.filter { !$0.isDeleted }
            if let x = d("x"), let y = d("y"), let w = d("width"), let h = d("height") {
                let region = CGRect(x: x, y: y, width: w, height: h)
                rEls = rEls.filter { $0.boundingRect.intersects(region) }
            }
            guard !rEls.isEmpty else { return "error: nothing to render in that region" }
            // Cap output around 4K px on the long edge so files stay readable.
            let bounds = Export.contentBounds(rEls) ?? .zero
            let scale = min(2, 4000 / max(bounds.width, bounds.height, 1))
            guard let data = Export.png(rEls, scale: scale) else { return "error: render failed" }
            let path = NSTemporaryDirectory() + "whitespace-render-\(Int(Date().timeIntervalSince1970 * 1000)).png"
            do { try data.write(to: URL(fileURLWithPath: path)) }
            catch { return "error: could not write PNG: \(error.localizedDescription)" }
            return "rendered \(rEls.count) elements (\(Int(bounds.width))×\(Int(bounds.height)) pt @\(String(format: "%.1f", scale))x) → \(path) — Read this file to see the board"

        case "palette":
            switch s("action") ?? "list" {
            case "add_color":
                guard let v = s("value"), NSColor.excalidraw(v) != nil else {
                    return "error: value must be a hex color like #40c057"
                }
                if !Settings.customColors.contains(v) { Settings.customColors.append(v) }
                return "added \(v) — palette now: \(Settings.customColors.joined(separator: " "))"
            case "add_gradient":
                guard let v = s("value") else { return "error: missing value" }
                let parts = v.split(separator: ">", maxSplits: 1)
                let toParts = parts.count == 2 ? parts[1].split(separator: "@", maxSplits: 1) : []
                guard parts.count == 2, !toParts.isEmpty,
                      NSColor.excalidraw(String(parts[0])) != nil,
                      NSColor.excalidraw(String(toParts[0])) != nil else {
                    return "error: value must be 'fromHex>toHex@angle', e.g. '#a5d8ff>#d0bfff@90'"
                }
                let norm = toParts.count == 2 ? v : v + "@90"
                if !Settings.customGradients.contains(norm) { Settings.customGradients.append(norm) }
                return "added gradient \(norm) — gradients: \(Settings.customGradients.joined(separator: "  "))"
            case "remove":
                guard let v = s("value") else { return "error: missing value" }
                Settings.customColors.removeAll { $0 == v }
                Settings.customGradients.removeAll { $0 == v }
                return "removed \(v)"
            default:
                var out = "built-in: transparent #ffc9c9 #b2f2bb #a5d8ff #ffec99 #d0bfff"
                if !Settings.customColors.isEmpty {
                    out += "\ncustom colors: " + Settings.customColors.joined(separator: " ")
                }
                if !Settings.customGradients.isEmpty {
                    out += "\ncustom gradients: " + Settings.customGradients.joined(separator: "  ")
                }
                return out
            }

        case "create_diagram":
            guard let src = s("source"), !src.isEmpty else { return "error: missing source" }
            let dCenter = (d("x") != nil && d("y") != nil)
                ? CGPoint(x: d("x")!, y: d("y")!) : canvas.sceneCenter()
            do {
                let els = try DiagramLayout.elements(source: src, center: dCenter)
                canvas.agentAdd(els)
                // Only bound arrows get re-routed by the canvas; channel-routed
                // edges carry exact geometry and must keep it.
                for e in els where e.type == "arrow" && e.startBindingId != nil {
                    canvas.agentRebuildArrow(e.id)
                }
                let box = els.dropFirst().reduce(els[0].boundingRect) { $0.union($1.boundingRect) }
                let nodes = els.filter { $0.type != "arrow" && $0.type != "text" && $0.type != "frame" }.count
                let arrows = els.filter { $0.type == "arrow" }.count
                return "created diagram (\(nodes) nodes, \(arrows) edges, \(els.count) elements) box=(\(Int(box.minX)),\(Int(box.minY)) \(Int(box.width))×\(Int(box.height)))"
            } catch let err as DiagramLayout.ParseError {
                return "error: \(err.message)"
            } catch {
                return "error: \(error.localizedDescription)"
            }

        case "import_elements":
            guard let jsonStr = s("elements"), let data = jsonStr.data(using: .utf8) else {
                return "error: missing elements"
            }
            var incoming: [Element]
            do { incoming = try JSONDecoder().decode([Element].self, from: data) }
            catch { return "error: elements didn't decode as an element array — \(error.localizedDescription)" }
            guard !incoming.isEmpty else { return "error: empty element array" }
            // Remap every id (and group token) to fresh ones, preserving all
            // internal references. The caller's ids stay usable as refs.
            var idMap: [String: String] = [:]
            var groupMap: [String: String] = [:]
            for e in incoming { idMap[e.id] = UUID().uuidString }
            for i in incoming.indices {
                var e = incoming[i]
                e.id = idMap[e.id]!
                if let c = e.containerId { e.containerId = idMap[c] ?? c }
                if let f = e.frameId { e.frameId = idMap[f] ?? f }
                if let sb = e.startBindingId { e.startBindingId = idMap[sb] ?? sb }
                if let eb = e.endBindingId { e.endBindingId = idMap[eb] ?? eb }
                e.groupIds = e.groupIds.map { g in
                    if groupMap[g] == nil { groupMap[g] = UUID().uuidString }
                    return groupMap[g]!
                }
                e.boundElements = e.boundElements?.map { .init(id: idMap[$0.id] ?? $0.id, type: $0.type) }
                incoming[i] = e
            }
            for (old, new) in idMap { refMap[old] = new }
            canvas.agentAdd(incoming)
            for e in incoming where e.type == "arrow" && (e.startBindingId != nil || e.endBindingId != nil) {
                canvas.agentRebuildArrow(e.id)
            }
            let iBox = incoming.dropFirst().reduce(incoming[0].boundingRect) { $0.union($1.boundingRect) }
            return "imported \(incoming.count) elements box=(\(Int(iBox.minX)),\(Int(iBox.minY)) \(Int(iBox.width))×\(Int(iBox.height))) — your ids are usable as arrow refs"

        default:
            return "error: unknown tool \(name)"
        }
    }

    /// Live count of undeleted elements — lets the engine skip the snapshot on
    /// an empty board.
    func currentElementCount() -> Int {
        canvas.scene.elements.lazy.filter { !$0.isDeleted }.count
    }

    /// Compact JSON snapshot of the board for the model.
    private func boardJSON(expand: String? = nil) -> String {
        let scene = canvas.scene
        let center = canvas.sceneCenter()
        let live = scene.elements.filter { !$0.isDeleted }

        // Collapse composites (stencils, charts, tables) to one entry per
        // group so their internals don't eat the element cap. Pass `expand`
        // with a group id to open one group up.
        var groupBox: [String: CGRect] = [:]
        var groupCount: [String: Int] = [:]
        var groupKinds: [String: Set<String>] = [:]
        for e in live {
            guard let g = e.groupIds.first, g != expand else { continue }
            groupBox[g] = groupBox[g].map { $0.union(e.boundingRect) } ?? e.boundingRect
            groupCount[g, default: 0] += 1
            groupKinds[g, default: []].insert(e.type)
        }

        var els: [[String: Any]] = []
        var emittedGroups = Set<String>()
        for e in live {
            if els.count >= 150 { break }
            if let g = e.groupIds.first, g != expand {
                guard !emittedGroups.contains(g) else { continue }
                emittedGroups.insert(g)
                let box = groupBox[g] ?? .zero
                els.append([
                    "group": g, "type": "group",
                    "n": groupCount[g] ?? 0,
                    "kinds": groupKinds[g]?.sorted().joined(separator: ",") ?? "",
                    "x": Int(box.minX.rounded()), "y": Int(box.minY.rounded()),
                    "w": Int(box.width.rounded()), "h": Int(box.height.rounded()),
                ])
                continue
            }
            var d: [String: Any] = [
                "id": e.id, "type": e.type,
                "x": Int(e.x.rounded()), "y": Int(e.y.rounded()),
                "w": Int(e.width.rounded()), "h": Int(e.height.rounded()),
            ]
            if let t = e.text, !t.isEmpty { d["text"] = String(t.prefix(200)) }
            if let l = e.link { d["link"] = l }
            if abs(e.angle) > 0.001 { d["angle"] = (e.angle * 100).rounded() / 100 }
            if e.locked { d["locked"] = true }
            if let c = e.containerId { d["labelOf"] = c }
            if let sb = e.startBindingId { d["from"] = sb }
            if let eb = e.endBindingId { d["to"] = eb }
            if let lang = e.cellLanguage { d["language"] = lang }
            if let out = e.cellOutput, !out.isEmpty { d["cellOutput"] = String(out.prefix(500)) }
            if let g = e.backgroundGradient { d["gradient"] = g }
            els.append(d)
        }
        let doc: [String: Any] = [
            "viewportCenter": ["x": Int(center.x), "y": Int(center.y)],
            "selection": Array(scene.selection),
            "elementCount": live.count,
            "elements": els,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: doc)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
