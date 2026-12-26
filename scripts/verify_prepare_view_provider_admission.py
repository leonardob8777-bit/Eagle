#!/usr/bin/env python3
"""Exercise real app Prepare guards with foreign and stale provider state."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/new/EagleAccessView.swift")).read_text()
admission = (root / app_source_path("EagleCore/Access/EaglePrepareViewAdmission.swift")).read_text()
routes = (root / app_source_path("EagleCore/Access/EagleAccessRoute.swift")).read_text()
cache_gate = declaration(
    (root / app_source_path("funcs/fetchkcache.swift")).read_text(),
    "nonisolated enum EagleKernelCacheOperation",
)
prepare = declaration(view, "private func prepare()")
resolve = declaration(view, "private func resolveOffsetsAndOpenSandbox(")
resolve_prefix = resolve[:resolve.index("\n        if mgr.hasOffsets")]
resolve_fixture = resolve_prefix + r'''
        legacyPipelineCalls += 1
        if let existingReservation { EagleKernelCacheOperation.finish(existingReservation) }
    }
'''
properties = "\n".join(declaration(view, signature) for signature in [
    "private var isBusy: Bool",
    "private var prepareAdmission: EaglePrepareViewAdmission",
    "private var canAttemptPrepare: Bool",
])
failure = declaration(view, "private func failUnavailableCompatibilityPipeline()")
assert ".disabled(isBusy || !canAttemptPrepare || isdebugged())" in view
assert resolve.index("canResumeLegacyCompatibility(") < resolve.index("fetchkcache(")
assert prepare.index("canResumeLegacyCompatibility(") < prepare.index("offsets_init()")

fixture = r'''
import Foundation
/* ROUTES */
/* ADMISSION */
/* CACHE_GATE */

enum EagleAccessState {
    case idle
    case preparing(String, Double?)
    case failed(String)
}
enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
enum EagleAccessComposition {
    static var selectedRoute: EagleAccessRoute?
    static func select(for context: EagleAccessContext) -> EagleAccessRoute? { selectedRoute }
}
enum EaglePrepareEngineRegistry {
    static var registered = false
    static func make(for route: EagleAccessRoute) -> String? {
        registered ? route.engineID : nil
    }
}
func devicemachine() -> String { "iPhone17,1" }
func eagleSystemBuild() -> String? { "test-build" }
func isdebugged() -> Bool { false }
var offsetCalls = 0
func offsets_init() { offsetCalls += 1 }

@MainActor final class Manager {
    var dsrunning = false
    var sbxrunning = false
    var vfsrunning = false
    var fileopinprogress = false
    var rcrunning = false
    var dsready = false
    var installedEngine = "darksword"
    var preparedEngineIdentifier: String? { dsready ? installedEngine : nil }
    var runCount = 0
    func run(completion: (Bool) -> Void) {
        runCount += 1
        dsready = true
        completion(true)
    }
}
@propertyWrapper struct StateBox<Value> {
    final class Storage { var value: Value; init(_ value: Value) { self.value = value } }
    private let storage: Storage
    init(wrappedValue: Value) { storage = Storage(wrappedValue) }
    var wrappedValue: Value {
        get { storage.value }
        nonmutating set { storage.value = newValue }
    }
}
@MainActor struct ViewFixture {
    let mgr = Manager()
    @StateBox var state = EagleAccessState.idle
    @StateBox var legacyPipelineCalls = 0
    func tap() { prepare() }
    func resumeDirectly(reservation: UUID) {
        resolveOffsetsAndOpenSandbox(cacheReservation: reservation)
    }
    /* PROPERTIES */
    /* PREPARE */
    /* RESOLVE */
    /* FAILURE */
}

@main struct Checks {
    @MainActor static func main() {
        let darkSword = EagleAccessRoute(engineID: "darksword", scope: .fullPrepare)
        let foreign = EagleAccessRoute(engineID: "terminus", scope: .fullPrepare)
        let kernelOnly = EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly)
        precondition(!EaglePrepareViewAdmission(route: darkSword,
            fullPrepareBackendRegistered: true).canResumeLegacyCompatibility(
                preparedEngineIdentifier: nil))
        for (route, registered) in [(nil, false), (Optional(foreign), false),
                                    (Optional(foreign), true), (Optional(kernelOnly), true),
                                    (Optional(darkSword), false)] {
            EagleAccessComposition.selectedRoute = route
            EaglePrepareEngineRegistry.registered = registered
            let view = ViewFixture()
            view.tap()
            precondition(view.mgr.runCount == 0 && offsetCalls == 0 &&
                         view.legacyPipelineCalls == 0,
                         "An unavailable provider entered Prepare or legacy compatibility")
        }

        EagleAccessComposition.selectedRoute = darkSword
        EaglePrepareEngineRegistry.registered = true
        let mismatched = ViewFixture()
        mismatched.mgr.dsready = true
        mismatched.mgr.installedEngine = "terminus"
        mismatched.tap()
        precondition(mismatched.mgr.runCount == 0 && offsetCalls == 0 &&
                     mismatched.legacyPipelineCalls == 0,
                     "A foreign prepared engine resumed through DarkSword offsets")
        if case .failed = mismatched.state {} else {
            preconditionFailure("Provider mismatch did not report an unavailable pipeline")
        }

        let changedDuringEntry = ViewFixture()
        changedDuringEntry.mgr.installedEngine = "terminus"
        changedDuringEntry.tap()
        precondition(changedDuringEntry.mgr.runCount == 1 && offsetCalls == 0 &&
                     changedDuringEntry.legacyPipelineCalls == 0,
                     "Post-entry provider mismatch reached legacy compatibility")

        let fresh = ViewFixture()
        fresh.tap()
        precondition(fresh.mgr.runCount == 1 && fresh.legacyPipelineCalls == 1)
        let resumed = ViewFixture()
        resumed.mgr.dsready = true
        resumed.tap()
        precondition(resumed.mgr.runCount == 0 && resumed.legacyPipelineCalls == 1 &&
                     offsetCalls == 1, "Existing DarkSword resume changed")

        EagleAccessComposition.selectedRoute = foreign
        let direct = ViewFixture()
        direct.mgr.dsready = true
        direct.mgr.installedEngine = "terminus"
        let reservation = EagleKernelCacheOperation.tryBegin()!
        direct.resumeDirectly(reservation: reservation)
        precondition(direct.legacyPipelineCalls == 0)
        let afterRejection = EagleKernelCacheOperation.tryBegin()
        precondition(afterRejection != nil, "Provider rejection retained cache ownership")
        EagleKernelCacheOperation.finish(afterRejection!)

        let privateLab = EaglePrepareViewAdmission(
            route: EagleAccessRoute(engineID: "darksword", scope: .kernelStageOnly),
            fullPrepareBackendRegistered: false
        )
        precondition(!privateLab.canAttemptPrepare(privateKernelStageLab: false))
        precondition(privateLab.canAttemptPrepare(privateKernelStageLab: true))
        precondition(!privateLab.canResumeLegacyCompatibility(preparedEngineIdentifier: "darksword"))
        precondition(!EaglePrepareViewAdmission(route: kernelOnly,
            fullPrepareBackendRegistered: true).canAttemptPrepare(privateKernelStageLab: true))
        print("PASS: app Prepare rejects foreign or stale providers before legacy compatibility")
    }
}
'''
for name, value in {
    "ROUTES": routes, "ADMISSION": admission, "CACHE_GATE": cache_gate,
    "PROPERTIES": properties, "PREPARE": prepare, "RESOLVE": resolve_fixture,
    "FAILURE": failure,
}.items():
    fixture = fixture.replace(f"/* {name} */", value)

with tempfile.TemporaryDirectory(prefix="eagle-prepare-view-provider-") as directory:
    source = Path(directory) / "Check.swift"
    binary = Path(directory) / "verify"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
        "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", str(source),
        "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=15)
