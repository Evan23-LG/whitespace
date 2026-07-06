import CryptoKit
import Foundation

/// The `.excalidraw` file envelope (typed view). Compatibility strategy:
/// the typed model covers what Whitespace edits; everything else a file
/// carries rides along in a `DocumentSidecar` and is re-emitted verbatim on
/// save, so opening a board here never strips fields Excalidraw cares about.
struct ExcalidrawFile: Codable {
    var type: String = "excalidraw"
    var version: Int = 2
    var source: String = "whitespace"
    var elements: [Element]
    var appState: AppStateData = .init()

    struct AppStateData: Codable {
        var viewBackgroundColor: String? = "#ffffff"
        var gridSize: Int? = 20
    }

    enum CodingKeys: String, CodingKey {
        case type, version, source, elements, appState
    }

    init(elements: [Element]) {
        self.elements = elements
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "excalidraw"
        version = (try? c.decode(Int.self, forKey: .version)) ?? 2
        source = (try? c.decode(String.self, forKey: .source)) ?? "unknown"
        elements = (try? c.decode([Element].self, forKey: .elements)) ?? []
        appState = (try? c.decode(AppStateData.self, forKey: .appState)) ?? .init()
    }
}

/// Everything an opened `.excalidraw` carried that the typed model doesn't:
/// per-element unknown fields and the file's full appState. Persisted with the
/// board (workspace.json) so a later save/export hands it all back losslessly.
struct DocumentSidecar: Codable, Equatable {
    /// element id → unknown JSON keys, re-emitted verbatim on save.
    var elementExtras: [String: [String: JSONValue]] = [:]
    /// The source file's full appState (theme, scroll, custom settings…).
    var appState: [String: JSONValue]?

    var isEmpty: Bool { elementExtras.isEmpty && appState == nil }
}

/// A fully loaded `.excalidraw`: the editable elements plus the sidecar.
struct LoadedDocument {
    var elements: [Element]
    var sidecar: DocumentSidecar
}

