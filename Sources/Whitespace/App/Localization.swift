import Foundation
import Combine

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en", chinese = "zh-Hans", japanese = "ja", korean = "ko"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .english: return "English"
        case .chinese: return "简体中文"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    static var preferred: AppLanguage {
        if let saved = UserDefaults.standard.string(forKey: "interfaceLanguage"),
           let language = AppLanguage(rawValue: saved) { return language }
        return systemLanguage
    }

    private static let systemLanguage: AppLanguage = {
        switch Locale.preferredLanguages.first?.prefix(2) {
        case "zh": return .chinese
        case "ja": return .japanese
        case "ko": return .korean
        default: return .english
        }
    }()
}

final class Localization: ObservableObject {
    @MainActor static let shared = Localization()
    static let changed = Notification.Name("WhitespaceLanguageChanged")
    @Published var language = AppLanguage.preferred {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "interfaceLanguage")
            NotificationCenter.default.post(name: Self.changed, object: nil)
        }
    }

    private static let translations: [String: [String: String]] = {
        let url = Bundle.main.url(forResource: "Translations", withExtension: "json")
            ?? URL(fileURLWithPath: "Resources/Translations.json")
        guard let data = try? Data(contentsOf: url),
              let strings = try? JSONDecoder().decode([String: [String: String]].self, from: data)
        else { return [:] }
        return strings
    }()

    static func text(_ english: String, in language: AppLanguage) -> String {
        if language == .english { return english }
        return translations[english]?[language.rawValue] ?? english
    }
}

func L(_ english: String) -> String {
    Localization.text(english, in: AppLanguage.preferred)
}

func L(_ english: String, _ value: String) -> String {
    L(english).replacingOccurrences(of: "%@", with: value)
}
