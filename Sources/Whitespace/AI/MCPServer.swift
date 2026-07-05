import Foundation
import Network

/// An in-process Model Context Protocol server so any MCP client (Claude
/// Desktop, Cursor, …) can operate the LIVE whiteboard. It speaks JSON-RPC 2.0
/// over Streamable HTTP, bound to loopback only and gated by a bearer token.
///
/// It reuses the same BoardTools the in-app assistant uses, minus code
/// execution: run_cell / run_graph are never exposed, so an external model
/// can draw and edit but cannot run code on the user's machine.
///
/// @unchecked Sendable: all mutable state (listener, port) is confined to the
/// private serial `queue`; the handler hop is explicitly to the main actor.
final class MCPServer: @unchecked Sendable {
    /// Tools withheld from external clients: code execution, and planting
    /// runnable code cells (an external model shouldn't leave executable content
    /// a user might later run by hand).
    static let withheld: Set<String> = ["run_cell", "run_graph", "create_cell"]

    private let handler: MCPHandler
    private let token: String
    private let queue = DispatchQueue(label: "com.zachpowers.whitespace.mcp")
    private var listener: NWListener?
    private(set) var port: UInt16 = 0

    /// The URL an MCP client should be pointed at once running.
    var endpoint: String { "http://127.0.0.1:\(port)/mcp" }

    init(handler: MCPHandler, token: String) {
        self.handler = handler
        self.token = token
    }

