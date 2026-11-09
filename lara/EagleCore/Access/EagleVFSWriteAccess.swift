import Foundation

/// Mutation stays unavailable until the caller has a verified VFS stage.
/// Native return codes are preserved so the app can report the exact outcome.
nonisolated protocol EagleVFSWriteAccess: Sendable {
    func writeFile(path: String, data: Data) -> Bool
    func overwriteFile(target: String, source: String) -> Int32
    func zeroFile(path: String, entireFile: Bool) -> Int32
}
