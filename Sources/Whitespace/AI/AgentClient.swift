import Foundation

/// Provider-agnostic chat client for the BYOK assistant. Two wire protocols
/// cover effectively every provider: the Anthropic Messages API, and the
/// OpenAI-compatible chat-completions API (OpenAI, Ollama, OpenRouter, Groq,
/// LM Studio, …). Keys come from the Keychain; Ollama needs none.
enum WireProtocol { case anthropic, openai }

/// One tool the model may call: JSON-Schema parameters in the neutral shape,
/// converted per protocol at request time. (@unchecked: the schema dictionary
/// is built once from literals and never mutated.)
struct AgentToolDef: @unchecked Sendable {
    let name: String
    let description: String
    let schema: [String: Any]   // JSON Schema "object"
}

/// Neutral transcript turn (serialized per protocol on each request).
enum AgentTurn {
    case user(String)
    case assistant(text: String, toolCalls: [AgentToolCall])
    case toolResults([AgentToolResult])
}

struct AgentToolCall {
    let id: String
    let name: String
    let argumentsJSON: String   // raw JSON string of the arguments object
}

struct AgentToolResult {
    let callId: String
    let name: String
    let content: String
}

/// Token accounting for one request (what the provider billed).
struct AgentUsage {
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0

    mutating func add(_ other: AgentUsage) {
        input += other.input; output += other.output
        cacheRead += other.cacheRead; cacheWrite += other.cacheWrite
    }
}

/// One model response: assistant text and/or tool calls to execute.
struct AgentResponse {
    let text: String
    let toolCalls: [AgentToolCall]
    var usage: AgentUsage?
}

struct AgentConfig {
    var wire: WireProtocol
    var baseURL: URL
    var model: String
    var apiKey: String?

    /// Resolve from Settings + Keychain.
    static func current() -> AgentConfig? {
        let provider = Settings.aiProvider
        func url(_ s: String, fallback: String) -> URL { URL(string: s.isEmpty ? fallback : s) ?? URL(string: fallback)! }
        switch provider {
        case "anthropic":
            let model = Settings.aiModel.isEmpty ? "claude-opus-4-8" : Settings.aiModel
            guard let key = KeychainStore.key(for: "anthropic"), !key.isEmpty else { return nil }
            return AgentConfig(wire: .anthropic,
                               baseURL: URL(string: "https://api.anthropic.com")!,
                               model: model, apiKey: key)
        case "openai":
            let model = Settings.aiModel.isEmpty ? "gpt-4o" : Settings.aiModel
            guard let key = KeychainStore.key(for: "openai"), !key.isEmpty else { return nil }
            return AgentConfig(wire: .openai,
                               baseURL: URL(string: "https://api.openai.com/v1")!,
                               model: model, apiKey: key)
        case "ollama":
            let model = Settings.aiModel.isEmpty ? "llama3.1" : Settings.aiModel
            return AgentConfig(wire: .openai,
                               baseURL: url(Settings.aiBaseURL, fallback: "http://localhost:11434/v1"),
                               model: model, apiKey: nil)   // local — no key
        default: // custom
            guard !Settings.aiBaseURL.isEmpty, let base = URL(string: Settings.aiBaseURL) else { return nil }
            let wire: WireProtocol = Settings.aiCustomProtocol == "anthropic" ? .anthropic : .openai
            return AgentConfig(wire: wire, baseURL: base,
                               model: Settings.aiModel,
                               apiKey: KeychainStore.key(for: "custom"))
        }
    }
}

enum AgentError: LocalizedError {
    case notConfigured
    case http(Int, String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return L("No AI provider configured — open the chat settings (gear) and add a provider.")
        case .http(let code, let body):
            return L("Provider returned HTTP %@", String(code)) + ": " + String(body.prefix(300))
        case .badResponse(let why):
            return L("Couldn't parse the provider's response: %@", why)
        }
    }
}

enum AgentClient {
    /// One request→response round trip (non-streaming; local models can be slow,
    /// so the timeout is generous).
    /// Cap the response body so a malicious/misconfigured endpoint can't OOM the
    /// app by streaming an unbounded reply.
    private static let maxResponseBytes = 32 * 1024 * 1024   // 32 MB

    static func complete(config: AgentConfig, system: String, turns: [AgentTurn],
                         tools: [AgentToolDef]) async throws -> AgentResponse {
        // The key is sent as a request header — refuse to transmit it (or any
        // request) in cleartext to a non-loopback host.
        if config.baseURL.scheme?.lowercased() == "http",
           !["localhost", "127.0.0.1", "::1", "[::1]"].contains(config.baseURL.host ?? "") {
            throw AgentError.badResponse("refusing to send credentials over plain HTTP to \(config.baseURL.host ?? "a remote host") — use https://")
        }
        let request = try buildRequest(config: config, system: system, turns: turns, tools: tools)
        let session = URLSession(configuration: {
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 300
            return c
        }())
        // Stream with a hard byte cap instead of buffering the whole body blindly.
        let (bytes, resp) = try await session.bytes(for: request)
        guard let http = resp as? HTTPURLResponse else { throw AgentError.badResponse("no HTTP response") }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > maxResponseBytes {
                throw AgentError.badResponse("provider response exceeded \(maxResponseBytes / 1_048_576) MB — aborting")
            }
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AgentError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try parseResponse(config.wire, data: data)
    }

    // MARK: Request building

