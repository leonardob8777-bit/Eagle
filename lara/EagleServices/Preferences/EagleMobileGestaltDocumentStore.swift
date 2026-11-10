import Foundation

/// Owns MobileGestalt's mutable plist reads and the original SavedGestalt
/// snapshot. The path and backup name are supplied by the existing feature.
struct EagleMobileGestaltDocumentStore {
    let currentURL: URL
    let savedURL: URL
    var fileManager: FileManager = .default

    func loadCurrent() throws -> NSMutableDictionary {
        try Self.loadMutableDictionary(from: currentURL)
    }

    func originalSnapshot() throws -> NSMutableDictionary {
        // Never replace a snapshot that may be the user's only original copy.
        if !fileManager.fileExists(atPath: savedURL.path) {
            try fileManager.copyItem(at: currentURL, to: savedURL)
        }
        return try Self.loadMutableDictionary(from: savedURL)
    }

    func restorationDraft() throws -> NSMutableDictionary {
        guard fileManager.fileExists(atPath: savedURL.path) else {
            throw "No MobileGestalt file found!"
        }
        return try Self.loadMutableDictionary(from: savedURL)
    }

    static func loadMutableDictionary(from url: URL) throws -> NSMutableDictionary {
        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.binary
        let plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [.mutableContainersAndLeaves],
            format: &format
        )
        guard let dict = plist as? NSMutableDictionary else {
            throw "Property list root is not a dictionary."
        }
        return dict
    }
}
