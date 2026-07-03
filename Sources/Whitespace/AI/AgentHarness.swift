import AppKit
import Foundation

/// Dev harness for the BYOK agent. Two modes:
/// `--test-agent-tools <png>` — run scripted tool calls through the real
///   BoardTools executor on an offscreen board and render the result.
/// `--test-agent-live <model> <png>` — full end-to-end against local Ollama:
///   real model, real tool-use loop, real executor, rendered board.
@MainActor
enum AgentHarness {
    private static func makeBoard() -> (Scene, CanvasView, BoardTools) {
        let scene = Scene(elements: [])
        let controller = CanvasController()
        let canvas = CanvasView(frame: NSRect(x: 0, y: 0, width: 1440, height: 840),
                                scene: scene, controller: controller)
        let tools = BoardTools(canvas: canvas, controller: controller,
                               listBoards: { ["Board 1"] }, currentBoard: { 0 },
                               switchBoard: { _ in }, newBoard: {})
        return (scene, canvas, tools)
    }

    private static func render(_ scene: Scene, to path: String) {
        let w = 1440, h = 840
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        ElementRenderer().draw(scene: scene, camera: Camera(), in: ctx)
        if let img = ctx.makeImage(),
           let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }

    private static func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

    /// Scripted executor test — no network.
    static func testTools(out: String) {
        // BoardTools holds the canvas unowned — keep it alive for the whole test.
        let (scene, canvas, tools) = makeBoard()
        defer { withExtendedLifetime(canvas) {} }
        let calls: [(String, String)] = [
            ("create_shape", ##"{"shape":"rectangle","x":300,"y":200,"width":180,"height":90,"label":"API Server","backgroundColor":"#a5d8ff","rounded":true}"##),
            ("create_shape", ##"{"shape":"ellipse","x":700,"y":200,"width":160,"height":90,"label":"Database","backgroundColor":"#b2f2bb"}"##),
            ("create_text", ##"{"text":"Agent-drawn architecture","x":300,"y":110,"fontSize":28}"##),
            ("create_table", ##"{"data":"Service\tLatency\nAPI\t42ms\nDB\t7ms","x":560,"y":520}"##),
            ("create_freedraw", ##"{"points":[[1000,180],[1030,140],[1060,190],[1090,150]],"color":"#e8590c"}"##),
        ]
        var ids: [String] = []
        for (name, args) in calls {
            let result = tools.execute(name, args)
            log("\(name) → \(result)")
            if let r = result.range(of: "id=") { ids.append(String(result[r.upperBound...])) }
        }
        // Bound arrow between the two shapes, then verify via get_board.
        if ids.count >= 2 {
            let arrowArgs = #"{"startElementId":"\#(ids[0])","endElementId":"\#(ids[1])","curved":true}"#
            log("create_arrow → " + tools.execute("create_arrow", arrowArgs))
        }
        let board = tools.execute("get_board", "{}")
        log("get_board → \(board.count) bytes, elements=\(scene.elements.count)")
        let noteHits = tools.execute("search_notes", #"{"query":"baldwin"}"#)
        log("search_notes → \(noteHits.split(separator: "\n").count) hits, first: \(noteHits.split(separator: "\n").first.map(String.init) ?? "none")")
        if let first = noteHits.split(separator: "\n").dropFirst().first?.split(separator: " — ").first {
            let body = tools.execute("read_note", #"{"path":"\#(first)"}"#)
            log("read_note → \(body.count) bytes")
        }
        log(tools.execute("update_elements", ##"{"updates":[{"id":"\##(ids[0])","backgroundColor":"#ffec99"}]}"##))
        render(scene, to: out)
        log("rendered \(out)")
    }

    /// Live end-to-end against Ollama (OpenAI-compatible wire, local, no key).
    static func testLive(model: String, out: String) async {
        let (scene, canvas, tools) = makeBoard()
        defer { withExtendedLifetime(canvas) {} }
        let config = AgentConfig(wire: .openai,
                                 baseURL: URL(string: "http://localhost:11434/v1")!,
                                 model: model, apiKey: nil)
        let system = """
        You are the drawing assistant inside a hand-drawn whiteboard app. You operate the \
        board with tools. Coordinates are scene points, y grows DOWNWARD, (x,y) is top-left. \
        The viewport is about 1440x840 — place content between x 200-1200, y 100-700. \
        Use create_arrow with element ids so connectors bind to shapes. Keep replies short.
        """
        var turns: [AgentTurn] = [.user(
            "Draw a simple 3-tier web architecture: a Client box, an API Server box, and a Database box, left to right, connected with arrows. Use different pastel colors.")]

        for round in 1...10 {
            let response: AgentResponse
            do {
                response = try await AgentClient.complete(config: config, system: system,
                                                          turns: turns, tools: BoardTools.definitions)
            } catch {
                log("LIVE ERROR round \(round): \(error.localizedDescription)")
                return
            }
            if !response.text.isEmpty { log("assistant: \(response.text.prefix(200))") }
            turns.append(.assistant(text: response.text, toolCalls: response.toolCalls))
            if response.toolCalls.isEmpty { break }
            var results: [AgentToolResult] = []
            for call in response.toolCalls {
                let output = tools.execute(call.name, call.argumentsJSON)
                log("  ▸ \(call.name)(\(call.argumentsJSON.prefix(120))) → \(output.prefix(100))")
                results.append(AgentToolResult(callId: call.id, name: call.name, content: output))
            }
            turns.append(.toolResults(results))
        }
        log("final board: \(scene.elements.count) elements")
        render(scene, to: out)
        log("rendered \(out)")
    }
}
