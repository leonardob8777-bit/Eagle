// Local immutable-file preparation extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleLocalFileAttributes {
    static func clearImmutableIfPossible(
        atPath path: String,
        fileManager: FileManager = .default,
        systemMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) {
        guard systemMajorVersion == 16 else { return }
        do {
            try fileManager.setAttributes([.immutable: false], ofItemAtPath: path)
        } catch {
            // Keep the error from the operation that follows this preparation.
        }
    }
}
