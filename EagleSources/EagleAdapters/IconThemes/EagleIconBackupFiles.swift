// PNG icon backup and restore extracted from IconThemeManager.swift.
// Original author: see IconThemeManager.swift and project notices.

import Foundation

nonisolated struct EagleIconBackupFiles {
    let directory: URL
    let bundleIdentifier: String
    let version: String

    func backupURL(fileName: String) -> URL {
        directory.appendingPathComponent(bundleIdentifier + "----" + version + "----" + fileName)
    }

    func backedUpURL(fileName: String) -> URL? {
        let fm = FileManager.default
        let newURL = backupURL(fileName: fileName)
        let oldURL = directory.appendingPathComponent(bundleIdentifier + "----" + fileName)

        if fm.fileExists(atPath: newURL.path) {
            return newURL
        } else if fm.fileExists(atPath: oldURL.path) {
            return oldURL
        }
        return nil
    }

    func backup(names: [String], bundleURL: URL) {
        let fm = FileManager.default
        for pngIconPath in names {
            let legacyURL = directory.appendingPathComponent(bundleIdentifier + "----" + pngIconPath)
            let newURL = backupURL(fileName: pngIconPath)
            let sourceURL = bundleURL.appendingPathComponent(pngIconPath)

            guard fm.fileExists(atPath: sourceURL.path) else { continue }
            if fm.fileExists(atPath: newURL.path) {
                continue
            } else if fm.fileExists(atPath: legacyURL.path) {
                try? fm.moveItem(at: legacyURL, to: newURL)
            } else {
                try? fm.copyItem(at: sourceURL, to: newURL)
            }
        }
    }

    func restore(
        names: [String],
        bundleURL: URL,
        write: (String, Data) -> (ok: Bool, message: String)
    ) throws {
        for iconName in names {
            guard let originalURL = backedUpURL(fileName: iconName) else { continue }
            let iconURL = bundleURL.appendingPathComponent(iconName)
            let data = try Data(contentsOf: originalURL)
            let result = write(iconURL.path, data)
            if !result.ok {
                throw NSError(domain: "IconThemer", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(bundleIdentifier): \(result.message)"])
            }
        }
    }
}
