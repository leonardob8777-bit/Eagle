import Foundation

/// Whether the system Island was hidden the last time that could be read, for the screen to go on showing it
/// while Eagle is not prepared, when iOS does not let the setting be read. It never decides what is written.
@MainActor
enum EagleHiddenIsland {
    static let key = "eagle.island.systemHidden"

    /// Takes note of the setting as it is now. Where it cannot be read, what was known stays.
    static func remember() {
        let manager = EagleAccessManager.shared, path = fileloc.springboard.rawValue
        guard FileManager.default.fileExists(atPath: path) else {
            // Missing, it has its original value; not prepared, it could be there and not be seen.
            if manager.sbxready { save(false) }
            return
        }
        let stored = manager.getplistvalue(path: path, key: "SBSuppressDynamicIslandCompletely")
        if stored.ok, let value = stored.value as? Bool {
            save(value)
        } else if stored.message.hasPrefix("key ") {
            save(false)
        }
    }

    static func save(_ hidden: Bool) { UserDefaults.standard.set(hidden, forKey: key) }
}
