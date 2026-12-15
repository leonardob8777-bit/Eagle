import Foundation
import Darwin

// Compatibility names for existing log consumers; implementation is Eagle-owned.
typealias Logger = EagleDiagnosticLogger

/// Prepare's kernelcache worker cannot access the MainActor global. The
/// installed logger has one nonisolated, lock-protected write entry point;
/// every route still uses the same file descriptor and visible log state.
nonisolated final class EaglePrepareDiagnosticBridge: @unchecked Sendable {
    static let shared = EaglePrepareDiagnosticBridge()
    private let lock = NSLock()
    private var logger: EagleDiagnosticLogger?

    func install(_ logger: EagleDiagnosticLogger) {
        lock.lock()
        self.logger = logger
        lock.unlock()
    }

    func log(_ message: String) {
        lock.lock()
        let current = logger
        lock.unlock()
        guard let current else {
            // A future caller may run before EagleApp.init installs the
            // logger. Expose that bootstrap fault without opening a second
            // file sink or crossing MainActor from this worker.
            let bytes = Data(("(eagle.prepare.log.bootstrap) " + message + "\n").utf8.prefix(8192))
            bytes.withUnsafeBytes { buffer in
                if let base = buffer.baseAddress {
                    _ = Darwin.write(STDERR_FILENO, base, buffer.count)
                }
            }
            return
        }
        current.log(message)
    }
}

let globallogger: Logger = {
    let logger = Logger()
    EaglePrepareDiagnosticBridge.shared.install(logger)
    return logger
}()

extension EagleDiagnosticLogger {
    convenience init() {
        self.init(disableLogDividersKey: EaglePreferenceKeys.disableLogDividers)
    }
}
