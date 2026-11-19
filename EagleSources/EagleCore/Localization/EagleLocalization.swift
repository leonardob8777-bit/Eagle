import Foundation

nonisolated enum EagleLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case spanish = "es"
    case chinese = "zh-Hans"
    case russian = "ru"
    case vietnamese = "vi"

    static let storageKey = "eagle.interfaceLanguage"
    private static let legacyStorageKey = "lara.interfaceLanguage"

    static func resolve(defaults: UserDefaults) -> Self {
        let key = defaults.object(forKey: storageKey) == nil ? legacyStorageKey : storageKey
        return defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .english
    }

    static func migratePreference(defaults: UserDefaults) {
        guard defaults.object(forKey: storageKey) == nil else { return }
        let rawValue = defaults.string(forKey: legacyStorageKey) ?? Self.english.rawValue
        defaults.set(rawValue, forKey: storageKey)
    }

    var id: String { rawValue }

    var locale: Locale {
        Locale(identifier: rawValue)
    }

    var displayName: String {
        switch self {
        case .english: return "English"
        case .spanish: return "Español"
        case .chinese: return "简体中文"
        case .russian: return "Русский"
        case .vietnamese: return "Tiếng Việt"
        }
    }

    var shortName: String {
        switch self {
        case .english: return "EN"
        case .spanish: return "ES"
        case .chinese: return "中文"
        case .russian: return "RU"
        case .vietnamese: return "VI"
        }
    }
}

nonisolated enum EagleLocalization {
    static var language: EagleLanguage {
        EagleLanguage.resolve(defaults: .standard)
    }

    /// Chinese text for an English string, installed by the app at launch (the table lives outside
    /// the core module). Until then, Chinese falls back to English.
    nonisolated(unsafe) static var chineseText: (String) -> String = { $0 }
    /// Russian and Vietnamese, installed the same way.
    nonisolated(unsafe) static var russianText: (String) -> String = { $0 }
    nonisolated(unsafe) static var vietnameseText: (String) -> String = { $0 }

    static func text(en: String, es: String) -> String {
        switch language {
        case .spanish: return es
        case .chinese: return chineseText(en)
        case .russian: return russianText(en)
        case .vietnamese: return vietnameseText(en)
        case .english: return en
        }
    }

    static func localized(_ key: String) -> String {
        if language == .spanish {
            return key
        }
        guard
            let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
            let bundle = Bundle(path: path)
        else {
            return key
        }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}
