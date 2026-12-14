import Foundation

nonisolated protocol EaglePrepareEngine: Sendable {
    func currentKernelBase() -> UInt64
    func write64(address: UInt64, value: UInt64)
}

nonisolated final class ProbeEngine: EaglePrepareEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var base: UInt64
    private var writes: [(UInt64, UInt64)] = []

    init(base: UInt64) { self.base = base }

    func currentKernelBase() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        return base
    }

    func setBase(_ value: UInt64) {
        lock.lock(); defer { lock.unlock() }
        base = value
    }

    func write64(address: UInt64, value: UInt64) {
        lock.lock(); defer { lock.unlock() }
        writes.append((address, value))
    }

    func recordedWrites() -> [(UInt64, UInt64)] {
        lock.lock(); defer { lock.unlock() }
        return writes
    }
}

@MainActor final class ProbeLogger {
    func log(_ line: String) { _ = line }
}
@MainActor let globallogger = ProbeLogger()

@MainActor final class EagleAccessManager {
    private var prepareEngine: any EaglePrepareEngine
    private var prepareEngineGeneration = UUID()
    var dsready = false
    var dsrunning = false
    var kernbase: UInt64 = 0

    init(engine: any EaglePrepareEngine) { prepareEngine = engine }

    /*INSTALL_METHOD*/
    /*PANIC_METHOD*/
}

@main struct Checks {
    @MainActor static func main() {
        func finishPending() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.09))
        }
        func ready(_ engine: ProbeEngine) -> EagleAccessManager {
            let manager = EagleAccessManager(engine: engine)
            manager.kernbase = 0x1000
            manager.dsready = true
            return manager
        }

        let stable = ProbeEngine(base: 0x1000)
        let stableManager = ready(stable)
        stableManager.panic()
        finishPending()
        let stableWrites = stable.recordedWrites()
        precondition(stableWrites.count == 1 && stableWrites[0].0 == 0x1000 &&
                     stableWrites[0].1 == 0xDEADBEEF)

        let old = ProbeEngine(base: 0x1000)
        let replacement = ProbeEngine(base: 0x1000)
        let replacementManager = ready(old)
        replacementManager.panic()
        replacementManager.installPrepareEngine(replacement)
        replacementManager.kernbase = 0x1000
        replacementManager.dsready = true
        finishPending()
        precondition(old.recordedWrites().isEmpty && replacement.recordedWrites().isEmpty)

        let revoked = ProbeEngine(base: 0x1000)
        let revokedManager = ready(revoked)
        revokedManager.panic()
        revokedManager.dsready = false
        finishPending()
        precondition(revoked.recordedWrites().isEmpty)

        let drift = ProbeEngine(base: 0x1000)
        let driftManager = ready(drift)
        driftManager.panic()
        drift.setBase(0x2000)
        finishPending()
        precondition(drift.recordedWrites().isEmpty)

        let running = ProbeEngine(base: 0x1000)
        let runningManager = ready(running)
        runningManager.panic()
        runningManager.dsrunning = true
        finishPending()
        precondition(running.recordedWrites().isEmpty)

        let unready = ProbeEngine(base: 0x1000)
        let unreadyManager = EagleAccessManager(engine: unready)
        unreadyManager.panic()
        finishPending()
        precondition(unready.recordedWrites().isEmpty)
        print("PASS: delayed panic writes only on the unchanged verified Prepare generation")
    }
}
