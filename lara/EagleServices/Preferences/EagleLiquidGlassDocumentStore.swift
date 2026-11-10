import Foundation

/// Owns Liquid Glass's current Global Preferences document and the first
/// SavedGlobalPrefs snapshot. The access adapter performs any later write.
struct EagleLiquidGlassDocumentStore {
    let currentURL: URL
    let savedURL: URL
    var fileManager: FileManager = .default

    func loadCurrentPreservingOriginal() throws -> NSMutableDictionary {
        if !fileManager.fileExists(atPath: savedURL.path) {
            try fileManager.copyItem(at: currentURL, to: savedURL)
        }
        // Preserve the existing backup permissions; failure was not fatal.
        chmod(savedURL.path, 0o644)
        return try NSMutableDictionary(contentsOf: currentURL, error: ())
    }

    func restorationDraft() throws -> NSMutableDictionary {
        guard fileManager.fileExists(atPath: savedURL.path) else {
            throw "No Global Prefs file found!"
        }
        return try NSMutableDictionary(contentsOf: savedURL, error: ())
    }
}
