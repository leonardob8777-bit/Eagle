import Foundation

nonisolated struct EagleVFSDirectoryEntry: Sendable {
    let name: String
    let isDirectory: Bool
}

nonisolated enum EagleVFSListResult: Sendable {
    case listed([EagleVFSDirectoryEntry])
    case failed(Int32)
}

/// Read operations require a verified VFS stage. The caller enforces that
/// gate; the engine owns the native implementation and its result decoding.
nonisolated protocol EagleVFSReadAccess: Sendable {
    func listDirectory(path: String) -> EagleVFSListResult
    func readFile(path: String, maxSize: Int) -> Data?
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data?
    func fileSize(path: String) -> Int64
}
