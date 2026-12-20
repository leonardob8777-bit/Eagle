import Foundation

struct EaglePasscodeWriteResult: Equatable {
    let ok: Bool
    let message: String
}

/// File boundary for passcode themes. The feature owns backup, verification
/// and rollback decisions; this service selects the existing local/VFS access
/// path without exposing the inherited manager to that logic.
struct EaglePasscodeFileAccess {
    let read: (_ path: String, _ maximumSize: Int) -> Data?
    let write: (_ path: String, _ data: Data) -> EaglePasscodeWriteResult

    /// Bind both file operations to the same prepared DarkSword session. An
    /// additional provider must supply its own complete read/write boundary.
    static func darkSword(manager: EagleAccessManager) -> EaglePasscodeFileAccess {
        EaglePasscodeFileAccess(read: { path, maximumSize in
            guard maximumSize > 0 else { return nil }
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
               let size = (attributes[.size] as? NSNumber)?.int64Value {
                guard size > 0, size <= Int64(maximumSize) else { return nil }
                if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                    guard data.count == Int(size) else { return nil }
                    return data
                }
            }
            let size = manager.vfssize(path: path)
            guard size > 0, size <= Int64(maximumSize),
                  let data = manager.vfsread(path: path, maxSize: maximumSize),
                  data.count == Int(size) else { return nil }
            return data
        },
        write: { path, data in
            let result = manager.overwriteFile(
                target: path,
                data: data
            )
            return EaglePasscodeWriteResult(
                ok: result.ok,
                message: result.message
            )
        })
    }

    static let live = darkSword(manager: .shared)
}
