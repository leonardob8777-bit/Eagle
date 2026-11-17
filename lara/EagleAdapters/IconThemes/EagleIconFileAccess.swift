import Foundation

/// The icon feature receives the existing writer's complete result.
nonisolated struct EagleIconFileAccess {
    typealias WriteResult = (ok: Bool, message: String)

    private let overwrite: (String, Data) -> WriteResult

    init(overwrite: @escaping (String, Data) -> WriteResult) {
        self.overwrite = overwrite
    }

    func write(path: String, data: Data) -> WriteResult {
        overwrite(path, data)
    }
}
