import Foundation

/// Access boundary for the existing Liquid Glass preference writes.
/// The view still owns its backup, draft and user-facing confirmation.
@MainActor
struct EagleLiquidGlassAccess {
    typealias WriteResult = (ok: Bool, message: String)

    let ready: () -> Bool
    let overwrite: (_ path: String, _ data: Data) -> WriteResult
    let read: (_ path: String, _ maximumSize: Int) -> Data?

    var isReady: Bool { ready() }

    func writePreferences(path: String, data: Data) -> WriteResult {
        overwrite(path, data)
    }

    func readCompletePreferences(path: String, maximumSize: Int) -> Data? {
        read(path, maximumSize)
    }

    func writeVerifiedPreferences(
        path: String,
        previous: Data,
        desired: Data,
        maximumSize: Int
    ) -> EagleVerifiedFileTransaction.Outcome {
        EagleVerifiedFileTransaction.run(
            previous: previous,
            desired: desired,
            write: { overwrite(path, $0).ok },
            read: { read(path, maximumSize) }
        )
    }
}

/// Temporary composition bridge. The manager remains the native writer while
/// LiquidGlassView depends only on Eagle's access operations.
extension EagleLiquidGlassAccess {
    static func legacy(manager: EagleAccessManager) -> Self {
        Self(
            ready: { manager.sbxready || manager.vfsready },
            overwrite: { path, data in
                manager.overwriteFile(target: path, data: data, fallback_vfs: true)
            },
            read: { path, maximumSize in
                guard maximumSize > 0 else { return nil }
                if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                   let size = (attributes[.size] as? NSNumber)?.int64Value {
                    guard size > 0, size <= Int64(maximumSize) else { return nil }
                    if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                       data.count == Int(size) { return data }
                }
                let size = manager.vfssize(path: path)
                guard size > 0, size <= Int64(maximumSize),
                      let data = manager.vfsread(path: path, maxSize: maximumSize),
                      data.count == Int(size) else { return nil }
                return data
            }
        )
    }
}
