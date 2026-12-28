#!/usr/bin/env python3
"""Exercise the real Prepare view gate before its offset initialization."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("views/new/EagleAccessView.swift")).read_text()
prepare_start = source.index("    private func prepare() {")
prepare_end = source.index(
    "\n#if EAGLE_A18_PREPARE_LAB\n    private func prepareA18KernelStageLab",
    prepare_start,
)
busy = declaration(source, "private var isBusy: Bool")
prepare = source[prepare_start:prepare_end]
failure = declaration(source, "private func failUnavailableCompatibilityPipeline()")
admission = (root / app_source_path("EagleCore/Access/EaglePrepareViewAdmission.swift")).read_text()
routes = (root / app_source_path("EagleCore/Access/EagleAccessRoute.swift")).read_text()
gate = declaration(
    (root / app_source_path("funcs/fetchkcache.swift")).read_text(),
    "nonisolated enum EagleKernelCacheOperation",
)

fixture = r'''
import Foundation

/* ACTUAL_CACHE_GATE */
/* ACTUAL_ROUTES */
/* ACTUAL_ADMISSION */

enum State {
    case idle
    case preparing(String, Double?)
    case failed(String)
}

final class Probe { var running = false }
final class Manager {
    var dsrunning = false
    var sbxrunning = false
    var vfsrunning = false
    var fileopinprogress = false
    #if !DISABLE_REMOTECALL
    var rcrunning = false
    #endif
    var dsready = false
    var usesEngineCompatibility = false
    var preparedEngineIdentifier: String? { dsready ? "darksword" : nil }
    var runCount = 0
    func run(completion: @escaping (Bool) -> Void) {
        guard let reservation = EagleKernelCacheOperation.tryBegin() else {
            completion(false)
            return
        }
        runCount += 1
        offsets_init()
        EagleKernelCacheOperation.finish(reservation)
        completion(true)
    }
}

enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
func isdebugged() -> Bool { false }
var offsetCalls = 0
func offsets_init() { offsetCalls += 1 }

@propertyWrapper struct StateBox<Value> {
    final class Storage { var value: Value; init(_ value: Value) { self.value = value } }
    private let storage: Storage
    init(wrappedValue: Value) { storage = Storage(wrappedValue) }
    var wrappedValue: Value {
        get { storage.value }
        nonmutating set { storage.value = newValue }
    }
}

@MainActor struct PrepareViewFixture {
    let mgr = Manager()
    let laraProbe = Probe()
    @StateBox var state = State.idle
    @StateBox var sandboxCalls = 0
    var prepareAdmission: EaglePrepareViewAdmission {
        EaglePrepareViewAdmission(
            route: EagleAccessRoute(engineID: "darksword", scope: .fullPrepare),
            fullPrepareBackendRegistered: true
        )
    }
    var canAttemptPrepare: Bool {
        prepareAdmission.canAttemptPrepare(privateKernelStageLab: false)
    }
    func resolveOffsetsAndOpenSandbox(cacheReservation: UUID? = nil) {
        sandboxCalls += 1
        if let cacheReservation { EagleKernelCacheOperation.finish(cacheReservation) }
    }
    func tap() { prepare() }
    func busy() -> Bool { isBusy }
''' + "\n".join([busy, prepare, failure]) + r'''
}

@main struct Checks {
    @MainActor static func main() {
        var gates = ["vfs", "file", "ds", "sandbox", "lara"]
        #if !DISABLE_REMOTECALL
        gates.append("remote")
        #endif
        for gate in gates {
            let view = PrepareViewFixture()
            switch gate {
            case "lara": view.laraProbe.running = true
            case "vfs": view.mgr.vfsrunning = true
            case "file": view.mgr.fileopinprogress = true
            case "ds": view.mgr.dsrunning = true
            case "sandbox": view.mgr.sbxrunning = true
            #if !DISABLE_REMOTECALL
            case "remote": view.mgr.rcrunning = true
            #endif
            default: preconditionFailure("Unknown gate")
            }
            precondition(view.busy(), "The \(gate) worker did not occupy Prepare")
            view.tap()
            precondition(offsetCalls == 0 && view.mgr.runCount == 0 && view.sandboxCalls == 0,
                         "Prepare entered native setup during \(gate) work")
            if case .idle = view.state {} else { preconditionFailure("Busy tap changed state") }
        }

        let ready = PrepareViewFixture()
        ready.mgr.dsready = true
        precondition(!ready.busy())
        ready.tap()
        precondition(offsetCalls == 1 && ready.sandboxCalls == 1 && ready.mgr.runCount == 0,
                     "An idle prepared session no longer follows the existing path")

        offsetCalls = 0
        let fresh = PrepareViewFixture()
        fresh.tap()
        precondition(offsetCalls == 1 && fresh.mgr.runCount == 1 && fresh.sandboxCalls == 1,
                     "An idle new session no longer enters Prepare")
        offsetCalls = 0
        let reservation = EagleKernelCacheOperation.tryBegin()!
        let busyReady = PrepareViewFixture()
        busyReady.mgr.dsready = true
        busyReady.tap()
        let busyFresh = PrepareViewFixture()
        busyFresh.tap()
        precondition(offsetCalls == 0 && busyReady.sandboxCalls == 0 &&
                     busyFresh.sandboxCalls == 0 && busyFresh.mgr.runCount == 0,
                     "Active cache work reached offsets or sandbox")
        EagleKernelCacheOperation.finish(reservation)
        print("PASS: active native/cache work blocks Prepare before offsets; idle paths remain available")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-prepare-view-gate-") as folder:
    source_file = Path(folder) / "Check.swift"
    binary = Path(folder) / "check"
    source_file.write_text(fixture.replace("/* ACTUAL_CACHE_GATE */", gate)
                          .replace("/* ACTUAL_ROUTES */", routes)
                          .replace("/* ACTUAL_ADMISSION */", admission))
    for flags in [[], ["-D", "DISABLE_REMOTECALL"]]:
        subprocess.run(
            ["swiftc", "-swift-version", "5", "-parse-as-library", *flags,
             str(source_file), "-o", str(binary)],
            check=True,
            timeout=90,
        )
        subprocess.run([str(binary)], check=True, timeout=15)
