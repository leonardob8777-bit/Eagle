import Darwin
import Foundation

/// Wallet card file operations. The view retains card selection, backup,
/// restore and user confirmation; this boundary keeps the existing local-first
/// reads and writes with VFS fallback.
nonisolated struct EagleWalletCardFileAccess {
    let vfsReady: () -> Bool
    let vfsRead: (_ path: String, _ maximumSize: Int) -> Data?
    let vfsWrite: (_ path: String, _ data: Data) -> Bool

    var vfsFileSize: (String) -> Int64 = { _ in -1 }
    /// A provider with a dedicated, checked file path uses these operations
    /// instead of the legacy local-first write. This prevents an atomic rename
    /// from bypassing its existing-file and descriptor checks.
    var completeRead: ((_ path: String, _ maximumSize: Int) -> Data?)? = nil
    var checkedWrite: ((_ path: String, _ data: Data) -> Bool)? = nil

    func readVFS(path: String, maximumSize: Int) -> Data? {
        guard vfsReady() else { return nil }
        return vfsRead(path, maximumSize)
    }

    func readPreferLocal(path: String, maximumSize: Int) -> Data? {
        if let completeRead { return completeRead(path, maximumSize) }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
            return data.count > maximumSize ? data.prefix(maximumSize) : data
        }
        return readVFS(path: path, maximumSize: maximumSize)
    }

    /// Destructive edits and backups require a full file, never a preview prefix.
    func readCompletePreferLocal(path: String, maximumSize: Int) -> Data? {
        if let completeRead { return completeRead(path, maximumSize) }
        guard maximumSize > 0 else { return nil }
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
