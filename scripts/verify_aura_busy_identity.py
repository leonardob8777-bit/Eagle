#!/usr/bin/env python3
"""Check Aura identity handling and gate contention using the real Swift core.

Only host-side core sources are compiled. All process identities and effects
are supplied by fixtures; no engine, native transport or device is invoked.
"""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    "EagleSources/EagleCore/Access/EagleVFSOperationGate.swift",
    "EagleSources/EagleCore/AuraStudio/EagleSpringBoardAuraAccess.swift",
    "EagleSources/EagleCore/AuraStudio/EagleAuraStudioReconciliation.swift",
    "EagleSources/EagleCore/AuraStudio/EagleAuraStudioSessionAdmission.swift",
    "EagleSources/EagleCore/AuraStudio/EagleAuraStudioResultAdmission.swift",
    "EagleSources/EagleCore/AuraStudio/EagleAuraStudioUnverifiedFailure.swift",
]

FIXTURE = r'''
import Foundation
import Dispatch

@MainActor final class State {
    // flags, legacy mode, Island mode, Dock mode, Dock gallery style, saved PID.
    var values = [33, 4, 1, 2, 35, 100]
    var retained: UInt32 = 33
    var newlyApplied: UInt32 = 0
    var lookups = 0
    var exclusiveBegins = 0
    var exclusiveEnds = 0
    var finished = false
    var softCancellations = 0
    var hardCancellations = 0
    var safetyBlocked = false
    var gateLocked = false
    var operationID: String? = "run"
    var applying = true
    var beforeReasons: [String] = []
    var afterReasons: [String] = []
    var quarantines: [String] = []
    var logs: [String] = []
    var pidWrites: [Int] = []

    func writePID(_ value: Int) {
        pidWrites.append(value)
        values[5] = value
    }
}

nonisolated struct TestSession {
    let pid: Int32
    let isolated: Bool
}

@MainActor func reconciliation(_ state: State, pid: Int32) -> EagleAuraStudioReconciliation {
    EagleAuraStudioReconciliation(
        lookupCurrentPID: { state.lookups += 1; return pid },
        decodeFlags: { UInt32(clamping: $0) },
        supportedFlags: 33,
        deviceSupportedFlags: { 33 },
        islandFlag: 1,
        dockFlag: 32,
        read: { state.values[EagleAuraStudioReconciliation.Field.allCases.firstIndex(of: $0)!] },
        write: { state.values[EagleAuraStudioReconciliation.Field.allCases.firstIndex(of: $0)!] = $1 },
        diagnosticsToken: { "fixture" },
        log: { state.logs.append($0 + ":" + $1) }
    )
}

@MainActor func sessionAdmission(_ state: State, livePID: Int32) -> EagleAuraStudioSessionAdmission<TestSession> {
    EagleAuraStudioSessionAdmission(
        readOperationID: { state.operationID },
        readApplying: { state.applying },
        readPID: { $0.pid },
        readIsolated: { $0.isolated },
        currentPID: { livePID },
        beginExclusive: { _, _ in state.exclusiveBegins += 1; return true },
        readRetained: { state.retained },
        writeRetained: { state.retained = $0 },
        writeNewlyApplied: { state.newlyApplied = $0 },
        writeActiveFlags: { state.values[0] = $0 },
        writeActiveMode: { state.values[1] = $0 },
        writeIslandMode: { state.values[2] = $0 },
        writeDockMode: { state.values[3] = $0 },
        writeSpringBoardPID: { state.writePID($0) },
        failBefore: { state.beforeReasons.append($0) },
        failAfter: { state.afterReasons.append($0) }
    )
}

@MainActor func resultAdmission(_ state: State, livePID: Int32) -> EagleAuraStudioResultAdmission {
    EagleAuraStudioResultAdmission(
        currentPID: { livePID },
        readOperationID: { state.operationID },
        readApplying: { state.applying },
        readFinished: { state.finished },
        writeFinished: { state.finished = $0 },
        cancelSoftProgress: { state.softCancellations += 1 },
        cancelHardDeadline: { state.hardCancellations += 1 },
        endExclusive: { _ in state.exclusiveEnds += 1 },
        log: { state.logs.append($0 + ":" + $1) },
        writeActiveFlags: { state.values[0] = $0 },
        writeActiveMode: { state.values[1] = $0 },
        writeIslandMode: { state.values[2] = $0 },
        writeDockMode: { state.values[3] = $0 },
        writeSpringBoardPID: { state.writePID($0) },
        readRetained: { state.retained },
        writeRetained: { state.retained = $0 },
        writeNewlyApplied: { state.newlyApplied = $0 },
        readHealthy: { true },
        readTimedOut: { false },
        localizedText: { en, _ in en },
        failAfter: { reason, _, _ in state.afterReasons.append(reason) }
    )
}

@MainActor func consumeResult(_ state: State, livePID: Int32, workerPID: Int32) -> Bool {
    resultAdmission(state, livePID: livePID).admit(
        result: 1,
        processError: nil,
        operationID: "run",
        operationSpringBoardPID: 100,
        targetPID: 100,
        springBoardPID: workerPID,
        stepFlag: 1,
        stepEnglishName: "Island",
        stepSpanishName: "Isla"
    )
}

@main struct Checks {
    @MainActor static func main() {
        let busy = EagleSpringBoardProcessIdentity.busyPID
        precondition(busy < 0, "Busy cannot be a valid process identity")

        // The competing thread holds the real recursive gate until released.
        // Semaphores make contention deterministic without timing sleeps.
        let held = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            EagleVFSOperationGate.withLock {
                held.signal()
                precondition(release.wait(timeout: .now() + 5) == .success)
            }
            done.signal()
        }
        precondition(held.wait(timeout: .now() + 5) == .success)
        var enteredContendedBody = false
        let contended: Int? = EagleVFSOperationGate.tryWithLock {
            enteredContendedBody = true
            return 1
        }
        release.signal()
        precondition(done.wait(timeout: .now() + 5) == .success)
        precondition(contended == nil && !enteredContendedBody,
                     "A contended try-lock executed the protected operation")
        let available: Int? = EagleVFSOperationGate.tryWithLock { 7 }
        precondition(available == 7, "The try-lock did not recover after contention")
        let recursive: Int? = EagleVFSOperationGate.withLock {
            EagleVFSOperationGate.tryWithLock {
                EagleVFSOperationGate.withLock { 11 }
            }
        }
        precondition(recursive == 11, "Nested adapters lost recursive gate behavior")

        let empty = State()
        empty.values[0] = 0
        reconciliation(empty, pid: busy).reconcilePersistedActiveState()
        precondition(empty.lookups == 0, "No saved Aura should require a process lookup")
        precondition(empty.values.allSatisfy { $0 == 0 }, "Empty metadata was not normalized")

        for supplied in [false, true] {
            let state = State()
            let initial = state.values
            reconciliation(state, pid: busy).reconcilePersistedActiveState(
                currentPID: supplied ? busy : nil
            )
            precondition(state.values == initial, "Busy lookup erased saved Aura metadata")
            precondition(state.lookups == (supplied ? 0 : 1))
            precondition(!state.logs.contains { $0.contains("state.expired") },
                         "Busy lookup was reported as an expired process")
        }
        let replaced = State()
        reconciliation(replaced, pid: 202).reconcilePersistedActiveState()
        precondition(replaced.values.allSatisfy { $0 == 0 },
                     "A confirmed process replacement must still invalidate metadata")

        // A busy identity in either lookup is a preflight rejection, with no
        // native reservation and no quarantine or metadata loss.
        for (target, live, operation) in [(busy, Int32(100), Int32(100)),
                                         (Int32(100), busy, Int32(100)),
                                         (Int32(100), Int32(100), busy)] {
            let state = State()
            let initial = state.values
            let admitted = sessionAdmission(state, livePID: live).admit(
                process: TestSession(pid: target, isolated: true),
                sessionError: nil,
                operationID: "run",
                operationSpringBoardPID: operation,
                stepFlag: 1,
                stepEnglishName: "Island"
            )
            precondition(admitted == nil && state.exclusiveBegins == 0,
                         "A busy process identity acquired a native reservation")
            precondition(state.beforeReasons.count == 1 && state.afterReasons.isEmpty,
                         "A busy identity was not rejected as a read-only preflight")
            precondition(state.values == initial && state.retained == 33,
                         "Busy session admission erased saved state")
        }
        let ready = State()
        precondition(sessionAdmission(ready, livePID: 100).admit(
            process: TestSession(pid: 100, isolated: true),
            sessionError: nil, operationID: "run", operationSpringBoardPID: 100,
            stepFlag: 1, stepEnglishName: "Island"
        ) != nil)
        precondition(ready.exclusiveBegins == 1)

        for (live, worker) in [(busy, Int32(100)), (Int32(100), busy)] {
            let state = State()
            let initial = state.values
            precondition(!consumeResult(state, livePID: live, workerPID: worker),
                         "A result with unknown process identity was accepted")
            precondition(state.afterReasons.count == 1,
                         "The unverifiable result did not enter the failure path")
            precondition(!state.afterReasons.contains {
                $0.localizedCaseInsensitiveContains("restart")
            }, "Busy was misdiagnosed as a process restart")
            precondition(state.values == initial,
                         "An unverifiable lookup erased all saved Aura metadata")
            precondition(state.finished && state.exclusiveEnds == 1 &&
                         state.softCancellations == 1 && state.hardCancellations == 1,
                         "Failure did not finish the step and release its reservation")
        }
        let late = State()
        late.operationID = "next"
        let lateInitial = late.values
        precondition(!consumeResult(late, livePID: busy, workerPID: 100))
        precondition(late.values == lateInitial && late.afterReasons.isEmpty,
                     "A late busy callback overwrote newer state")
        precondition(late.exclusiveEnds == 1)
        let successful = State()
        precondition(consumeResult(successful, livePID: 100, workerPID: 100),
                     "A matching live identity should retain normal success admission")
        let restarted = State()
        precondition(!consumeResult(restarted, livePID: 202, workerPID: 202))
        precondition(restarted.values[0] == 0 && restarted.values[5] == 0,
                     "Confirmed replacement no longer clears live-state metadata")

        let failure = State()
        EagleAuraStudioUnverifiedFailure(
            operationID: "run", retainedVerified: 33, newlyApplied: 0,
            removedFlags: 0, islandFlag: 1, dockFlag: 32,
            targetTitle: { "Island" },
            writeActiveFlags: { failure.values[0] = $0 },
            readActiveFlags: { failure.values[0] },
            writeActiveMode: { failure.values[1] = $0 },
            writeIslandMode: { failure.values[2] = $0 },
            writeDockMode: { failure.values[3] = $0 },
            writeSpringBoardPID: { failure.writePID($0) },
            currentSpringBoardPID: { busy },
            quarantine: { failure.quarantines.append($0) },
            writeSafetyBlocked: { failure.safetyBlocked = $0 },
            lockGate: { failure.gateLocked = true },
            log: { failure.logs.append($0 + ":" + $1) },
            recordDiagnostics: { _ in },
            resetOperationUI: {},
            localizedText: { en, _ in en },
            showNotice: { _ in }
        ).failAfterNativeCall("Process identity could not be verified", result: 1)
        precondition(failure.values[5] == 100 &&
                     !failure.pidWrites.contains(Int(busy)),
                     "Failure persisted the busy sentinel as a process identity")
        precondition(failure.safetyBlocked && failure.gateLocked &&
                     failure.quarantines.count == 1,
                     "Preserving identity must not disable the safety lock")

        print("PASS: gate contention and recursion; idle lookup avoidance; busy reconciliation, session, result and failure handling; normal identity checks preserved")
    }
}
'''


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-aura-busy-") as folder:
        directory = Path(folder)
        source = directory / "Check.swift"
        binary = directory / "verify"
        source.write_text(FIXTURE, encoding="utf-8")
        subprocess.run(
            [
                "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
                "-default-isolation", "MainActor", "-strict-concurrency=minimal",
                *(str(ROOT / path) for path in SOURCES), str(source),
                "-o", str(binary),
            ],
            check=True,
            timeout=60,
        )
        subprocess.run([str(binary)], check=True, timeout=15)


if __name__ == "__main__":
    main()
