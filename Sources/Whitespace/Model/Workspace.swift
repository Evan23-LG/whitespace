import Foundation

/// One named whiteboard (a tab).
struct BoardDoc: Codable, Identifiable {
    var id: String
    var name: String
    var elements: [Element]
    /// Folder of a connected Obsidian vault, if the user bound one to this board.
    var vaultPath: String?
    /// Saved viewport (pan/zoom) so each tab keeps where you were looking.
    var viewX: Double?
    var viewY: Double?
    var zoom: Double?
    /// Board-browser rail: the group this board belongs to (nil = ungrouped).
    var groupId: String?
    /// Last time this board's contents changed (ms epoch), for "Recent" sorting.
    var modified: Double?
    /// Lossless `.excalidraw` interop: unknown fields + appState captured when
    /// this board was opened from a file, re-emitted verbatim on save/export.
    var sidecar: DocumentSidecar?

    init(id: String = UUID().uuidString, name: String, elements: [Element] = [], vaultPath: String? = nil) {
        self.id = id; self.name = name; self.elements = elements; self.vaultPath = vaultPath
    }

    // Decode newer fields if present so older workspaces still load.
    enum CodingKeys: String, CodingKey {
        case id, name, elements, vaultPath, viewX, viewY, zoom, groupId, modified, sidecar
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        elements = try c.decode([Element].self, forKey: .elements)
        vaultPath = try c.decodeIfPresent(String.self, forKey: .vaultPath)
        viewX = try c.decodeIfPresent(Double.self, forKey: .viewX)
        viewY = try c.decodeIfPresent(Double.self, forKey: .viewY)
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom)
        groupId = try c.decodeIfPresent(String.self, forKey: .groupId)
        modified = try c.decodeIfPresent(Double.self, forKey: .modified)
        sidecar = try? c.decodeIfPresent(DocumentSidecar.self, forKey: .sidecar)
    }
}

/// A named, collapsible folder in the board-browser rail (one level deep).
struct BoardGroup: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var collapsed: Bool

    init(id: String = UUID().uuidString, name: String, collapsed: Bool = false) {
        self.id = id; self.name = name; self.collapsed = collapsed
    }

    enum CodingKeys: String, CodingKey { case id, name, collapsed }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        collapsed = (try? c.decodeIfPresent(Bool.self, forKey: .collapsed)) ?? false
    }
}

/// Persisted set of boards (tabs) + which one is active, plus rail groups.
/// Stored as a single JSON file alongside the legacy single-document autosave.
struct WorkspaceData: Codable {
    var boards: [BoardDoc]
    var current: Int
    var groups: [BoardGroup]

    init(boards: [BoardDoc], current: Int, groups: [BoardGroup] = []) {
        self.boards = boards; self.current = current; self.groups = groups
    }

    enum CodingKeys: String, CodingKey { case boards, current, groups }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        boards = try c.decode([BoardDoc].self, forKey: .boards)
        current = try c.decode(Int.self, forKey: .current)
        // Deliberately lenient (try? not try): a malformed groups array must
        // lose only the grouping — propagating would fail the whole decode and
        // Workspace.load would fall back to legacy migration, dropping every
        // board. Same leniency philosophy as Element's decoder.
        groups = (try? c.decodeIfPresent([BoardGroup].self, forKey: .groups)) ?? []
    }
}

enum Workspace {
    static var url: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Whitespace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("workspace.json")
    }

    /// Directory for generated/imported images (QR codes, drops), under the app support folder.
    static var imagesDir: URL {
        let dir = url.deletingLastPathComponent().appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Load boards, migrating the legacy single document if no workspace exists.
    static func load() -> WorkspaceData {
        if let data = try? Data(contentsOf: url),
           let ws = try? JSONDecoder().decode(WorkspaceData.self, from: data),
           !ws.boards.isEmpty {
            return WorkspaceData(boards: ws.boards,
                                 current: min(max(ws.current, 0), ws.boards.count - 1),
                                 groups: ws.groups)
        }
        // Migrate legacy desktop.excalidraw into the first board.
        let legacy = DocumentStore.load(from: DocumentStore.defaultURL)
        return WorkspaceData(boards: [BoardDoc(name: "\(L("Board")) 1", elements: legacy)], current: 0)
    }

    static func save(_ ws: WorkspaceData) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(ws) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
