import Foundation

@MainActor
struct EagleIconThemePreferences {
    private enum Key {
        static let selectedThemes = "lara.iconThemes.selectedThemes"
        static let iconOverrides = "lara.iconThemes.iconOverrides"
        static let shape = "eagle.iconThemes.shape"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var selectedThemeNames: [String] {
        get { defaults.stringArray(forKey: Key.selectedThemes) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: Key.selectedThemes) }
    }

    var iconOverrides: [String: String] {
        get { defaults.dictionary(forKey: Key.iconOverrides) as? [String: String] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Key.iconOverrides) }
    }

    var shapeRawValue: String {
        get { defaults.string(forKey: Key.shape) ?? "" }
        nonmutating set { defaults.set(newValue, forKey: Key.shape) }
    }
}
