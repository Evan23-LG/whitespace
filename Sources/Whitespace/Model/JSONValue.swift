import Foundation

/// A JSON tree that survives Codable round-trips verbatim. Used to carry the
/// parts of a `.excalidraw` file our typed model doesn't understand (unknown
/// element fields, appState) through the workspace so nothing is lost between
/// opening a file in Whitespace and handing it back to Excalidraw.
enum JSONValue: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    /// Build from a `JSONSerialization` value (NSNumber/NSString/NSArray/…).
    init?(any: Any) {
        switch any {
        case is NSNull: self = .null
        case let n as NSNumber:
            // NSNumber carrying a boolean must stay a boolean, not 0/1.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) }
            else { self = .number(n.doubleValue) }
        case let s as String: self = .string(s)
        case let a as [Any]:
            var out: [JSONValue] = []
            for v in a { guard let j = JSONValue(any: v) else { return nil }; out.append(j) }
            self = .array(out)
        case let d as [String: Any]:
            var out: [String: JSONValue] = [:]
            for (k, v) in d { guard let j = JSONValue(any: v) else { return nil }; out[k] = j }
            self = .object(out)
        default: return nil
        }
    }

    /// Back to a `JSONSerialization`-compatible value.
    var any: Any {
        switch self {
        case .string(let s): return s
        case .number(let n):
            // Re-emit integral numbers as Int so "version": 42 doesn't become 42.0.
            if n.truncatingRemainder(dividingBy: 1) == 0,
               n >= Double(Int.min), n <= Double(Int.max) {
                return Int(n)
            }
            return n
        case .bool(let b): return b
        case .null: return NSNull()
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }

    /// Convert a raw `[String: Any]` (from JSONSerialization) into a typed map,
    /// dropping any values that aren't valid JSON.
    static func dict(_ raw: [String: Any]) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for (k, v) in raw { if let j = JSONValue(any: v) { out[k] = j } }
        return out
    }
}
