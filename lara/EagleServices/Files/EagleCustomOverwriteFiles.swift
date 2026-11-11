import Foundation

/// Local file preparation for Custom Overwrite, independent of the native writer.
nonisolated enum EagleCustomOverwriteFiles {
    struct ImportedSource {
        let path: String
        let name: String
    }

    static func validatedTargetPath(_ target: String) -> String? {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let normalized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        guard normalized != "/",
              !normalized.contains("/../"),
              !normalized.hasSuffix("/..") else {
            return nil
        }
        return normalized
    }

    static func sourceExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    static func importSource(
        _ url: URL,
        directory: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    ) throws -> ImportedSource {
        let fm = FileManager.default
        let dest = directory.appendingPathComponent("customwrite-\(UUID().uuidString)")
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: url, to: dest)
        return ImportedSource(path: dest.path, name: url.lastPathComponent)
    }
}
