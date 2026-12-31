#!/usr/bin/env python3
"""Reject stale Aura state writes using real Swift admission/tagged cleanup.

Only host-side decision functions are compiled with fake UI state. No native
session, transport, engine, device, timer or retry is created.
"""
from hashlib import sha256
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "EagleSources/EagleCore/AuraStudio/EagleAuraStudioResultAdmission.swift"
STORE = ROOT / "EagleSources/EagleAdapters/Access/EagleRemoteCallSessionStore.swift"
COORDINATOR = ROOT / "EagleSources/EagleAdapters/Access/EagleRemoteCallExclusiveCoordinator.swift"
ACTIVE_TAIL_SHA256 = "d1618a2d95f12f71fe2d737de76edc9becc9ac2a10d0128a721e7c8d276d2ad3"


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    cursor, depth = source.index("{", start) + 1, 1
    while depth:
        assert cursor < len(source), marker
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def main() -> None:
    core = CORE.read_text()
    # The live operation's PID/busy/health/timeout/error decisions are exactly
    # the reviewed pre-fix implementation; only stale receipt writes changed.
    assert sha256(core[core.index("        writeFinished(true)"):].encode()).hexdigest() == ACTIVE_TAIL_SHA256
    late = core[core.index("              !readFinished() else {"):core.index("        writeFinished(true)")]
    for forbidden in ("writeActiveFlags(", "writeActiveMode(", "writeIslandMode(",
                      "writeDockMode(", "writeSpringBoardPID(", "writeRetained(", "writeNewlyApplied("):
        assert forbidden not in late, "Stale result must not modify current state: " + forbidden
    assert 'endExclusive("Aura \\(stepEnglishName) \\(operationID)")' in late

    access = (ROOT / "EagleSources/EagleAdapters/Access/EagleAuraStudioAccess.swift").read_text()
    manager = (ROOT / "EagleSources/classes/EagleAccessManager.swift").read_text()
    view = (ROOT / "EagleSources/views/new/AuraStudioView.swift").read_text()
    assert 'endExclusive: { access.endExclusive(label: $0) }' in view
    assert declaration(access, "func endExclusive(label: String)") == '''func endExclusive(label: String) {
        manager.endExclusiveRemoteCall(label: label)
    }'''
    assert declaration(manager, "func endExclusiveRemoteCall(label: String)") == '''func endExclusiveRemoteCall(label: String) {
        EagleRemoteCallExclusiveCoordinator().end(label: label, store: remoteSessions, host: self)
    }'''
    store = STORE.read_text()
    cleanup = declaration(store, "enum EagleRemoteCallExclusiveEnd:")
    cleanup += "\n@MainActor final class EagleRemoteCallSessionStore {\n"
    cleanup += "var nativeCallInFlight = false; var nativeCallLabel: String?\n"
    cleanup += declaration(store, "func beginExclusiveCall(label: String)") + "\n"
    cleanup += declaration(store, "func endExclusiveCall(label: String)") + "\n}\n"
    cleanup += '''@MainActor protocol EagleRemoteCallExclusiveHost: AnyObject {
        var rcrunning: Bool { get set }
        func logmsg(_ message: String)
    }
    @MainActor struct EagleRemoteCallExclusiveCoordinator {
    ''' + declaration(COORDINATOR.read_text(), "func end(") + "\n}\n"
    fixture = "import Foundation\n" + cleanup + FIXTURE
    with tempfile.TemporaryDirectory(prefix="eagle-stale-aura-") as temporary:
        work = Path(temporary)
        source = work / "Checks.swift"
        source.write_text(fixture)
        for name, flags in (("debug", ["-Onone"]), ("release", ["-O"])):
            binary = work / name
            subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                            "-warnings-as-errors", "-parse-as-library", *flags,
                            str(CORE), str(source), "-o", str(binary)], check=True, timeout=60)
            subprocess.run([str(binary)], check=True, timeout=15)


