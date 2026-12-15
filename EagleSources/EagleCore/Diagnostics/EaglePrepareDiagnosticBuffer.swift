import Foundation

nonisolated struct EaglePrepareDiagnosticBatch: Sendable {
    let lines: [String]
    let progress: Double?
}

/// Coalesces native diagnostic bursts without accessing app state on a worker.
/// All mutable fields are protected by the lock; delivery runs outside it.
nonisolated final class EaglePrepareDiagnosticBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private var progress: Double?
    private var scheduled = false
    private var generation: UInt64 = 0

    /// Take the current bounded batch synchronously at an attempt boundary.
    /// Its delayed timer cannot drain callbacks belonging to a later batch.
    func takePending() -> EaglePrepareDiagnosticBatch {
        lock.lock()
        defer { lock.unlock() }
        let pending = EaglePrepareDiagnosticBatch(lines: lines, progress: progress)
        lines.removeAll(keepingCapacity: true)
        progress = nil
        scheduled = false
        generation &+= 1
        return pending
    }

    func enqueue(
        logLine: String?,
        progress: Double?,
        deliver: @escaping @MainActor @Sendable (EaglePrepareDiagnosticBatch) -> Void
    ) {
        lock.lock()
        if let logLine {
            lines.append(String(logLine.prefix(8192)))
            if lines.count > 400 { lines.removeFirst(lines.count - 400) }
        }
        if let progress { self.progress = progress }
        let shouldSchedule = !scheduled
        let scheduledGeneration = generation
        if shouldSchedule { scheduled = true }
        lock.unlock()

        guard shouldSchedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, let batch = self.drain(ifGeneration: scheduledGeneration) else { return }
            deliver(batch)
        }
    }

    private func drain(ifGeneration expected: UInt64) -> EaglePrepareDiagnosticBatch? {
        lock.lock()
        defer { lock.unlock() }
        guard generation == expected else { return nil }
        let batch = EaglePrepareDiagnosticBatch(lines: lines, progress: progress)
        lines.removeAll(keepingCapacity: true)
        progress = nil
        scheduled = false
        return batch
    }
}
