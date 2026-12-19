import Foundation
import Security

/// API keys live in the login Keychain — never in UserDefaults or on disk.
/// One entry per provider id ("anthropic", "openai", "custom", …).
enum KeychainStore {
    /// One namespace per app identity. A dev / demo build (different bundle id,
    /// ad-hoc signed) must not read the installed app's items: macOS treats it
    /// as a different app and pops a login-keychain password prompt.
    static let service: String = {
        let base = "com.zachpowers.whitespace.ai"
        if AppPaths.isDemoBuild { return base + ".demo" }
        let id = Bundle.main.bundleIdentifier ?? ""
        return (id.isEmpty || id == "com.zachpowers.whitespace") ? base : base + "." + id
    }()

    // Demo builds never touch the system Keychain at all. Their ad-hoc code
    // signature changes on every rebuild, so any item one run created would
    // make the next run pop a login-keychain password prompt (and block
    // launch). Secrets for the demo live in memory only.
    private static let memoryLock = NSLock()
    nonisolated(unsafe) private static var memory: [String: String] = [:]

    static func key(for provider: String) -> String? {
        if AppPaths.isDemoBuild {
            memoryLock.lock(); defer { memoryLock.unlock() }
            return memory[provider]
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func setKey(_ key: String, for provider: String) -> Bool {
        if AppPaths.isDemoBuild {
            memoryLock.lock(); defer { memoryLock.unlock() }
            memory[provider] = key.isEmpty ? nil : key
            return true
        }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider,
        ]
        SecItemDelete(base as CFDictionary)
        guard !key.isEmpty else { return true }   // empty = remove
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
