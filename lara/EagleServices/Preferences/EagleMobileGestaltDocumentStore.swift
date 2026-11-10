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

    /// Applies the screen's staged artwork values to its mutable document.
    /// The existing CacheExtra and artwork containers retain their identity.
    func prepareApply(
        _ document: NSMutableDictionary,
        productType: String,
        subtype: Int,
        changesName: Bool,
        deviceName: String
    ) throws {
        let cacheExtra = document["CacheExtra"] as? NSMutableDictionary ?? NSMutableDictionary()
        if !productType.isEmpty {
            cacheExtra["h9jDsbgj7xIVeIQ8S3/X3Q"] = productType
        }

        let artwork = cacheExtra["oPeik/9e8lQWMszEjbPzng"] as? NSMutableDictionary ?? NSMutableDictionary()
        artwork["ArtworkDeviceSubType"] = subtype
        if changesName {
            artwork["ArtworkDeviceProductDescription"] = deviceName
        }

        guard let originalExtra = document["CacheExtra"] as? NSMutableDictionary,
              !originalExtra.allKeys.isEmpty else {
            throw "MobileGestalt is not vaild! Please restart the app."
        }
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
