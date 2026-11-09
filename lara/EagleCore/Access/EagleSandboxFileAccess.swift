import Foundation

nonisolated protocol EagleSandboxFileAccess: Sendable {
    func overwrite(path: String, data: Data) -> (ok: Bool, message: String)
}
