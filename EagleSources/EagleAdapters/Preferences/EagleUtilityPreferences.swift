import Foundation

/// Persistent UI values only; importing these values does not grant access.
nonisolated enum EagleUtilityPreferences {
    static let issuedTokenKey = "eagle.sbx.issuedToken"
    static let pendingIconFixupKey = "eagle.iconThemes.pendingFixup"

    private static let legacyIssuedTokenKey = "lara.sbx.issuedToken"
    private static let legacyPendingIconFixupKey = "lara.iconThemes.pendingFixup"

    static func issuedToken(defaults: UserDefaults) -> String {
        let key = defaults.object(forKey: issuedTokenKey) == nil ? legacyIssuedTokenKey : issuedTokenKey
        return defaults.string(forKey: key) ?? ""
    }

    static func migrateIssuedToken(defaults: UserDefaults) {
        guard defaults.object(forKey: issuedTokenKey) == nil else { return }
        defaults.set(issuedToken(defaults: defaults), forKey: issuedTokenKey)
    }

    static func migratePendingIconFixup(defaults: UserDefaults) {
        guard defaults.object(forKey: pendingIconFixupKey) == nil else { return }
        defaults.set(defaults.bool(forKey: legacyPendingIconFixupKey), forKey: pendingIconFixupKey)
    }
}
