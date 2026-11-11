import Foundation

/// Discovers digit images in an unpacked passcode theme.
nonisolated enum EaglePasscodeImportedImages {
    static func extract(from directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let fileManager = FileManager.default

        guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return result }

        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            guard ext == "png" || ext == "jpg" || ext == "jpeg" else { continue }

            let filename = fileURL.lastPathComponent.lowercased()
            let fullPath = fileURL.path.lowercased()

            if let keyId =
                EaglePasscodeDigitFilename.digit(in: filename) ??
                EaglePasscodeDigitFilename.digit(in: fullPath) {
                if let imageData = try? Data(contentsOf: fileURL) {
                    result[keyId] = imageData
                }
            }
        }

        return result
    }
}
