import Foundation

private enum FixtureError: Error { case noFrames }

private final class FixtureCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var startedCount = 0
    private var cancellationCount = 0

    var started: Int { lock.lock(); defer { lock.unlock() }; return startedCount }
    var cancellations: Int { lock.lock(); defer { lock.unlock() }; return cancellationCount }
    func markStarted() { lock.lock(); startedCount += 1; lock.unlock() }
    func markCancelled() { lock.lock(); cancellationCount += 1; lock.unlock() }
}

private final class RetainedCallbackGenerator: @unchecked Sendable {
    var callback: (@Sendable (Int64, Int?) -> Void)?
    func emit(_ key: Int64, _ frame: Int?) { callback?(key, frame) }
}

private final class WeakBatchBox {
    weak var value: EagleComposerFrameBatch<Int>?
    init(_ value: EagleComposerFrameBatch<Int>) { self.value = value }
}

@main
private enum FrameBatchChecks {
    static func completedRelease() async throws -> (WeakBatchBox, RetainedCallbackGenerator) {
        let generator = RetainedCallbackGenerator()
        let batch = EagleComposerFrameBatch<Int>(
            expectedKeys: [1], fallbackError: FixtureError.noFrames,
            cancelGeneration: { generator.callback = nil }
        )
        let weakBox = WeakBatchBox(batch)
        generator.callback = { [weak batch] key, frame in
            batch?.receive(key: key, frame: frame, error: nil)
        }
        let frames = try await withCheckedThrowingContinuation { continuation in
            batch.start(continuation) { }
            batch.armWatchdog(afterNanoseconds: 300_000_000)
            generator.emit(1, 7)
        }
        precondition(frames == [7])
        return (weakBox, generator)
    }

