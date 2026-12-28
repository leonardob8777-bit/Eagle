#!/usr/bin/env python3
"""Exercise backend compatibility ownership without native kernel access.

The production manager method runs against controlled engine callbacks. Checks
cover failure, an engine replacement during verification, shared reservation
ownership, and release before the next VFS stage reserves the same gate.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
contracts = (root / app_source_path("EagleCore/Access/EaglePrepareEngine.swift")).read_text()
cache = (root / app_source_path("funcs/fetchkcache.swift")).read_text()
method = declaration(manager, "func resolveEngineCompatibility(")
contract = declaration(contracts, "nonisolated protocol EaglePrepareCompatibilityAccess:")
gate = declaration(cache, "nonisolated enum EagleKernelCacheOperation")

fixture = r'''
import Foundation
/* CONTRACT */
/* CACHE_GATE */

nonisolated final class ControlledVerification: @unchecked Sendable {
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let result: Bool
    init(_ result: Bool) { self.result = result }
    func verify() -> Bool {
        entered.signal()
        precondition(release.wait(timeout: .now() + 5) == .success)
        return result
    }
}
nonisolated struct TestEngine: EaglePrepareCompatibilityAccess {
    let control: ControlledVerification
    func verifyCompatibilityData() -> Bool { control.verify() }
}
@MainActor final class Manager {
    var prepareEngine: Any
    var prepareEngineGeneration = UUID()
    var dsready = true
    var dsrunning = false
    var vfsrunning = false
    var sbxrunning = false
    var fileopinprogress = false
    var hasOffsets = false
    var prepareAttemptID: String? = "compatibility-check"
    init(_ control: ControlledVerification) { prepareEngine = TestEngine(control: control) }
    /* METHOD */
}
@MainActor enum EaglePrepareAttemptJournal {
    static var failures = 0
    static func finish(_ id: String?, succeeded: Bool, detail: String) {
        precondition(id == "compatibility-check" && !succeeded)
        failures += 1
    }
}

@main struct Checks {
    @MainActor static func exercise(
        _ manager: Manager, control: ControlledVerification,
        changeWhileRunning: () -> Void = {}
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            manager.resolveEngineCompatibility { result in
                let nextStageReservation = EagleKernelCacheOperation.tryBegin()
                precondition(nextStageReservation != nil,
                             "Compatibility retained the reservation during its continuation")
                EagleKernelCacheOperation.finish(nextStageReservation!)
                continuation.resume(returning: result)
            }
            precondition(control.entered.wait(timeout: .now() + 5) == .success)
            precondition(EagleKernelCacheOperation.tryBegin() == nil,
                         "A second operation entered during compatibility verification")
            changeWhileRunning()
            control.release.signal()
        }
    }

    @MainActor static func main() async {
        let good = ControlledVerification(true)
        let verified = Manager(good)
        let success = await exercise(verified, control: good)
        precondition(success && verified.hasOffsets)

        let bad = ControlledVerification(false)
        let failed = Manager(bad)
        failed.hasOffsets = true
        let failure = await exercise(failed, control: bad)
        precondition(!failure && !failed.hasOffsets,
                     "An old flag survived failed verification")
        precondition(EaglePrepareAttemptJournal.failures == 1)

        let staleControl = ControlledVerification(true)
        let stale = Manager(staleControl)
        let staleResult = await exercise(stale, control: staleControl) {
            stale.prepareEngineGeneration = UUID()
        }
        precondition(!staleResult && !stale.hasOffsets,
                     "A stale worker marked its replacement engine compatible")

        let lostControl = ControlledVerification(true)
        let lost = Manager(lostControl)
        let lostResult = await exercise(lost, control: lostControl) { lost.dsready = false }
        precondition(!lostResult && !lost.hasOffsets)

        let noEngine = Manager(ControlledVerification(true))
        noEngine.prepareEngine = "no compatibility adapter"
        var noEngineResult: Bool?
        noEngine.resolveEngineCompatibility { noEngineResult = $0 }
        precondition(noEngineResult == false)

        let busy = Manager(ControlledVerification(true))
        let occupied = EagleKernelCacheOperation.tryBegin()!
        var busyResult: Bool?
        busy.resolveEngineCompatibility { busyResult = $0 }
        precondition(busyResult == false)
        EagleKernelCacheOperation.finish(occupied)

        print("PASS: engine compatibility verifies live ownership, rejects stale results, and releases the shared reservation")
    }
}
'''
for name, value in {"CONTRACT": contract, "CACHE_GATE": gate, "METHOD": method}.items():
    fixture = fixture.replace(f"/* {name} */", value)

with tempfile.TemporaryDirectory(prefix="eagle-engine-compatibility-") as directory:
    source = Path(directory) / "Check.swift"
    binary = Path(directory) / "verify"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
        "-default-isolation", "MainActor", "-strict-concurrency=complete",
        "-warnings-as-errors", str(source), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=20)
