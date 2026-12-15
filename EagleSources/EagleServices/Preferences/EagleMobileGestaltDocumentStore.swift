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
            let originalBytes = try Self.readBoundedData(from: currentURL)
            _ = try Self.decodeMutableDictionary(originalBytes)
            let directory = savedURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let staging = directory.appendingPathComponent(".eagle-gestalt-" + UUID().uuidString)
            defer { try? fileManager.removeItem(at: staging) }
            try originalBytes.write(to: staging, options: .withoutOverwriting)
            guard try Self.readBoundedData(from: staging) == originalBytes else {
                throw CocoaError(.fileWriteUnknown)
            }
            do {
                // A hard link publishes the complete copy without replacing a
                // snapshot another caller may have created in the meantime.
                try fileManager.linkItem(at: staging, to: savedURL)
            } catch {
                guard fileManager.fileExists(atPath: savedURL.path) else { throw error }
            }
        }
        return try Self.loadMutableDictionary(from: savedURL)
    }

    func restorationDraft() throws -> NSMutableDictionary {
        guard fileManager.fileExists(atPath: savedURL.path) else {
            throw "No MobileGestalt file found!"
        }
        return try Self.loadMutableDictionary(from: savedURL)
    }

    /// The original snapshot is shared as-is, including the screen's existing
    /// behavior when the file is missing.
    var originalExportURL: URL { savedURL }

    /// Copies the current filesystem plist to the screen's temporary share URL.
    /// A prior temporary export is removed before copying, as in the old view.
    func exportFilesystemSnapshot(to temporaryURL: URL) throws -> URL {
        if fileManager.fileExists(atPath: temporaryURL.path) {
            try fileManager.removeItem(at: temporaryURL)
        }
        try fileManager.copyItem(at: currentURL, to: temporaryURL)
        return temporaryURL
    }

    /// Serializes the in-memory draft as a binary plist for sharing.
    func exportCurrentDraft(_ document: NSMutableDictionary, to temporaryURL: URL) throws -> URL {
        if fileManager.fileExists(atPath: temporaryURL.path) {
            try fileManager.removeItem(at: temporaryURL)
        }
        let data = try PropertyListSerialization.data(fromPropertyList: document, format: .binary, options: 0)
        try data.write(to: temporaryURL)
        return temporaryURL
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
        try decodeMutableDictionary(readBoundedData(from: url))
    }

    private static func readBoundedData(from url: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attributes[.size] as? NSNumber)?.int64Value,
              size > 0, size <= 16 * 1024 * 1024 else {
            throw "MobileGestalt file is empty or exceeds 16 MB."
        }
        // The source can change after the metadata lookup. Bound the opened
        // regular file itself before decoding or preserving an original.
        let data = try EagleBoundedDownloadedData.read(
            at: url, maximumBytes: 16 * 1024 * 1024
        )
        guard data.count == Int(size) else { throw "MobileGestalt file read was incomplete." }
        return data
    }

    private static func decodeMutableDictionary(_ data: Data) throws -> NSMutableDictionary {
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
