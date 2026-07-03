import Foundation
import SwiftUI

/// One rendered chat entry (user text, assistant text, tool activity, error).
struct ChatEntry: Identifiable, Equatable {
    enum Kind: Equatable { case user, assistant, tool, error }
    let id = UUID()
    let kind: Kind
    var text: String
}

/// Drives the chat: keeps the transcript, runs the request → tool → request
/// loop against whatever provider is configured, executes tools on the board.
@MainActor
final class AgentEngine: ObservableObject {
    @Published var entries: [ChatEntry] = []
    @Published var busy = false
    @Published var statusLine: String?
    /// Human-readable token bill for the last completed run.
    @Published var lastUsage: String?

    var tools: BoardTools?
    private var turns: [AgentTurn] = []
    private var task: Task<Void, Never>?
    private let maxToolRounds = 48

    private var systemPrompt: String {
        """
        You are the drawing assistant inside Whitespace, a hand-drawn (Excalidraw-style) \
        whiteboard that lives on the user's macOS desktop. You operate the board with tools.

        ROLE. Before drawing, step into the role of whoever would architect what was asked: \
        a systems architect for infrastructure, a UX designer for flows, an analyst for data, \
        a teacher for explanations. Design the diagram the way that expert would.

        SPEC FIRST, THEN ACT IMMEDIATELY. Open your first reply with a 3–6 line design spec, \
        and include your first batch of tool calls IN THE SAME RESPONSE — never spend a \
        whole turn on prose alone: \
        what you'll draw, the layout direction, and WHY each visual choice — e.g. "ellipses \
        for actors/start-end, rectangles for services, diamonds for decisions, dashed lines \
        for async or optional paths, solid arrows for direct dependencies, blue = client \
        tier, green = data tier." Then execute it. Visual vocabulary available: shapes \
        rectangle/ellipse/diamond (rounded: true softens rectangles), strokeStyle solid/\
        dashed/dotted, arrows bound to element ids (curved: true for organic flow), lines \
        for undirected association, frames to group a zone with a title.

        BATCH YOUR TOOL CALLS. Issue many tool calls in a single response — all the shapes \
        in one turn, then all the arrows in the next (arrows need the returned shape ids). \
        One call at a time wastes rounds and can cut the drawing off before the connectors.

        FLOWCHARTS ARE CONNECTED. Every node in a flowchart or diagram must be linked with \
        an arrow (directed) or line (undirected) bound to element ids — never leave nodes \
        floating. Choose the connector geometry deliberately and say why in your spec: \
        bend "straight" for short direct hops, "curved" for organic flows or to avoid \
        crossings, "elbow" (right-angle) for structured diagrams — org charts, system \
        architecture, anything grid-aligned. Pick ONE geometry per diagram and stay \
        consistent.

        LIBRARY FIRST. For systems/infra diagrams call list_stencils and prefer the built-in \
        components (load balancer, CDN, DNS, cache, message queue, relational/document/graph \
        DBs, object storage, app cluster, auth, web/mobile client…) over hand-drawn boxes — \
        they look better and read instantly. Charts → create_chart, tabular data → \
        create_table, runnable code → create_cell (+ run_cell).

        USER CONTEXT. When the request references the user's notes, projects, companies, \
        plans, or anything personal, call search_notes / read_note (their Obsidian vault: \
        Daily journal, Projects, Knowledge, Life) and ground the diagram in what you find.

        CANVAS. Coordinates: scene points, y grows DOWNWARD, (x,y) is an element's top-left \
        corner. A fresh board snapshot (viewport center, selection, elements) is attached \
        to every user message — do NOT call get_board first; only call it to re-check after \
        your own edits. Place new content near the viewport center. Typical shapes are \
        120–220 points wide; leave 60+ points between shapes so arrows breathe. Give shapes \
        labels rather than separate text; finish with show_user. Pastel fills: #a5d8ff \
        blue, #b2f2bb green, #ffc9c9 red, #ffec99 yellow, #d0bfff violet.

        Keep prose replies short — the spec plus the board is the deliverable.
        """
    }

    /// Element ids the next send should be scoped to (set by "Ask AI" on a selection).
    @Published var pendingSelection: [String] = []

    func send(_ text: String) {
        guard !busy else { return }
        entries.append(ChatEntry(kind: .user, text: text))
        var message = text
        if !pendingSelection.isEmpty {
            message += "\n\n(The user has selected these elements on the board: "
                + pendingSelection.joined(separator: ", ")
                + ". The request is about them.)"
            pendingSelection = []
        }
        // Attach the board snapshot so the model can act on the first round
        // instead of spending a full request on get_board.
        if let board = tools?.execute("get_board", "{}") {
            message += "\n\n<board_snapshot>\n\(board)\n</board_snapshot>"
        }
        turns.append(.user(message))
        busy = true
        statusLine = "thinking…"
        task = Task { [weak self] in
            await self?.runLoop()
        }
    }

    func cancel() {
        task?.cancel()
        busy = false
        statusLine = nil
    }

    func clear() {
        cancel()
        entries.removeAll()
        turns.removeAll()
    }

    /// Cap transcript growth: every request re-bills the whole history, so an
    /// endless session gets expensive even with caching. Cut at a user-turn
    /// boundary so tool_use/tool_result pairs stay intact.
    private func trimHistory() {
        let cap = 40
        guard turns.count > cap else { return }
        var idx = turns.count - cap
        while idx < turns.count {
            if case .user = turns[idx] { break }
            idx += 1
        }
        if idx > 0, idx < turns.count { turns.removeFirst(idx) }
    }

    private func runLoop() async {
        defer { busy = false; statusLine = nil }
        guard let config = AgentConfig.current() else {
            entries.append(ChatEntry(kind: .error, text: AgentError.notConfigured.localizedDescription))
            return
        }
        trimHistory()
        var usage = AgentUsage()
        defer {
            if usage.input + usage.output + usage.cacheRead > 0 {
                func k(_ n: Int) -> String {
                    n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)"
                }
                lastUsage = "\(k(usage.input + usage.cacheRead + usage.cacheWrite)) in"
                    + (usage.cacheRead > 0 ? " (\(k(usage.cacheRead)) cached)" : "")
                    + " · \(k(usage.output)) out"
            }
        }
        for _ in 0..<maxToolRounds {
            if Task.isCancelled { return }
            let response: AgentResponse
            do {
                response = try await AgentClient.complete(
                    config: config, system: systemPrompt, turns: turns,
                    tools: BoardTools.definitions)
            } catch {
                entries.append(ChatEntry(kind: .error, text: error.localizedDescription))
                // Drop the dangling user turn context is still fine — keep transcript.
                return
            }
            if let u = response.usage { usage.add(u) }
            if Task.isCancelled { return }

            turns.append(.assistant(text: response.text, toolCalls: response.toolCalls))
            if !response.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                entries.append(ChatEntry(kind: .assistant, text: response.text))
            }
            guard !response.toolCalls.isEmpty else { return }   // done

            var results: [AgentToolResult] = []
            for call in response.toolCalls {
                statusLine = "▸ \(call.name)"
                entries.append(ChatEntry(kind: .tool, text: call.name))
                let output = tools?.execute(call.name, call.argumentsJSON) ?? "error: board unavailable"
                results.append(AgentToolResult(callId: call.id, name: call.name, content: output))
            }
            turns.append(.toolResults(results))
            statusLine = "thinking…"
        }
        entries.append(ChatEntry(kind: .error, text: "Stopped after \(maxToolRounds) tool rounds."))
    }
}
