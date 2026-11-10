import Foundation

/// Wallet card file operations. The view retains card selection, backup,
/// restore and user confirmation; this boundary keeps the existing local-first
/// reads and writes with VFS fallback.
@MainActor
struct EagleWalletCardFileAccess {
    let vfsReady: () -> Bool
    let vfsRead: (_ path: String, _ maximumSize: Int) -> Data?
    let vfsWrite: (_ path: String, _ data: Data) -> Bool

    func readVFS(path: String, maximumSize: Int) -> Data? {
        guard vfsReady() else { return nil }
        return vfsRead(path, maximumSize)
    }

    func readPreferLocal(path: String, maximumSize: Int) -> Data? {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
            return data.count > maximumSize ? data.prefix(maximumSize) : data
        }
        return readVFS(path: path, maximumSize: maximumSize)
    }

    func writePreferLocal(path: String, data: Data) -> Bool {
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
    static func legacy(manager: laramgr) -> Self {
        Self(
            vfsReady: { manager.vfsready },
            vfsRead: { path, maximumSize in
                manager.vfsread(path: path, maxSize: maximumSize)
            },
            vfsWrite: { path, data in
                manager.vfsoverwritewithdata(target: path, data: data)
            }
        )
    }
}
