import Foundation

/// Read-only access to the user's Obsidian vault (~/Notes) so the agent can
/// pull personal context when a request references the user's notes/projects.
///
/// Search is deterministically ROUTED before anything is read: the query is
/// matched against the vault's own section names (top-level folders plus one
/// level under Projects/ and Knowledge/), and only the routed section gets a
/// content scan. Unrouted queries fall back to a vault-wide *filename* match —
/// content of 1,300 notes is never grepped blind, so the agent can't bog
/// itself down ingesting everything.
enum NotesVault {
    /// The vault the assistant reads. Defaults to ~/Notes, but the app points it
    /// at the board's connected Obsidian vault when one is bound, so the AI works
    /// against the same vault the sidebar shows. Only ever set/read on the main
    /// actor (AppDelegate + BoardTools), so the mutation is safe.
    nonisolated(unsafe) static var root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Notes")

    /// Never searched or read (config, VCS, templates).
    private static let excluded: Set<String> = [".obsidian", ".git", "_template", "Resources"]
    /// Bulk-export folders whose contents are too heavy to scan — filename
    /// matches still surface them.
    private static let filenameOnly: Set<String> = ["Clippings", "cards"]

    private static let maxResults = 20
    private static let maxScanFiles = 500              // per routed section
    private static let maxGrepFileBytes = 262_144      // skip content-scan of huge files
    private static let maxNoteBytes = 16_000           // cap what goes back to the model

    struct Hit {
        let relativePath: String
        let snippet: String
    }

    struct SearchResult {
        let scope: String?      // section actually searched; nil = whole-vault filename pass
        let hits: [Hit]
        let sections: [String]  // routing menu, included when no route matched
    }

    /// Routable sections, discovered from the vault itself: every top-level
    /// folder, plus one level deep under the big trees (Projects, Knowledge).
    static func sections() -> [String] {
        let fm = FileManager.default
        func dirs(in url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                          options: .skipsHiddenFiles)) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        }
        var out: [String] = []
        for top in dirs(in: root) where !excluded.contains(top.lastPathComponent) {
            let name = top.lastPathComponent
            out.append(name)
            if ["Projects", "Knowledge"].contains(name) {
                out += dirs(in: top).map { "\(name)/\($0.lastPathComponent)" }
            }
        }
        return out.sorted()
    }

    /// An indented listing of the vault under `folder` (root if nil) so the
    /// agent can review the actual file structure and decide where to look —
    /// bounded in depth and entries so it never dumps a 1,300-note vault.
    static func tree(under folder: String? = nil, maxDepth: Int = 2, maxEntries: Int = 200) -> String {
        let fm = FileManager.default
        let base = root.resolvingSymlinksInPath()
        var start = base
        if let folder {
            // Contain to the vault — reject "../" escapes and symlinks out.
            let candidate = root.appendingPathComponent(folder).resolvingSymlinksInPath()
            guard candidate.path == base.path || candidate.path.hasPrefix(base.path + "/") else {
                return "error: folder is outside the vault"
            }
            start = candidate
        }
        guard fm.fileExists(atPath: start.path) else { return "no such folder: \(folder ?? "/")" }
        var lines: [String] = []
        var count = 0
        func walk(_ dir: URL, depth: Int) {
            guard depth <= maxDepth, count < maxEntries else { return }
            let items = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                       options: .skipsHiddenFiles)) ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for url in items where count < maxEntries {
                let name = url.lastPathComponent
                if excluded.contains(name) { continue }
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if !isDir && url.pathExtension != "md" { continue }
                lines.append(String(repeating: "  ", count: depth) + name + (isDir ? "/" : ""))
                count += 1
                if isDir { walk(url, depth: depth + 1) }
            }
        }
        walk(start, depth: 0)
        if count >= maxEntries { lines.append("… (truncated — narrow with a folder)") }
        return lines.isEmpty ? "empty" : lines.joined(separator: "\n")
    }

    /// Deterministic router: date/journal phrasing → Daily; otherwise the
    /// section whose name shares the most tokens with the query (deeper
    /// sections win ties). nil = no confident route.
    static func route(for query: String) -> String? {
        let q = query.lowercased()
        if q.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil
            || ["daily note", "journal", "today's note", "yesterday"].contains(where: q.contains) {
            return "Daily"
        }
        let qTokens = Set(q.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        var best: (section: String, score: Int)?
        for section in sections() {
            let sTokens = section.lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            let matched = sTokens.filter { qTokens.contains($0) && $0.count > 2 }.count
            guard matched > 0 else { continue }
            let score = matched * 2 + (section.contains("/") ? 1 : 0)
            if score > (best?.score ?? 0) { best = (section, score) }
        }
        return best?.section
    }

    /// Routed search. Explicit `scope` (from the model) overrides the router.
    static func search(_ query: String, scope explicitScope: String? = nil) -> SearchResult {
        let allSections = sections()
        var scope = explicitScope?.trimmingCharacters(in: .whitespaces)
        if let s = scope, s.isEmpty || !allSections.contains(where: { s == $0 || s.hasPrefix($0 + "/") }) {
            scope = nil
        }
        if scope == nil { scope = route(for: query) }

        let q = query.lowercased()
        let terms = q.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !terms.isEmpty else { return SearchResult(scope: scope, hits: [], sections: allSections) }

        let base = scope.map { root.appendingPathComponent($0) } ?? root
        guard let walker = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: [.fileSizeKey]) else {
            return SearchResult(scope: scope, hits: [], sections: allSections)
        }

        var nameHits: [Hit] = []
        var contentHits: [Hit] = []
        var scanned = 0
        for case let url as URL in walker {
            let parts = url.pathComponents.dropFirst(root.pathComponents.count)
            if let top = parts.first, excluded.contains(top) { walker.skipDescendants(); continue }
            guard url.pathExtension == "md" else { continue }
            let rel = parts.joined(separator: "/")

            if terms.allSatisfy({ rel.lowercased().contains($0) }) {
                nameHits.append(Hit(relativePath: rel, snippet: "(filename match)"))
                if nameHits.count >= maxResults { break }
                continue
            }
            // Content scan only inside a routed section, and bounded.
            guard scope != nil else { continue }
            if let top = parts.first, filenameOnly.contains(top) { continue }
            guard contentHits.count < maxResults, scanned < maxScanFiles,
                  let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size < maxGrepFileBytes,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scanned += 1
            let lower = text.lowercased()
            guard terms.allSatisfy({ lower.contains($0) }) else { continue }
            let line = text.split(separator: "\n")
                .first { $0.lowercased().contains(terms[0]) }
                .map { String($0.prefix(160)) } ?? ""
            contentHits.append(Hit(relativePath: rel, snippet: line))
        }
        return SearchResult(scope: scope,
                            hits: Array((nameHits + contentHits).prefix(maxResults)),
                            sections: allSections)
    }

    /// Read one note by vault-relative path; rejects paths outside the vault.
    static func read(_ relativePath: String) -> String? {
        // Resolve symlinks on BOTH sides before the containment check — a
        // symlink inside the vault could otherwise point read() at any file.
        let url = root.appendingPathComponent(relativePath).resolvingSymlinksInPath()
        let base = root.resolvingSymlinksInPath()
        guard url.path.hasPrefix(base.path + "/"),
              !url.pathComponents.contains(where: { excluded.contains($0) }),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        if text.utf8.count <= maxNoteBytes { return text }
        return String(text.prefix(maxNoteBytes)) + "\n…[truncated — note is larger]"
    }
}
