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

    static func pastePath(item: EagleFileClipboardItem, in directory: String, replacing: Bool) throws -> String {
        let base = (directory as NSString).appendingPathComponent(item.name)
        let destination = replacing ? base : availableCopyPath(base: base)
        try checkCopy(
            item: item,
            destination: destination,
            replacing: replacing,
            recursiveError: .pasteIntoItself
        )
        return destination
    }

    static func replacementPath(item: EagleFileClipboardItem, at destination: String) throws -> String {
        try checkCopy(item: item, destination: destination, replacing: true, recursiveError: .replaceIntoItself)
        return destination
    }

    private static func checkCopy(
        item: EagleFileClipboardItem,
        destination: String,
        replacing: Bool,
        recursiveError: CopyPathError
    ) throws {
        let sourceAttributes = try FileManager.default.attributesOfItem(atPath: item.path)
        let sourceIsDirectory = item.isdir || (sourceAttributes[.type] as? FileAttributeType) == .typeDirectory
        let sourceEntry = entryResolvingParent(item.path)
        let source = sourceEntry.resolvingSymlinksInPath()
        let target = entryResolvingParent(destination).resolvingSymlinksInPath()
        let sourceID = fileIdentifier(source)
        let targetID = fileIdentifier(target)
        if source.path == target.path || sourceID?.isEqual(targetID) == true {
            throw sourceIsDirectory ? recursiveError : CopyPathError.sameItem
        }
        if sourceIsDirectory && isInside(target, directory: source, identifier: sourceID) {
            throw recursiveError
        }
        if replacing &&
            (isInside(sourceEntry, directory: target, identifier: targetID) ||
             isInside(source, directory: target, identifier: targetID)) {
            throw CopyPathError.destinationContainsSource
        }
    }

    private static func entryResolvingParent(_ path: String) -> URL {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard url.path != "/" else { return url }
        // The leaf may be absent or a symlink that must be preserved as an entry.
        return url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent)
    }

    private static func fileIdentifier(_ url: URL) -> NSObject? {
        (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier) as? NSObject
    }

    private static func isInside(_ item: URL, directory: URL, identifier: NSObject?) -> Bool {
        let directoryParts = directory.pathComponents
        let itemParts = item.pathComponents
        if itemParts.count > directoryParts.count && itemParts.starts(with: directoryParts) { return true }
        guard let identifier else { return false }

        // Identity also covers alternate spellings on case-insensitive volumes.
        var parent = item.deletingLastPathComponent()
        while !parent.path.isEmpty && parent.path != "/" {
            if identifier.isEqual(fileIdentifier(parent)) { return true }
            parent.deleteLastPathComponent()
        }
        return false
    }

    private enum CopyPathError: String, LocalizedError {
        case pasteIntoItself = "Cannot paste a folder into itself."
        case replaceIntoItself = "Cannot replace with a folder into itself."
        case sameItem = "Source and destination are the same item."
        case destinationContainsSource = "The destination folder contains the original item."

        var errorDescription: String? { rawValue }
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
