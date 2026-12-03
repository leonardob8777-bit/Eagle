import Foundation

/// Existing SpringBoard Customizer writer and user-requested restart boundary.
struct EagleSpringBoardCustomizerAccess {
    typealias WriteResult = (ok: Bool, message: String)

    let overwrite: (String, Data) -> WriteResult
    let read: (String, Int) -> Data?
    let respring: () -> Void

    func write(_ data: Data, to path: String) -> WriteResult {
        overwrite(path, data)
    }

    func requestRespring() {
        respring()
    }

    func readComplete(_ path: String, maximumSize: Int) -> Data? {
        read(path, maximumSize)
    }

    static let live = legacy(manager: EagleAccessManager.shared)

    static func legacy(manager: EagleAccessManager) -> Self {
        Self(
            overwrite: { manager.overwriteFile(target: $0, data: $1) },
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
            },
            respring: { manager.respring() }
        )
    }
}
