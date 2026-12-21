import CryptoKit
import Darwin
import Foundation

/// A first-copy Card backup location is pinned per canonical Wallet target.
/// The caller classifies the pre-existing Wallet backup using a bounded,
/// generation-checked reader before this type records either location.
nonisolated enum EagleHotd0gCardBackupLocator {
    enum LegacyStatus {
        case valid
        case absent
        case uncertain
    }

    static func canonicalTarget(_ target: String) -> String {
        target.hasPrefix("/var/") ? "/private" + target : target
    }

    static func privatePath(for target: String, root: URL) -> String {
        let canonical = canonicalTarget(target)
        let hash = SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(hash + ".backup").path
    }

    static func resolve(
        target: String, root: URL,
        readLegacy: (_ legacyPath: String) -> LegacyStatus
    ) -> String {
        let canonical = canonicalTarget(target)
        let hash = SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let invalid = "/invalid-eagle-card-backup-selection/" + hash
        let privatePath = Self.privatePath(for: canonical, root: root)
        let legacy = canonical + ".backup"
        guard ensureRoot(root) else { return invalid }
        let choice = root.appendingPathComponent("selection-" + hash)
        var info = stat()
        if Darwin.lstat(choice.path, &info) != 0 {
            guard errno == ENOENT else { return invalid }
            let selection: UInt8
            if Darwin.lstat(privatePath, &info) == 0 || errno != ENOENT {
                selection = 80 // P: even a corrupt private backup cannot become a new original
            } else {
                switch readLegacy(legacy) {
                case .valid: selection = 76 // L
                case .absent: selection = 80
                case .uncertain: return invalid
                }
            }
            let fd = Darwin.open(
                choice.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                S_IRUSR | S_IWUSR
            )
            if fd >= 0 {
                var byte = selection
                let written = withUnsafePointer(to: &byte) { Darwin.write(fd, $0, 1) }
                var info = stat()
                let identified = fstat(fd, &info) == 0 &&
                    info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
                    info.st_nlink == 1
                let owned = identified ? EagleOwnedFileIdentity(info) : nil
                let synced = written == 1 && fsync(fd) == 0
                let closed = Darwin.close(fd) == 0
                guard let owned, synced && closed else {
                    if let owned { _ = owned.removeIfOwned(at: choice) }
                    return invalid
                }
                #if os(iOS)
                do {
                    try FileManager.default.setAttributes(
                        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
                         .posixPermissions: 0o600], ofItemAtPath: choice.path
                    )
                } catch {
                    _ = owned.removeIfOwned(at: choice)
                    return invalid
                }
                #endif
                guard EagleOwnedFileIdentity(regularFileAt: choice) == owned else {
                    return invalid
                }
                let directory = Darwin.open(
                    root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
                )
                guard directory >= 0 else {
                    _ = owned.removeIfOwned(at: choice)
                    return invalid
                }
                let directorySynced = fsync(directory) == 0
                _ = Darwin.close(directory)
                guard directorySynced else {
                    _ = owned.removeIfOwned(at: choice)
                    return invalid
                }
            } else if errno != EEXIST {
                return invalid
            }
        }
        guard let saved = try? EagleBoundedDownloadedData.read(
            at: choice, maximumBytes: 1
        ), saved.count == 1 else { return invalid }
        switch saved[0] {
        case 80: return privatePath
        case 76: return legacy
        default: return invalid
        }
    }

    private static func ensureRoot(_ root: URL) -> Bool {
        let parent = root.deletingLastPathComponent()
        var info = stat()
        guard Darwin.lstat(parent.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
        if Darwin.mkdir(root.path, S_IRWXU) != 0 && errno != EEXIST { return false }
        guard Darwin.lstat(root.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return false }
        return true
    }
}
