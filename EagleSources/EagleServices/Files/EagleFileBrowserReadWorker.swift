import Foundation

/// The selected engine and its readiness are captured on the main actor before
/// a file browser read starts. Engines are Sendable; manager state is not.
nonisolated struct EagleFileBrowserReadSnapshot: Sendable {
    let engine: any EagleVFSReadAccess
    let isVFSReady: Bool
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
