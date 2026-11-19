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

    static let live = EaglePasscodeFileAccess(
        read: { path, maximumSize in
            (try? Data(
                contentsOf: URL(fileURLWithPath: path),
                options: .mappedIfSafe
            )) ?? EagleAccessManager.shared.vfsread(path: path, maxSize: maximumSize)
        },
        write: { path, data in
            let result = EagleAccessManager.shared.lara_overwritefile(
                target: path,
                data: data
            )
            return EaglePasscodeWriteResult(
                ok: result.ok,
                message: result.message
            )
        }
    )
}
