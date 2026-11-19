import Foundation

@MainActor
struct EagleIconThemePreferences {
    private enum Key {
        static let selectedThemes = "eagle.iconThemes.selectedThemes"
        static let iconOverrides = "eagle.iconThemes.iconOverrides"
        static let legacySelectedThemes = "lara.iconThemes.selectedThemes"
        static let legacyIconOverrides = "lara.iconThemes.iconOverrides"
        static let shape = "eagle.iconThemes.shape"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // Migrate each field independently. Empty or malformed current values are
    // authoritative, so clearing a field cannot revive an older choice.
    var selectedThemeNames: [String] {
        get {
            if defaults.object(forKey: Key.selectedThemes) != nil {
                return defaults.stringArray(forKey: Key.selectedThemes) ?? []
            }
            let names = defaults.stringArray(forKey: Key.legacySelectedThemes) ?? []
            defaults.set(names, forKey: Key.selectedThemes)
            return names
        }
        nonmutating set { defaults.set(newValue, forKey: Key.selectedThemes) }
    }

    var iconOverrides: [String: String] {
        get {
            if defaults.object(forKey: Key.iconOverrides) != nil {
                return defaults.dictionary(forKey: Key.iconOverrides) as? [String: String] ?? [:]
            }
            let overrides = defaults.dictionary(forKey: Key.legacyIconOverrides) as? [String: String] ?? [:]
            defaults.set(overrides, forKey: Key.iconOverrides)
            return overrides
        }
        nonmutating set { defaults.set(newValue, forKey: Key.iconOverrides) }
    }

    var shapeRawValue: String {
        get { defaults.string(forKey: Key.shape) ?? "" }
        nonmutating set { defaults.set(newValue, forKey: Key.shape) }
    }
}
