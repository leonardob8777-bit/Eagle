// Local mutations extracted from DirectoryView.swift and FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleLocalFileChanges {
    static func remove(
        at path: String,
        fileManager: FileManager = .default,
        systemMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) throws {
        EagleLocalFileAttributes.clearImmutableIfPossible(
            atPath: path, fileManager: fileManager, systemMajorVersion: systemMajorVersion
        )
        try fileManager.removeItem(atPath: path)
    }

    static func rename(
        item: EagleFileItem,
        to name: String,
        fileManager: FileManager = .default,
        prepareSource: (String) -> Void = { _ in }
    ) throws -> Bool {
        guard let destination = try EagleFilePaths.renamePath(item: item, to: name) else { return false }
        prepareSource(item.path)
        try fileManager.moveItem(atPath: item.path, toPath: destination)
        return true
    }

    static func createFolder(name: String, in directory: String, fileManager: FileManager = .default) throws {
        let destination = try EagleFilePaths.newItemPath(name: name, in: directory)
        try fileManager.createDirectory(atPath: destination, withIntermediateDirectories: false, attributes: nil)
    }

    static func createFile(
        name: String,
        in directory: String,
        text: String,
        fileManager: FileManager = .default
    ) throws {
        let path = try EagleFilePaths.newItemPath(name: name, in: directory)
        let destination = URL(fileURLWithPath: path)
        let staging = try EagleFileStagingDirectory.create(
            beside: destination, prefix: ".eagle-create-", fileManager: fileManager
        )
        defer { try? fileManager.removeItem(at: staging) }

        let draft = staging.appendingPathComponent("file")
        try Data(text.utf8).write(to: draft, options: .atomic)
        try fileManager.moveItem(at: draft, to: destination)
    }
}