    private static func buildRequest(config: AgentConfig, system: String,
                                     turns: [AgentTurn], tools: [AgentToolDef]) throws -> URLRequest {
        var body: [String: Any]
        var url: URL
        switch config.wire {
        case .anthropic:
            url = config.baseURL.appendingPathComponent("v1/messages")
            // Prompt caching: breakpoints after the system prompt, the tool
            // block, and the newest message. The tool loop resends everything
            // each round — cached prefix tokens bill at ~10% of input price.
            var messages = anthropicMessages(turns)
            markLastBlockCached(&messages)
            body = [
                "model": config.model,
                "max_tokens": 8192,
                "system": [["type": "text", "text": system,
                            "cache_control": ["type": "ephemeral"]]],
                "messages": messages,
            ]
            if !tools.isEmpty {
                var defs: [[String: Any]] = tools.map {
                    ["name": $0.name, "description": $0.description, "input_schema": $0.schema]
                }
                defs[defs.count - 1]["cache_control"] = ["type": "ephemeral"]
                body["tools"] = defs
            }
        case .openai:
            url = config.baseURL.appendingPathComponent("chat/completions")
            var messages: [[String: Any]] = [["role": "system", "content": system]]
            messages += openaiMessages(turns)
            body = ["model": config.model, "messages": messages]
            if !tools.isEmpty {
                body["tools"] = tools.map {
                    ["type": "function",
                     "function": ["name": $0.name, "description": $0.description, "parameters": $0.schema]]
                }
            }
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        switch config.wire {
        case .anthropic:
            req.setValue(config.apiKey ?? "", forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openai:
            if let key = config.apiKey, !key.isEmpty {
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// Attach a cache breakpoint to the final content block of the final
    /// message, so each tool-loop round reuses the previous round's prefix.
    private static func markLastBlockCached(_ messages: inout [[String: Any]]) {
        guard let li = messages.indices.last,
              var blocks = messages[li]["content"] as? [[String: Any]],
              let bi = blocks.indices.last else { return }
        blocks[bi]["cache_control"] = ["type": "ephemeral"]
        messages[li]["content"] = blocks
    }

    private static func anthropicMessages(_ turns: [AgentTurn]) -> [[String: Any]] {
        turns.map { turn in
            switch turn {
            case .user(let text):
                // Block form (not a bare string) so cache_control can attach.
                return ["role": "user", "content": [["type": "text", "text": text]]]
            case .assistant(let text, let calls):
                var blocks: [[String: Any]] = []
                if !text.isEmpty { blocks.append(["type": "text", "text": text]) }
                for c in calls {
                    let input = (try? JSONSerialization.jsonObject(with: Data(c.argumentsJSON.utf8))) ?? [:]
                    blocks.append(["type": "tool_use", "id": c.id, "name": c.name, "input": input])
                }
                return ["role": "assistant", "content": blocks]
            case .toolResults(let results):
                let blocks: [[String: Any]] = results.map {
                    ["type": "tool_result", "tool_use_id": $0.callId, "content": $0.content]
                }
                return ["role": "user", "content": blocks]
            }
        }
    }

    private static func openaiMessages(_ turns: [AgentTurn]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for turn in turns {
            switch turn {
            case .user(let text):
                out.append(["role": "user", "content": text])
            case .assistant(let text, let calls):
                var msg: [String: Any] = ["role": "assistant", "content": text]
                if !calls.isEmpty {
                    msg["tool_calls"] = calls.map {
                        ["id": $0.id, "type": "function",
                         "function": ["name": $0.name, "arguments": $0.argumentsJSON]]
                    }
                }
                out.append(msg)
            case .toolResults(let results):
                for r in results {
                    out.append(["role": "tool", "tool_call_id": r.callId, "content": r.content])
                }
            }
        }
        return out
    }

    // MARK: Response parsing

    private static func parseUsage(_ wire: WireProtocol, _ json: [String: Any]) -> AgentUsage? {
        guard let u = json["usage"] as? [String: Any] else { return nil }
        func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
        switch wire {
        case .anthropic:
            return AgentUsage(input: n("input_tokens"), output: n("output_tokens"),
                              cacheRead: n("cache_read_input_tokens"),
                              cacheWrite: n("cache_creation_input_tokens"))
        case .openai:
            return AgentUsage(input: n("prompt_tokens"), output: n("completion_tokens"))
        }
    }

    private static func parseResponse(_ wire: WireProtocol, data: Data) throws -> AgentResponse {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AgentError.badResponse("not a JSON object")
        }
        switch wire {
        case .anthropic:
            guard let content = json["content"] as? [[String: Any]] else {
                throw AgentError.badResponse("missing content")
            }
            var text = ""
            var calls: [AgentToolCall] = []
            for block in content {
                switch block["type"] as? String {
                case "text":
                    text += (block["text"] as? String) ?? ""
                case "tool_use":
                    let input = block["input"] ?? [:]
                    let argsData = (try? JSONSerialization.data(withJSONObject: input)) ?? Data("{}".utf8)
                    calls.append(AgentToolCall(id: (block["id"] as? String) ?? UUID().uuidString,
                                               name: (block["name"] as? String) ?? "",
                                               argumentsJSON: String(data: argsData, encoding: .utf8) ?? "{}"))
                default: break
                }
            }
            return AgentResponse(text: text, toolCalls: calls, usage: parseUsage(wire, json))
        case .openai:
            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else {
                throw AgentError.badResponse("missing choices/message")
            }
            let text = (message["content"] as? String) ?? ""
            var calls: [AgentToolCall] = []
            for tc in (message["tool_calls"] as? [[String: Any]]) ?? [] {
                guard let fn = tc["function"] as? [String: Any] else { continue }
                calls.append(AgentToolCall(id: (tc["id"] as? String) ?? UUID().uuidString,
                                           name: (fn["name"] as? String) ?? "",
                                           argumentsJSON: (fn["arguments"] as? String) ?? "{}"))
            }
            return AgentResponse(text: text, toolCalls: calls, usage: parseUsage(wire, json))
        }
    }
}