    static func cancelledRelease() async throws -> (WeakBatchBox, RetainedCallbackGenerator) {
        let generator = RetainedCallbackGenerator()
        let counter = FixtureCounter()
        let batch = EagleComposerFrameBatch<Int>(
            expectedKeys: [1], fallbackError: FixtureError.noFrames,
            cancelGeneration: { counter.markCancelled() }
        )
        let weakBox = WeakBatchBox(batch)
        generator.callback = { [weak batch] key, frame in
            batch?.receive(key: key, frame: frame, error: nil)
        }
        let task = Task { () throws -> [Int] in
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    batch.start(continuation) { counter.markStarted() }
                    batch.armWatchdog(afterNanoseconds: 300_000_000)
                }
            } onCancel: { batch.cancel() }
        }
        try await waitForStart(counter)
        task.cancel()
        do {
            _ = try await task.value
            preconditionFailure("Cancelled retained-callback request returned frames")
        } catch is CancellationError { }
        precondition(counter.cancellations == 1)
        return (weakBox, generator)
    }

    static func waitForStart(_ counter: FixtureCounter) async throws {
        for _ in 0..<2_000 {
            if counter.started > 0 { return }
            try await Task.sleep(nanoseconds: 100_000)
        }
        preconditionFailure("Frame request was never scheduled")
    }

    static func waitForCancellation(_ counter: FixtureCounter) async throws {
        for _ in 0..<2_000 {
            if counter.cancellations > 0 { return }
            try await Task.sleep(nanoseconds: 100_000)
        }
        preconditionFailure("Timed-out frame generation was not cancelled")
    }

    static func main() async throws {
        let normal = FixtureCounter()
        let normalBatch = EagleComposerFrameBatch<Int>(
            expectedKeys: [1, 2, 3], fallbackError: FixtureError.noFrames,
            cancelGeneration: { normal.markCancelled() }
        )
        let frames = try await withCheckedThrowingContinuation { continuation in
            normalBatch.start(continuation) {
                normal.markStarted()
                normalBatch.receive(key: 1, frame: 20, error: nil)
                normalBatch.receive(key: 1, frame: 99, error: nil) // duplicate
                normalBatch.receive(key: 99, frame: 99, error: nil) // unknown
                normalBatch.receive(key: 3, frame: 30, error: nil)
                normalBatch.receive(key: 2, frame: 10, error: nil)
            }
        }
        precondition(frames == [20, 30, 10] && frames.max() == 30)
        normalBatch.receive(key: 2, frame: 100, error: nil) // late callback
        normalBatch.cancel() // completed work must not cancel generation
        precondition(normal.started == 1 && normal.cancellations == 0)

        let early = FixtureCounter()
        let earlyBatch = EagleComposerFrameBatch<Int>(
            expectedKeys: [1], fallbackError: FixtureError.noFrames,
            cancelGeneration: { early.markCancelled() }
        )
        earlyBatch.cancel()
        do {
            let _: [Int] = try await withCheckedThrowingContinuation { continuation in
                earlyBatch.start(continuation) { early.markStarted() }
            }
            preconditionFailure("Precancelled request returned frames")
        } catch is CancellationError { }
        precondition(early.started == 0 && early.cancellations == 0)

        let active = FixtureCounter()
        let activeBatch = EagleComposerFrameBatch<Int>(
            expectedKeys: [1, 2], fallbackError: FixtureError.noFrames,
            cancelGeneration: { active.markCancelled() }
        )
        let activeTask = Task { () throws -> [Int] in
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    activeBatch.start(continuation) { active.markStarted() }
                }
            } onCancel: { activeBatch.cancel() }
        }
        try await waitForStart(active)
        activeBatch.receive(key: 1, frame: 1, error: nil)
        activeTask.cancel()
        do {
            _ = try await activeTask.value
            preconditionFailure("Cancelled request returned frames")
        } catch is CancellationError { }
        activeBatch.receive(key: 2, frame: 2, error: nil)
        activeBatch.receive(key: 1, frame: 3, error: nil)
        activeBatch.cancel()
        precondition(active.cancellations == 1)

        let failed = EagleComposerFrameBatch<Int>(
            expectedKeys: [1, 2], fallbackError: FixtureError.noFrames,
            cancelGeneration: {}
        )
        do {
            let _: [Int] = try await withCheckedThrowingContinuation { continuation in
                failed.start(continuation) {
                    failed.receive(key: 2, frame: nil, error: FixtureError.noFrames)
                    failed.receive(key: 1, frame: nil, error: nil)
                }
            }
            preconditionFailure("All-failed request returned frames")
        } catch FixtureError.noFrames { }

        let silentCounter = FixtureCounter()
        let silent = EagleComposerFrameBatch<Int>(
            expectedKeys: [1], fallbackError: FixtureError.noFrames,
            cancelGeneration: { silentCounter.markCancelled() }
        )
        do {
            let _: [Int] = try await withCheckedThrowingContinuation { continuation in
                silent.start(continuation) { silentCounter.markStarted() }
                silent.armWatchdog(afterNanoseconds: 5_000_000)
            }
            preconditionFailure("Silent generator returned frames")
        } catch FixtureError.noFrames { }
        try await waitForCancellation(silentCounter)
        precondition(silentCounter.started == 1 && silentCounter.cancellations == 1)
        silent.receive(key: 1, frame: 9, error: nil) // late callback

        let partialCounter = FixtureCounter()
        let partial = EagleComposerFrameBatch<Int>(
            expectedKeys: [1, 2], fallbackError: FixtureError.noFrames,
            cancelGeneration: { partialCounter.markCancelled() }
        )
        let partialFrames = try await withCheckedThrowingContinuation { continuation in
            partial.start(continuation) {
                partial.receive(key: 1, frame: 7, error: nil)
            }
            partial.armWatchdog(afterNanoseconds: 5_000_000)
        }
        try await waitForCancellation(partialCounter)
        precondition(partialFrames == [7] && partialCounter.cancellations == 1)
        partial.receive(key: 2, frame: 8, error: nil) // late callback

        // A final callback may arrive at the watchdog boundary. Exactly one
        // result must win, with at most one generator cancellation.
        for index in 0..<64 {
            let counter = FixtureCounter()
            let batch = EagleComposerFrameBatch<Int>(
                expectedKeys: [1], fallbackError: FixtureError.noFrames,
                cancelGeneration: { counter.markCancelled() }
            )
            let task = Task { () throws -> [Int] in
                try await withCheckedThrowingContinuation { continuation in
                    batch.start(continuation) { counter.markStarted() }
                    batch.armWatchdog(afterNanoseconds: 1_000_000)
                }
            }
            let callback = Task.detached {
                try? await Task.sleep(nanoseconds: 1_000_000)
                batch.receive(key: 1, frame: index, error: nil)
            }
            do {
                let result = try await task.value
                precondition(result == [index])
            } catch FixtureError.noFrames { }
            await callback.value
            precondition(counter.cancellations <= 1)
        }

        // The last callback and cancellation can race on separate queues.
        // The checked continuation must still be resolved exactly once.
        for index in 0..<64 {
            let counter = FixtureCounter()
            let batch = EagleComposerFrameBatch<Int>(
                expectedKeys: [1], fallbackError: FixtureError.noFrames,
                cancelGeneration: { counter.markCancelled() }
            )
            let task = Task { () throws -> [Int] in
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        batch.start(continuation) { counter.markStarted() }
                    }
                } onCancel: { batch.cancel() }
            }
            try await waitForStart(counter)
            let callback = Task.detached {
                batch.receive(key: 1, frame: index, error: nil)
            }
            let cancellation = Task.detached {
                task.cancel()
            }
            await callback.value
            await cancellation.value
            do {
                let result = try await task.value
                precondition(result == [index])
            } catch is CancellationError { }
            batch.receive(key: 1, frame: 999, error: nil)
            precondition(counter.cancellations <= 1)
        }
        let (completedBox, completedGenerator) = try await completedRelease()
        precondition(completedBox.value == nil,
                     "Completed frame request stayed retained by its generator callback")
        completedGenerator.emit(1, 100)
        let (cancelledBox, cancelledGenerator) = try await cancelledRelease()
        precondition(cancelledBox.value == nil,
                     "Cancelled frame request stayed retained by its generator callback")
        cancelledGenerator.emit(1, 100)
        print("PASS: Composer frame batches handle normal inputs, duplicate/late callbacks, cancellation, silent or partial timeout, races and retained-callback release")
    }
}
