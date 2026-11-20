import Foundation

struct EagleFontRepositorySettings {
    nonisolated static let bundledURL = "eagle-fonts://bundled"

    static let current = EagleFontRepositorySettings(
        preferencesKey: "fontrepos",
        defaultURL: bundledURL
    )

    let preferencesKey: String
    let defaultURL: String

    func load(from defaults: UserDefaults) -> [String] {
        if let storedData = defaults.data(forKey: preferencesKey),
           let urls = try? JSONDecoder().decode([String].self, from: storedData),
           !urls.isEmpty {
            return urls
        }
        return [defaultURL]
    }

    func save(_ urls: [String], to defaults: UserDefaults) {
        if let encoded = try? JSONEncoder().encode(urls) {
            defaults.set(encoded, forKey: preferencesKey)
        }
    }

    func isDefault(_ url: String) -> Bool {
        url == defaultURL
    }
}
