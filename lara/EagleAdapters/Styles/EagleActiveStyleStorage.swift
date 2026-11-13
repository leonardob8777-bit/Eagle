import Foundation

@MainActor
struct EagleActiveStyleStorage {
    struct Selection {
        let name: String?
        let packID: String?
        let visualPackID: String?
    }

    private let defaults: UserDefaults
    private let packKey = "lara.completeStyles.activePack"
    private let nameKey = "lara.completeStyles.activeName"
    private let visualPackKey = "lara.completeStyles.activeVisualPack"

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load() -> Selection {
        let packID = defaults.string(forKey: packKey)
        let name = defaults.string(forKey: nameKey)
        let visualPackID = defaults.string(forKey: visualPackKey)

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
        set(name, forKey: nameKey)
        set(packID, forKey: packKey)
        set(visualPackID, forKey: visualPackKey)
    }

    private func set(_ value: String?, forKey key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
