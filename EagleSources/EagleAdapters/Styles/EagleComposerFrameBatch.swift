import Foundation

/// Owns one asynchronous frame request. AVFoundation may deliver callbacks
/// after cancellation; only the first completion or cancellation resumes the
/// waiting task. `scheduleLock` orders request submission and cancellation.
nonisolated final class EagleComposerFrameBatch<Frame: Sendable>: @unchecked Sendable {
    private struct State {
        let expectedKeys: Set<Int64>
        var receivedKeys: Set<Int64> = []
        var frames: [Frame] = []
        var lastError: (any Error)?
        var continuation: CheckedContinuation<[Frame], any Error>?
        var started = false
        var finished = false
        var cancelled = false
        var watchdog: Task<Void, Never>?
    }

    private let scheduleLock = NSLock()
    private let stateLock = NSLock()
    private var state: State
    private let fallbackError: any Error
    private let cancelGeneration: @Sendable () -> Void

    init(expectedKeys: Set<Int64>, fallbackError: any Error,
         cancelGeneration: @escaping @Sendable () -> Void) {
        precondition(!expectedKeys.isEmpty)
        state = State(expectedKeys: expectedKeys)
        self.fallbackError = fallbackError
        self.cancelGeneration = cancelGeneration
    }

    func start(_ continuation: CheckedContinuation<[Frame], any Error>,
               schedule: () -> Void) {
        scheduleLock.lock()
        stateLock.lock()
        if state.cancelled {
            stateLock.unlock()
            scheduleLock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        state.continuation = continuation
        state.started = true
        stateLock.unlock()

        // A cancellation waits for this call to return, then cancels every
        // request that was actually submitted. Callbacks use only stateLock.
        schedule()
        scheduleLock.unlock()
    }

    func receive(key: Int64, frame: Frame?, error: (any Error)?) {
        stateLock.lock()
        guard !state.finished,
              state.expectedKeys.contains(key),
              state.receivedKeys.insert(key).inserted else {
            stateLock.unlock()
            return
        }
        if let frame { state.frames.append(frame) }
        if let error { state.lastError = error }
        guard state.receivedKeys.count == state.expectedKeys.count else {
            stateLock.unlock()
            return
        }

        state.finished = true
        let continuation = state.continuation
        state.continuation = nil
        let frames = state.frames
        state.frames = []
        let failure = state.lastError ?? fallbackError
        let watchdog = state.watchdog
        state.watchdog = nil
        stateLock.unlock()
        watchdog?.cancel()

        if !frames.isEmpty {
            continuation?.resume(returning: frames)
        } else {
            continuation?.resume(throwing: failure)
        }
    }

    /// A missing AVFoundation callback must not keep the import suspended
    /// forever. The sleeping task holds only a weak reference to this batch,
    /// so a completed import can release its generator immediately.
    func armWatchdog(afterNanoseconds delay: UInt64) {
        precondition(delay > 0)
        stateLock.lock()
        guard state.started && !state.finished && state.watchdog == nil else {
            stateLock.unlock()
            return
        }
        state.watchdog = Task.detached(priority: .utility) { [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            self?.expire()
        }
        stateLock.unlock()
    }

    private func expire() {
        scheduleLock.lock()
        stateLock.lock()
        guard state.started && !state.finished else {
            stateLock.unlock()
            scheduleLock.unlock()
            return
        }
        state.finished = true
        let continuation = state.continuation
        state.continuation = nil
        let frames = state.frames
        state.frames = []
        state.watchdog = nil
        stateLock.unlock()
        scheduleLock.unlock()
        // A stalled final callback should not discard frames already decoded.
        if frames.isEmpty {
            continuation?.resume(throwing: fallbackError)
        } else {
            continuation?.resume(returning: frames)
        }
        // A slow cancellation must not keep the import's continuation pending.
        cancelGeneration()
    }

    func cancel() {
        scheduleLock.lock()
        stateLock.lock()
        let shouldCancelGeneration = state.started && !state.finished
        state.cancelled = true
        let continuation = state.finished ? nil : state.continuation
        state.finished = true
        state.continuation = nil
        state.frames = []
        let watchdog = state.watchdog
        state.watchdog = nil
        stateLock.unlock()

        if shouldCancelGeneration { cancelGeneration() }
        scheduleLock.unlock()
        watchdog?.cancel()
        continuation?.resume(throwing: CancellationError())
    }
}