    /// Start listening on loopback. Tries a few ports so a busy one doesn't
    /// block startup. Returns true on success.
    @discardableResult
    func start(preferredPort: UInt16 = 51737) -> Bool {
        stop()
        for offset in 0..<8 {
            let candidate = preferredPort + UInt16(offset)
            guard let nwPort = NWEndpoint.Port(rawValue: candidate) else { continue }
            let params = NWParameters.tcp
            // Bind specifically to the loopback address. This keeps the server
            // localhost-only AND avoids the macOS "Local Network" permission
            // prompt that binding all interfaces would trigger.
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
            guard let l = try? NWListener(using: params) else { continue }
            l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            // port is set synchronously below; the handler only logs failures
            // (writing port here too would be an unsynchronized cross-thread write).
            l.stateUpdateHandler = { state in
                if case .failed(let e) = state { Log.write("MCP listener failed on \(candidate): \(e)") }
            }
            l.start(queue: queue)
            listener = l
            port = candidate
            return true
        }
        Log.write("MCP: could not bind any port")
        return false
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    var isRunning: Bool { listener != nil }

    // MARK: HTTP

    /// Hard cap on a single request (headers + body). Anything larger is a
    /// malformed/hostile client — drop it rather than grow the buffer unbounded.
    private static let maxRequestBytes = 4 * 1024 * 1024

    private func accept(_ conn: NWConnection) {
        // Loopback-only: drop any connection not originating from localhost.
        guard case let .hostPort(host, _) = conn.endpoint else { conn.cancel(); return }
        let ok: Bool
        switch host {
        case .ipv4(let a): ok = a.isLoopback
        case .ipv6(let a): ok = a.isLoopback
        default: ok = false
        }
        guard ok else { conn.cancel(); return }
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        // Bound total accumulation so a slow/oversized client can't OOM the app.
        guard buffer.count <= Self.maxRequestBytes else { conn.cancel(); return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isDone, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            switch Self.parse(buf) {
            case .incomplete:
                if error == nil, !isDone { self.receive(conn, buffer: buf) } else { conn.cancel() }
            case .request(let method, let auth, let body):
                self.route(conn, method: method, auth: auth, body: body)
            }
        }
    }

    private enum Parsed {
        case incomplete
        case request(method: String, auth: String?, body: Data)
    }

    /// Minimal HTTP/1.1 request parse: request line + headers + Content-Length body.
    private static func parse(_ buf: Data) -> Parsed {
        guard let sep = buf.range(of: Data("\r\n\r\n".utf8)) else { return .incomplete }
        let head = String(decoding: buf[..<sep.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .incomplete }
        let method = requestLine.components(separatedBy: " ").first ?? ""
        var auth: String?
        var contentLength = 0
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("authorization:") {
                auth = line.dropFirst("authorization:".count).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("content-length:") {
                contentLength = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        contentLength = min(max(contentLength, 0), maxRequestBytes)   // don't trust the header
        let body = buf[sep.upperBound...]
        if body.count < contentLength { return .incomplete }
        return .request(method: method, auth: auth, body: Data(body.prefix(contentLength)))
    }

    private func route(_ conn: NWConnection, method: String, auth: String?, body: Data) {
        // CORS preflight for browser-based clients.
        if method == "OPTIONS" { send(conn, status: "204 No Content", json: nil); return }
        guard method == "POST" else { send(conn, status: "405 Method Not Allowed", json: nil); return }
        guard auth == "Bearer \(token)" else { send(conn, status: "401 Unauthorized", json: nil); return }

        Task { @MainActor [weak self] in
            guard let self else { return }
            if let response = self.handler.handle(body) {
                self.send(conn, status: "200 OK", json: response)
            } else {
                // A JSON-RPC notification gets no response body — the MCP spec
                // requires 202 Accepted, not a 200 with an empty object.
                self.send(conn, status: "202 Accepted", json: nil)
            }
        }
    }

    private func send(_ conn: NWConnection, status: String, json: Data?) {
        var header = "HTTP/1.1 \(status)\r\n"
        // Localhost origins only — no wildcard (defense against a web page in the
        // browser reaching this server, though the token is the real gate).
        header += "Access-Control-Allow-Origin: http://127.0.0.1\r\n"
        header += "Access-Control-Allow-Headers: authorization, content-type\r\n"
        header += "Connection: close\r\n"
        if let json, !json.isEmpty {
            header += "Content-Type: application/json\r\n"
            header += "Content-Length: \(json.count)\r\n\r\n"
        } else {
            header += "Content-Length: 0\r\n\r\n"
        }
        var out = Data(header.utf8)
        if let json { out.append(json) }
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }
}

/// The JSON-RPC 2.0 dispatch: initialize / tools/list / tools/call, run against
/// the live BoardTools on the main actor.
@MainActor
final class MCPHandler {
    // Strong ref (no cycle — BoardTools holds canvas/controller unowned): keeps
    // an in-flight request from trapping if the owner ever clears its tools.
    let tools: BoardTools
    init(tools: BoardTools) { self.tools = tools }

    /// Handle one JSON-RPC message. Returns response bytes, or nil for a
    /// notification (no reply expected).
    func handle(_ data: Data) -> Data? {
        guard let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return error(id: nil, code: -32700, message: "parse error")
        }
        let id = msg["id"]
        guard let method = msg["method"] as? String else {
            return error(id: id, code: -32600, message: "invalid request")
        }
        let params = msg["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let version = (params["protocolVersion"] as? String) ?? "2024-11-05"
            return result(id: id, [
                "protocolVersion": version,
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "Whitespace", "version": "0.4"],
            ])
        case "notifications/initialized", "notifications/cancelled":
            return nil   // notifications get no response
        case "ping":
            return result(id: id, [:])
        case "tools/list":
            let defs = BoardTools.definitions
                .filter { !MCPServer.withheld.contains($0.name) }
                .map { ["name": $0.name, "description": $0.description, "inputSchema": $0.schema] }
            return result(id: id, ["tools": defs])
        case "tools/call":
            guard let name = params["name"] as? String, !MCPServer.withheld.contains(name) else {
                return error(id: id, code: -32602, message: "unknown or disabled tool")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let argsJSON = (try? JSONSerialization.data(withJSONObject: args))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            let output = tools.execute(name, argsJSON)
            return result(id: id, [
                "content": [["type": "text", "text": output]],
                "isError": output.hasPrefix("error:"),
            ])
        default:
            return error(id: id, code: -32601, message: "method not found")
        }
    }

    private func result(id: Any?, _ value: [String: Any]) -> Data {
        envelope(["jsonrpc": "2.0", "id": id ?? NSNull(), "result": value])
    }
    private func error(id: Any?, code: Int, message: String) -> Data {
        envelope(["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]])
    }
    private func envelope(_ obj: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
    }
}
