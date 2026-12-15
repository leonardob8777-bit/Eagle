import Foundation

/// Production binds each browser call to the native Prepare generation captured
/// before dispatch. Injected engines in file-browser fixtures omit this lease.
nonisolated struct EagleFileBrowserReadReservation: Sendable {
    let generation: UInt64
    let begin: @Sendable (UInt64) -> Bool
    let end: @Sendable () -> Void
}

/// The selected engine and its readiness are captured on the main actor before
/// a file browser read starts. Engines and native reservation callbacks are
/// Sendable; manager state is not.
nonisolated struct EagleFileBrowserReadSnapshot: Sendable {
    let engine: any EagleVFSReadAccess
    let isVFSReady: Bool
    let nativeReservation: EagleFileBrowserReadReservation?

    init(
        engine: any EagleVFSReadAccess,
        isVFSReady: Bool,
        nativeReservation: EagleFileBrowserReadReservation? = nil
    ) {
        self.engine = engine
        self.isVFSReady = isVFSReady
        self.nativeReservation = nativeReservation
    }

    /// Injected fixture engines do not have a native reservation. Production
    /// snapshots have one whenever VFS readiness is published.
    private func withVFSRead<T>(failure: T, operation: () -> T) -> T {
        guard isVFSReady else { return failure }
        guard nativeReservation != nil else { return operation() }
        return withCurrentNativeSession(failure: failure, operation: operation)
    }

    /// Keep the captured native session reserved for one synchronous action.
    /// Unlike fixture reads, a VFS Save must fail without a reservation.
    func withCurrentNativeSession<T>(failure: T, operation: () -> T) -> T {
        guard isVFSReady else { return failure }
        return withCapturedNativeSession(failure: failure, operation: operation)
    }

    /// APFS permission edits can operate in sandbox mode without VFS ready,
    /// but must still use the native generation captured with the shown row.
    func withCapturedNativeSession<T>(failure: T, operation: () -> T) -> T {
        guard let nativeReservation else { return failure }
        guard nativeReservation.begin(nativeReservation.generation) else { return failure }
        defer { nativeReservation.end() }
        // The selected adapter may take its own ordinary lease. The outer
        // generation-bound reservation prevents Prepare until it returns.
        return operation()
    }

    func listDirectory(path: String) -> EagleVFSListResult {
        withVFSRead(failure: .failed(-1)) { engine.listDirectory(path: path) }
    }

    func readFile(path: String, maxSize: Int) -> Data? {
        withVFSRead(failure: nil) { engine.readFile(path: path, maxSize: maxSize) }
    }

    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        withVFSRead(failure: nil) { engine.readFileChunk(path: path, count: count, offset: offset) }
    }

    func fileSize(path: String) -> Int64 {
        withVFSRead(failure: -1) { engine.fileSize(path: path) }
    }
}

/// A single browser queue prevents overlapping file reads and directory walks
/// from competing for the selected VFS session. Other VFS clients are separate.
nonisolated enum EagleFileBrowserReadWorker {
    static let queue = DispatchQueue(label: "com.eagle.file-browser.read", qos: .userInitiated)
}

/// The lock protects only cancellation. Every operation is owned by a view or
/// store on the main actor, while its worker may check the flag off actor.
nonisolated final class EagleFileBrowserReadTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}
