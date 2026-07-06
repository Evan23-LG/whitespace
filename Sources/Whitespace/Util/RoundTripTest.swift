import Foundation

/// `--test-roundtrip <file.excalidraw>` — the Excalidraw compatibility gate.
/// Loads the fixture through the real open path (DocumentStore.loadFull),
/// saves it back through the real save path, then asserts that everything the
/// original file carried survives: every element key (verbatim), bindings,
/// boundElements, the embedded image bytes, and every appState key. Deleted
/// elements must be dropped. Exits non-zero on any loss.
enum RoundTripTest {
    static func run(_ path: String) {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            if ok { print("  ✓ \(what)") } else { failures.append(what); print("  ✗ \(what)") }
        }

        let inURL = URL(fileURLWithPath: path)
        guard let inData = try? Data(contentsOf: inURL),
              let inRoot = (try? JSONSerialization.jsonObject(with: inData)) as? [String: Any],
              let inElements = inRoot["elements"] as? [[String: Any]] else {
            print("cannot read fixture at \(path)"); exit(1)
        }

        // Real open → real save.
        let doc = DocumentStore.loadFull(from: inURL)
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("roundtrip-\(UUID().uuidString).excalidraw")
        DocumentStore.save(doc.elements, to: outURL, sidecar: doc.sidecar)
        guard let outData = try? Data(contentsOf: outURL),
              let outRoot = (try? JSONSerialization.jsonObject(with: outData)) as? [String: Any],
              let outElements = outRoot["elements"] as? [[String: Any]] else {
            print("saved file unreadable"); exit(1)
        }
        let outById = Dictionary(uniqueKeysWithValues: outElements.compactMap { d in
            (d["id"] as? String).map { ($0, d) }
        })

        print("elements: \(inElements.count) in, \(outElements.count) out")

        // Keys we deliberately own/translate rather than copy verbatim.
        let translated: Set<String> = ["startBinding", "endBinding", "boundElements", "link", "fileId"]

        for raw in inElements {
            guard let id = raw["id"] as? String else { continue }
            if raw["isDeleted"] as? Bool == true {
                check(outById[id] == nil, "\(id): deleted element dropped")
                continue
            }
            guard let saved = outById[id] else {
                check(false, "\(id): element survives"); continue
            }
            // Every original key must come back with an equal value.
            for (key, value) in raw where !translated.contains(key) {
                let same = (saved[key] as AnyObject).isEqual(value as AnyObject)
                check(same, "\(id).\(key) preserved" + (same ? "" : "  (\(value) → \(saved[key] ?? "MISSING"))"))
            }
            // Bindings: elementId must match (focus/gap are re-derived).
            for side in ["startBinding", "endBinding"] {
                if let b = raw[side] as? [String: Any], let target = b["elementId"] as? String {
                    let savedTarget = (saved[side] as? [String: Any])?["elementId"] as? String
                    check(savedTarget == target, "\(id).\(side) → \(target)")
                }
            }
            // boundElements: same {id,type} set (synthesized from live state).
            if let orig = raw["boundElements"] as? [[String: Any]], !orig.isEmpty {
                let want = Set(orig.compactMap { d in
                    (d["id"] as? String).flatMap { i in (d["type"] as? String).map { "\(i)|\($0)" } }
                })
                let got = Set((saved["boundElements"] as? [[String: Any]] ?? []).compactMap { d in
                    (d["id"] as? String).flatMap { i in (d["type"] as? String).map { "\(i)|\($0)" } }
                })
                check(got == want, "\(id).boundElements set equal" + (got == want ? "" : " (\(want) → \(got))"))
            }
            // Images: fileId preserved.
            if raw["type"] as? String == "image", let fid = raw["fileId"] as? String {
                check(saved["fileId"] as? String == fid, "\(id).fileId preserved")
            }
        }

        // files map: image bytes byte-identical after materialize → re-embed.
        let inFiles = inRoot["files"] as? [String: Any] ?? [:]
        let outFiles = outRoot["files"] as? [String: Any] ?? [:]
        for (fid, entry) in inFiles {
            guard let inDataURL = (entry as? [String: Any])?["dataURL"] as? String else { continue }
            let outDataURL = (outFiles[fid] as? [String: Any])?["dataURL"] as? String
            func payload(_ s: String?) -> String? {
                s.flatMap { $0.firstIndex(of: ",").map { i in String(s![s!.index(after: i)...]) } }
            }
            check(payload(outDataURL) == payload(inDataURL), "files[\(fid)] image bytes identical")
        }

        // appState: every original key preserved.
        let inApp = inRoot["appState"] as? [String: Any] ?? [:]
        let outApp = outRoot["appState"] as? [String: Any] ?? [:]
        for (key, value) in inApp {
            check((outApp[key] as AnyObject).isEqual(value as AnyObject), "appState.\(key) preserved")
        }

        try? FileManager.default.removeItem(at: outURL)
        if failures.isEmpty {
            print("ROUNDTRIP PASS")
            exit(0)
        }
        print("ROUNDTRIP FAIL — \(failures.count) losses:")
        failures.forEach { print("  · \($0)") }
        exit(1)
    }
}
