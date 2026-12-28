import Foundation

/// Serializes native VFS entry points used by Swift. A recursive lock permits
/// an adapter to compose size and read under the same reservation. Mutation
/// generations let a chunked export reject interleaved Eagle writes without
/// blocking the main thread for the duration of a large copy.
nonisolated enum EagleVFSOperationGate {
    private final class State: @unchecked Sendable {
        let lock = NSRecursiveLock()
        var mutationGeneration: UInt64 = 0
    }

    private static let state = State()

    static func withLock<T>(_ operation: () throws -> T) rethrows -> T {
        state.lock.lock()
        defer { state.lock.unlock() }
        return try operation()
    }

    /// UI identity checks must not wait behind a long native operation.
    /// A nil result means that the body was not entered.
    static func tryWithLock<T>(_ operation: () throws -> T) rethrows -> T? {
        guard state.lock.try() else { return nil }
        defer { state.lock.unlock() }
        return try operation()
    }

    static func withMutation<T>(_ operation: () throws -> T) rethrows -> T {
        try withLock {
            // Even a failed native attempt invalidates an in-progress export;
            // the caller cannot prove that no bytes changed before failure.
            state.mutationGeneration &+= 1
            return try operation()
        }
    }

    static func mutationGeneration() -> UInt64 {
        withLock { state.mutationGeneration }
    }

    static func isUnchanged(since generation: UInt64) -> Bool {
        withLock { state.mutationGeneration == generation }
    }
}
