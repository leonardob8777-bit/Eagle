import Foundation

@MainActor
struct EagleActiveStyleStorage {
    struct Selection {
        let name: String?
        let packID: String?
        let visualPackID: String?
    }

    private enum Key {
        static let selection = "eagle.completeStyles.selection"
        static let legacyPack = "lara.completeStyles.activePack"
        static let legacyName = "lara.completeStyles.activeName"
        static let legacyVisualPack = "lara.completeStyles.activeVisualPack"
    }

    private enum Field {
        static let name = "name"
        static let packID = "packID"
        static let visualPackID = "visualPackID"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load() -> Selection {
        let values = storedValues()
        let packID = values[Field.packID]
        let name = values[Field.name]
        let visualPackID = values[Field.visualPackID]

        if name == nil,
           let packID,
           let pack = CompleteStylePack.all.first(where: { $0.id == packID }) {
            return Selection(
                name: EagleLocalization.localized(pack.name),
                packID: packID,
                visualPackID: pack.id
            )
        }
        return Selection(name: name, packID: packID, visualPackID: visualPackID)
    }

    func save(name: String?, packID: String?, visualPackID: String?) {
        // An empty dictionary records an explicit clear and prevents legacy
        // selections from returning when this storage is created again.
        defaults.set(
            Self.values(name: name, packID: packID, visualPackID: visualPackID),
            forKey: Key.selection
        )
    }

    private func storedValues() -> [String: String] {
        if defaults.object(forKey: Key.selection) != nil {
            // A current value is authoritative, including an empty or malformed
            // one. Reading it must not overwrite it or revive an old selection.
            return (defaults.dictionary(forKey: Key.selection) ?? [:])
                .compactMapValues { $0 as? String }
        }

        // Import raw fields before deriving a localized display name, so later
        // language changes still resolve inferred names in the current language.
        let values = Self.values(
            name: defaults.string(forKey: Key.legacyName),
            packID: defaults.string(forKey: Key.legacyPack),
            visualPackID: defaults.string(forKey: Key.legacyVisualPack)
        )
        defaults.set(values, forKey: Key.selection)
        return values
    }

    private static func values(
        name: String?, packID: String?, visualPackID: String?
    ) -> [String: String] {
        [Field.name: name, Field.packID: packID, Field.visualPackID: visualPackID]
            .compactMapValues { $0 }
    }
}
