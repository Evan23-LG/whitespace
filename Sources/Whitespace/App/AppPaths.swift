import Foundation

/// Both app editions use the original workspace. Tests can still isolate data.
enum AppPaths {
    static let mainBundleID = "com.zachpowers.whitespace"
    static let demoBundleID = "com.zachpowers.whitespace.calendarpreview"

    static var isDemoBuild: Bool {
        Bundle.main.bundleIdentifier == demoBundleID
    }

    static var supportDir: URL {
        if let override = ProcessInfo.processInfo.environment["WS_DATA_DIR"], !override.isEmpty {
            let dir = URL(fileURLWithPath: override, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Whitespace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
