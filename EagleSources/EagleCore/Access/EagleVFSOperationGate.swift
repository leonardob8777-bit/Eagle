import Foundation

/// Serializes native VFS entry points used by Swift. A recursive lock permits
/// an adapter to compose size and read under the same reservation. It does not
/// make a multi-chunk export atomic against other VFS clients.
nonisolated enum EagleVFSOperationGate {
    private static let lock = NSRecursiveLock()

    static func withLock<T>(_ operation: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try operation()
    }
}