FIXTURE = r'''
enum EagleSpringBoardProcessIdentity { static let busyPID: Int32 = -2 }
@MainActor final class State: EagleRemoteCallExclusiveHost {
    let store = EagleRemoteCallSessionStore()
    var rcrunning = false
    var operationID: String? = "new"
    var applying = true
    var finished = false
    var values = [33, 38, 1, 38, 200]
    var retained: UInt32 = 33
    var newly: UInt32 = 1
    var livePID: Int32 = 200
    var healthy = true
    var timedOut = false
    var writes = 0
    var healthReads = 0
    var soft = 0
    var hard = 0
    var failures: [String] = []
    var logs: [String] = []
    var ended: [String] = []
    func logmsg(_ message: String) { logs.append(message) }
    func install(_ label: String) { precondition(store.beginExclusiveCall(label: label)); rcrunning = true }
    func write(_ index: Int, _ value: Int) { values[index] = value; writes += 1 }
    var admission: EagleAuraStudioResultAdmission {
        EagleAuraStudioResultAdmission(
            currentPID: { self.livePID }, readOperationID: { self.operationID },
            readApplying: { self.applying }, readFinished: { self.finished },
            writeFinished: { self.finished = $0 }, cancelSoftProgress: { self.soft += 1 },
            cancelHardDeadline: { self.hard += 1 },
            endExclusive: { label in
                self.ended.append(label)
                EagleRemoteCallExclusiveCoordinator().end(label: label, store: self.store, host: self)
            }, log: { self.logs.append($0 + ":" + $1) },
            writeActiveFlags: { self.write(0, $0) }, writeActiveMode: { self.write(1, $0) },
            writeIslandMode: { self.write(2, $0) }, writeDockMode: { self.write(3, $0) },
            writeSpringBoardPID: { self.write(4, $0) }, readRetained: { self.retained },
            writeRetained: { self.retained = $0; self.writes += 1 },
            writeNewlyApplied: { self.newly = $0; self.writes += 1 },
            readHealthy: { self.healthReads += 1; return self.healthy },
            readTimedOut: { self.healthReads += 1; return self.timedOut },
            localizedText: { english, _ in english }, failAfter: { reason, _, _ in self.failures.append(reason) }
        )
    }
    func consume(workerPID: Int32 = 100, targetPID: Int32 = 100,
                 operationPID: Int32 = 100, error: String? = nil) -> Bool {
        admission.admit(result: error == nil ? 32 : -21, processError: error,
                        operationID: "old", operationSpringBoardPID: operationPID,
                        targetPID: targetPID, springBoardPID: workerPID,
                        stepFlag: 32, stepEnglishName: "Dock", stepSpanishName: "Dock")
    }
}
@main struct Checks {
    @MainActor static func main() {
        let old = "Aura Dock old", newer = "Aura Dock new"
        let busy = EagleSpringBoardProcessIdentity.busyPID
        var cases = 0
        for id in [nil, "old", "new"] as [String?] {
            for applying in [false, true] { for finished in [false, true] {
                if id == "old" && applying && !finished { continue }
                for live: Int32 in [100, 200, busy] { for worker: Int32 in [100, 200, busy] {
                    for error in [nil, "fixture worker error"] as [String?] {
                        let state = State(); state.install(newer)
                        state.operationID = id; state.applying = applying; state.finished = finished
                        state.livePID = live; state.healthy = false; state.timedOut = true
                        let receipt = state.values, retained = state.retained, newly = state.newly
                        precondition(!state.consume(workerPID: worker, error: error))
                        precondition(state.values == receipt && state.retained == retained && state.newly == newly && state.writes == 0)
                        precondition(state.finished == finished && state.applying == applying && state.soft == 0 && state.hard == 0)
                        precondition(state.healthReads == 0 && state.failures.isEmpty)
                        precondition(state.ended == [old] && state.store.nativeCallLabel == newer && state.store.nativeCallInFlight && state.rcrunning,
                                     "Old cleanup must not release the new label")
                        cases += 1
                    }
                }}
            }}
        }
        let cleanup = State(); cleanup.install(old)
        let saved = cleanup.values
        precondition(!cleanup.consume() && cleanup.values == saved && !cleanup.rcrunning && !cleanup.store.nativeCallInFlight)
        precondition(!cleanup.consume(error: "duplicate") && cleanup.values == saved && cleanup.writes == 0 && !cleanup.rcrunning)
        cases += 2
        let duplicate = State(); duplicate.operationID = "old"; duplicate.livePID = 100
        duplicate.values[4] = 100; duplicate.install(old)
        precondition(duplicate.consume() && duplicate.finished && duplicate.soft == 1 && duplicate.hard == 1 && !duplicate.rcrunning)
        duplicate.operationID = "new"; duplicate.applying = true; duplicate.finished = false
        duplicate.values = [32, 39, 1, 39, 200]; duplicate.install(newer); duplicate.livePID = 200
        let newReceipt = duplicate.values
        precondition(!duplicate.consume(error: "old duplicate") && duplicate.values == newReceipt && !duplicate.finished && duplicate.writes == 0)
        precondition(duplicate.soft == 1 && duplicate.hard == 1 && duplicate.store.nativeCallLabel == newer && duplicate.rcrunning)
        cases += 2
        for (live, worker, target, operation) in [(202, 100, 100, 100), (100, 202, 100, 100), (100, 100, 100, 202)] as [(Int32, Int32, Int32, Int32)] {
            let state = State(); state.operationID = "old"; state.install(old); state.livePID = live
            precondition(!state.consume(workerPID: worker, targetPID: target, operationPID: operation))
            precondition(state.values == [0, 0, 0, 0, 0] && state.retained == 0 && state.newly == 0)
            precondition(state.finished && state.soft == 1 && state.hard == 1 && !state.rcrunning && state.failures.count == 1)
            cases += 1
        }
        for (live, worker, target, operation) in [(busy, 100, 100, 100), (100, busy, 100, 100), (100, 100, busy, 100), (100, 100, 100, busy)] as [(Int32, Int32, Int32, Int32)] {
            let state = State(); state.operationID = "old"; state.install(old); state.livePID = live
            let receipt = state.values
            precondition(!state.consume(workerPID: worker, targetPID: target, operationPID: operation))
            precondition(state.values == receipt && state.retained == 1 && state.newly == 1 && state.finished)
            precondition(state.failures.count == 1 && !state.failures[0].localizedCaseInsensitiveContains("restart"))
            precondition(!state.rcrunning && !state.store.nativeCallInFlight && state.soft == 1 && state.hard == 1)
            cases += 1
        }
        for issue in 0..<3 {
            let state = State(); state.operationID = "old"; state.install(old); state.livePID = 100
            state.healthy = issue != 0; state.timedOut = issue == 1
            let receipt = state.values
            precondition(!state.consume(error: issue == 2 ? "fixture worker error" : nil))
            precondition(state.values == receipt && state.retained == 1 && state.failures.count == 1 && state.finished)
            precondition(!state.rcrunning && state.soft == 1 && state.hard == 1)
            cases += 1
        }
        print("PASS: \(cases) stale/current result scenarios; actual tagged cleanup preserves foreign leases; active PID/busy/error guards unchanged")
    }
}
'''


if __name__ == "__main__":
    main()
