import Darwin
import Foundation

/// A passive guard for direct Passcode's first backup. A Styles original
/// record is evidence of prior Styles work, not proof of a factory image.
nonisolated enum EaglePasscodeStyleOriginalPresence: Sendable, Equatable {
    case absent
    case present
    case uncertain

    private static let marker = Data("EagleStyleRecoveryStorage/1\n".utf8)

    static func scan(
        applicationSupportDirectory: URL = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
    ) -> Self {
        do {
            guard try isDirectory(applicationSupportDirectory) else { return .absent }
            let eagleDirectory = applicationSupportDirectory.appendingPathComponent(
                "EagleCompleteStyles", isDirectory: true
            )
            let legacyDirectory = applicationSupportDirectory.appendingPathComponent(
                "LaraCompleteStyles", isDirectory: true
            )
            let directory: URL
            if try isDirectory(eagleDirectory) {
                directory = eagleDirectory
                // Eagle is authoritative once imported. Lara files remain
                // after both migration and a later successful Restore.
                let markerURL = directory.appendingPathComponent("StorageVersion")
                var markerInfo = stat()
                guard Darwin.lstat(markerURL.path, &markerInfo) == 0,
                      markerInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                      markerInfo.st_nlink == 1,
                      markerInfo.st_size == Int64(marker.count),
                      try EagleBoundedDownloadedData.read(
                        at: markerURL, maximumBytes: marker.count
                      ) == marker else { return .uncertain }
            } else if try isDirectory(legacyDirectory) {
                directory = legacyDirectory
            } else {
                return .absent
            }
            let original = directory.appendingPathComponent("OriginalPasscode.plist")
            var info = stat()
            if Darwin.lstat(original.path, &info) != 0 {
                if errno == ENOENT { return .absent }
                return .uncertain
            }
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_nlink == 1, info.st_size > 0 else { return .uncertain }
            return .present
        } catch {
            return .uncertain
        }
    }

    private static func isDirectory(_ url: URL) throws -> Bool {
        var info = stat()
        if Darwin.lstat(url.path, &info) != 0 {
            if errno == ENOENT { return false }
            throw CocoaError(.fileReadUnknown)
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileReadUnknown)
        }
        return true
    }
}