enum DocumentStore {
    static var defaultURL: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Whitespace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("desktop.excalidraw")
    }

    /// Convenience for callers that only need the elements (legacy autosave
    /// migration, render harnesses).
    static func load(from url: URL) -> [Element] {
        loadFull(from: url).elements
    }

    /// Load a `.excalidraw` losslessly: decode the typed elements, materialize
    /// embedded images (the top-level `files` map) to disk so they render,
    /// translate Excalidraw's arrow bindings into ours, and capture every field
    /// we don't model into the sidecar for re-emission on save.
    static func loadFull(from url: URL) -> LoadedDocument {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(ExcalidrawFile.self, from: data)
        else { return LoadedDocument(elements: [], sidecar: .init()) }
        var elements = file.elements.filter { !$0.isDeleted }
        var sidecar = DocumentSidecar()

        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return LoadedDocument(elements: elements, sidecar: sidecar)
        }
        if let app = root["appState"] as? [String: Any], !app.isEmpty {
            sidecar.appState = JSONValue.dict(app)
        }
        // Embedded images → files on disk (elements render from `link`).
        if let files = root["files"] as? [String: Any], !files.isEmpty {
            elements = materializeImages(elements, files: files)
        }

        // Per-element extras: the raw keys minus whatever the typed element
        // re-encodes. Computed at load time so a field the user later CLEARS
        // in Whitespace isn't resurrected from the original file on save.
        let rawById: [String: [String: Any]] = {
            var out: [String: [String: Any]] = [:]
            for case let raw as [String: Any] in (root["elements"] as? [Any] ?? []) {
                if let id = raw["id"] as? String { out[id] = raw }
            }
            return out
        }()
        let encoder = JSONEncoder()
        for i in elements.indices {
            guard let raw = rawById[elements[i].id] else { continue }
            let encoded = (try? encoder.encode(elements[i]))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            var extras = raw.filter { encoded[$0.key] == nil }
            // Excalidraw's bindings → ours. focus/gap aren't carried (we anchor
            // by center-ray instead); the arrow's drawn points are untouched, so
            // geometry is identical until the shape moves.
            if let sb = extras["startBinding"] as? [String: Any],
               let eid = sb["elementId"] as? String, elements[i].startBindingId == nil {
                elements[i].startBindingId = eid
            }
            if let eb = extras["endBinding"] as? [String: Any],
               let eid = eb["elementId"] as? String, elements[i].endBindingId == nil {
                elements[i].endBindingId = eid
            }
            // Keys we own from here on (regenerated on save from live state):
            extras.removeValue(forKey: "startBinding")
            extras.removeValue(forKey: "endBinding")
            extras.removeValue(forKey: "boundElements")
            if !extras.isEmpty {
                sidecar.elementExtras[elements[i].id] = JSONValue.dict(extras)
            }
        }
        return LoadedDocument(elements: elements, sidecar: sidecar)
    }

    /// Save as `.excalidraw`. With a sidecar, unknown per-element fields and the
    /// original appState are merged back; images are embedded into the `files`
    /// map; bindings and boundElements are emitted in Excalidraw's own shape.
    static func save(_ elements: [Element], to url: URL, sidecar: DocumentSidecar? = nil) {
        let encoder = JSONEncoder()

        // Shape id → boundElements entries, synthesized from live state (arrows
        // bound to shapes + container labels). Excalidraw needs these on the
        // SHAPE or bindings/labels arrive dead.
        var bound: [String: [[String: String]]] = [:]
        func addBound(_ shapeId: String, id: String, type: String) {
            var list = bound[shapeId] ?? []
            guard !list.contains(where: { $0["id"] == id }) else { return }
            list.append(["id": id, "type": type])
            bound[shapeId] = list
        }
        for e in elements {
            if e.type == "arrow" || e.type == "line" {
                if let s = e.startBindingId { addBound(s, id: e.id, type: "arrow") }
                if let t = e.endBindingId { addBound(t, id: e.id, type: "arrow") }
            }
            if e.type == "text", let cid = e.containerId { addBound(cid, id: e.id, type: "text") }
        }

        var files: [String: Any] = [:]
        var dicts: [[String: Any]] = []
        for e in elements {
            guard let data = try? encoder.encode(e),
                  var dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else { continue }

            // Unknown fields from the original file, underneath ours (ours win).
            if let extras = sidecar?.elementExtras[e.id] {
                for (k, v) in extras where dict[k] == nil { dict[k] = v.any }
            }

            // Bindings in Excalidraw's schema. focus 0 = center ray; Excalidraw
            // re-derives the exact anchor on first drag.
            if e.type == "arrow" || e.type == "line" {
                if let s = e.startBindingId {
                    dict["startBinding"] = ["elementId": s, "focus": 0, "gap": 1]
                }
                if let t = e.endBindingId {
                    dict["endBinding"] = ["elementId": t, "focus": 0, "gap": 1]
                }
                dict.removeValue(forKey: "startBindingId")
                dict.removeValue(forKey: "endBindingId")
                dict.removeValue(forKey: "startBindingPoint")
                dict.removeValue(forKey: "endBindingPoint")
            }
            if let entries = bound[e.id] { dict["boundElements"] = entries }

            // Images: embed the bytes as a files-map entry keyed by a stable
            // content hash; drop our local-path link (it's not a hyperlink).
            if e.type == "image" {
                if let path = (e.link?.contains("://") == false ? e.link : nil)
                    .map({ ($0 as NSString).expandingTildeInPath }),
                   let bytes = FileManager.default.contents(atPath: path) {
                    let fileId = e.fileId ?? String(
                        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined().prefix(40))
                    let mime = mimeType(forPath: path)
                    files[fileId] = [
                        "id": fileId,
                        "mimeType": mime,
                        "dataURL": "data:\(mime);base64,\(bytes.base64EncodedString())",
                        "created": Int(Date().timeIntervalSince1970 * 1000),
                    ]
                    dict["fileId"] = fileId
                    dict.removeValue(forKey: "link")
                }
                if dict["status"] == nil { dict["status"] = "saved" }
                if dict["scale"] == nil { dict["scale"] = [1, 1] }
            }
            dicts.append(dict)
        }

        var appState: [String: Any] = sidecar?.appState?.mapValues(\.any)
            ?? ["viewBackgroundColor": "#ffffff", "gridSize": 20]
        if appState["viewBackgroundColor"] == nil { appState["viewBackgroundColor"] = "#ffffff" }

        let root: [String: Any] = [
            "type": "excalidraw",
            "version": 2,
            "source": "whitespace",
            "elements": dicts,
            "appState": appState,
            "files": files,
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: Embedded images

    /// Write each `files`-map image to disk (named by fileId, so re-opening the
    /// same file dedupes) and point its element's `link` at the file — the
    /// renderer draws images from `link`.
    private static func materializeImages(_ elements: [Element], files: [String: Any]) -> [Element] {
        let dir = Workspace.imagesDir
        var cache: [String: String] = [:]   // fileId → local path
        func path(for fileId: String) -> String? {
            if let p = cache[fileId] { return p }
            guard let entry = files[fileId] as? [String: Any],
                  let dataURL = entry["dataURL"] as? String,
                  let comma = dataURL.firstIndex(of: ","),
                  let bytes = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
            else { return nil }
            let ext = dataURL.contains("image/png") ? "png"
                : dataURL.contains("image/jpeg") ? "jpg"
                : dataURL.contains("svg") ? "svg"
                : dataURL.contains("image/gif") ? "gif"
                : dataURL.contains("image/webp") ? "webp" : "png"
            let url = dir.appendingPathComponent("\(fileId).\(ext)")
            if !FileManager.default.fileExists(atPath: url.path) {
                guard (try? bytes.write(to: url, options: .atomic)) != nil else { return nil }
            }
            cache[fileId] = url.path
            return url.path
        }
        return elements.map { e in
            guard e.type == "image", let fid = e.fileId, let p = path(for: fid) else { return e }
            var out = e
            out.link = p
            return out
        }
    }

    private static func mimeType(forPath path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "svg": return "image/svg+xml"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        default: return "image/png"
        }
    }
}
