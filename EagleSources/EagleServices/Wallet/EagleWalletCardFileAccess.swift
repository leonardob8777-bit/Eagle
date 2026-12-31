import Darwin
import Foundation

/// Wallet card file operations. The view retains card selection, backup,
/// restore and user confirmation; this boundary keeps the existing local-first
/// reads and writes with VFS fallback.
nonisolated struct EagleWalletCardFileAccess {
    struct FileIdentity: Codable, Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
    }

    let vfsReady: () -> Bool
    let vfsRead: (_ path: String, _ maximumSize: Int) -> Data?
    let vfsWrite: (_ path: String, _ data: Data) -> Bool

    var vfsFileSize: (String) -> Int64 = { _ in -1 }
    /// A provider with a dedicated, checked file path uses these operations
    /// instead of the legacy local-first write. This prevents an atomic rename
    /// from bypassing its existing-file and descriptor checks.
    var completeRead: ((_ path: String, _ maximumSize: Int) -> Data?)? = nil
    var checkedWrite: ((_ path: String, _ data: Data) -> Bool)? = nil
    /// The scoped provider returns the identity of an existing, non-linked
    /// regular file. A local descriptor is used for the legacy Card route.
    var checkedIdentity: ((_ path: String) -> FileIdentity?)? = nil
    var readExistingAllowEmpty: ((_ path: String, _ maximumSize: Int,
                                  _ expected: FileIdentity) -> Data?)? = nil
    var writeExistingMatchingIdentity: ((_ path: String, _ data: Data,
                                         _ expected: FileIdentity,
                                         _ allowEmptyTarget: Bool) -> Bool)? = nil
    /// A captured Wallet context can reserve its existing provider session for
    /// each complete file action, including the local-first path.
    var beginAccess: ((_ path: String, _ writing: Bool) -> Bool)? = nil
    var endAccess: (() -> Void)? = nil

    func identity(path: String) -> FileIdentity? {
        guard beginAccess?(path, false) ?? true else { return nil }
        defer { endAccess?() }
        if let checkedIdentity { return checkedIdentity(path) }
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }
        var opened = stat()
        var named = stat()
        guard fstat(fd, &opened) == 0, Darwin.lstat(path, &named) == 0,
              opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              named.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              opened.st_dev == named.st_dev, opened.st_ino == named.st_ino,
              opened.st_nlink == 1, opened.st_size >= 0 else { return nil }
        return FileIdentity(device: UInt64(opened.st_dev), inode: UInt64(opened.st_ino))
    }

    func readVFS(path: String, maximumSize: Int) -> Data? {
        guard beginAccess?(path, false) ?? true else { return nil }
        defer { endAccess?() }
        guard vfsReady() else { return nil }
        return vfsRead(path, maximumSize)
    }

    func readPreferLocal(path: String, maximumSize: Int) -> Data? {
        guard beginAccess?(path, false) ?? true else { return nil }
        defer { endAccess?() }
        if let completeRead { return completeRead(path, maximumSize) }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
            return data.count > maximumSize ? data.prefix(maximumSize) : data
        }
        return readVFS(path: path, maximumSize: maximumSize)
    }

    /// Destructive edits and backups require a full file, never a preview prefix.
    func readCompletePreferLocal(path: String, maximumSize: Int) -> Data? {
        guard beginAccess?(path, false) ?? true else { return nil }
        defer { endAccess?() }
        guard maximumSize > 0 else { return nil }
        if let completeRead {
            guard let data = completeRead(path, maximumSize),
                  !data.isEmpty, data.count <= maximumSize else { return nil }
            return data
        }
        var localInfo = stat()
        if Darwin.lstat(path, &localInfo) == 0 {
            // Never follow a local link or accept a directory as card artwork.
            // A present oversized file must not be retried through VFS.
            guard localInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  localInfo.st_size > 0,
                  localInfo.st_size <= Int64(maximumSize) else { return nil }
            if let data = try? EagleBoundedDownloadedData.read(
                at: URL(fileURLWithPath: path), maximumBytes: maximumSize
            ), data.count == Int(localInfo.st_size) {
                return data
            }
        }
        guard vfsReady() else { return nil }
        let size = vfsFileSize(path)
        guard size > 0, size <= Int64(maximumSize),
              let data = vfsRead(path, maximumSize), data.count == Int(size) else { return nil }
        return data
    }

    func writePreferLocal(path: String, data: Data) -> Bool {
        guard beginAccess?(path, true) ?? true else { return false }
        defer { endAccess?() }
        if let checkedWrite { return checkedWrite(path, data) }
        do {
            print("(card) writing to \(path)")
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        } catch {
            guard vfsReady() else { return false }
            return vfsWrite(path, data)
        }
    }
}

/// Temporary bridge for the current native VFS operations. It captures the
/// supplied manager rather than consulting a global singleton.
extension EagleWalletCardFileAccess {
    @MainActor
    static func legacy(manager: EagleAccessManager) -> Self {
        Self(
            vfsReady: { manager.vfsready },
            vfsRead: { path, maximumSize in
                manager.vfsread(path: path, maxSize: maximumSize)
            },
            vfsWrite: { path, data in
                manager.vfsoverwritewithdata(target: path, data: data)
            },
            vfsFileSize: { manager.vfssize(path: $0) }
        )
    }
}
