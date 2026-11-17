// File path helpers extracted from FileSystemHelpers.swift and DirectoryView.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleFilePaths {
    static func newItemPath(name: String, in directory: String) throws -> String {
        try unusedPath(name: validatedName(name), in: directory)
    }

    static func renamePath(item: EagleFileItem, to name: String) throws -> String? {
        let name = try validatedName(name)
        guard name != item.name else { return nil }
        return try unusedPath(name: name, in: (item.path as NSString).deletingLastPathComponent)
    }

    private static func validatedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NameError.empty }
        guard !trimmed.contains("/") else { throw NameError.separator }
        return trimmed
    }

    private static func unusedPath(name: String, in directory: String) throws -> String {
        let path = (directory as NSString).appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: path) else { throw NameError.alreadyExists }
        return path
    }

    private enum NameError: LocalizedError {
        case empty
        case separator
        case alreadyExists

        var errorDescription: String? {
            switch self {
            case .empty: "Name cannot be empty."
            case .separator: "Name cannot contain '/'."
            case .alreadyExists: "A file with that name already exists."
            }
        }
    }

    static func recursiveSearch(root: String, query: String) -> [EagleFileItem] {
        let fm = FileManager.default
        var out: [EagleFileItem] = []
        guard let en = fm.enumerator(atPath: root) else { return [] }

        for case let name as String in en {
            let full = (root as NSString).appendingPathComponent(name)
            var isdir = ObjCBool(false)
            fm.fileExists(atPath: full, isDirectory: &isdir)

            if name.localizedCaseInsensitiveContains(query) || full.localizedCaseInsensitiveContains(query) {
                out.append(EagleFileItem(path: full, isdir: isdir.boolValue))
            }
        }

        return out
    }

    static func availableCopyPath(base: String) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: base) { return base }

        let dir = (base as NSString).deletingLastPathComponent
        let file = (base as NSString).lastPathComponent
        let ext = (file as NSString).pathExtension
        let stem = ext.isEmpty ? file : (file as NSString).deletingPathExtension

        var i = 1
        while true {
            let suffix = i == 1 ? " copy" : " copy \(i)"
            let name = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let candidate = (dir as NSString).appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate) {
                return candidate
            }
            i += 1
        }
    }
}
