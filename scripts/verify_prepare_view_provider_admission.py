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
engine_compatibility = declaration(view, "private func resolvePreparedEngineCompatibility()")
# A tap may request metadata while compatibility is loading. The execution
# boundary must still require the freshly resolved provider admission.
assert ".disabled(isBusy || !canRequestPrepare || isdebugged())" in view
assert "guard !isBusy, canAttemptPrepare, !isdebugged() else { return }" in prepare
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
    case ready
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

final class Probe { var running = false }
@MainActor final class Manager {
    var dsrunning = false
    var sbxrunning = false
    var vfsrunning = false
    var fileopinprogress = false
    var rcrunning = false
    var dsready = false
    var installedEngine = "darksword"
    var preparedEngineIdentifier: String? { dsready ? installedEngine : nil }
    var usesEngineCompatibility: Bool { dsready && installedEngine == "lara" }
    var compatibilityResult = true
    var events: [String] = []
    var pendingVFS: ((Bool) -> Void)?
    var runCount = 0
    func run(completion: (Bool) -> Void) {
        runCount += 1
        dsready = true
        completion(true)
    }
    func resolveEngineCompatibility(completion: (Bool) -> Void) {
        events.append("compatibility")
        completion(compatibilityResult)
    }
    func vfsinit(completion: @escaping (Bool) -> Void) {
        precondition(pendingVFS == nil)
        events.append("vfs-start")
        pendingVFS = completion
    }
    func finishVFS(_ ready: Bool) {
        events.append(ready ? "vfs-ready" : "vfs-failed")
        let callback = pendingVFS!
        pendingVFS = nil
        callback(ready)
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
    let laraProbe = Probe()
    @StateBox var state = EagleAccessState.idle
    @StateBox var legacyPipelineCalls = 0
    func tap() { prepare() }
    func resumeDirectly(reservation: UUID) {
        resolveOffsetsAndOpenSandbox(cacheReservation: reservation)
    }
    func openSandbox() {
        mgr.events.append("sandbox")
        state = .ready
    }
    /* PROPERTIES */
    /* PREPARE */
    /* RESOLVE */
    /* FAILURE */
    /* ENGINE_COMPATIBILITY */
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

        let lara = EagleAccessRoute(engineID: "lara", scope: .fullPrepare)
        EagleAccessComposition.selectedRoute = lara
        offsetCalls = 0
        for alreadyEntered in [false, true] {
            let view = ViewFixture()
            view.mgr.installedEngine = "lara"
            view.mgr.dsready = alreadyEntered
            view.tap()
            precondition(view.mgr.runCount == (alreadyEntered ? 0 : 1))
            precondition(offsetCalls == 0 && view.legacyPipelineCalls == 0)
            precondition(view.mgr.events == ["compatibility", "vfs-start"],
                         "Lara skipped compatibility or overlapped sandbox with VFS")
            view.mgr.finishVFS(true)
            precondition(view.mgr.events == ["compatibility", "vfs-start", "vfs-ready", "sandbox"])
            if case .ready = view.state {} else { preconditionFailure("Lara did not complete") }
        }
        let noCompatibility = ViewFixture()
        noCompatibility.mgr.installedEngine = "lara"
        noCompatibility.mgr.compatibilityResult = false
        noCompatibility.tap()
        precondition(noCompatibility.mgr.events == ["compatibility"])
        if case .failed = noCompatibility.state {} else { preconditionFailure("Unverified profile reached ready") }

        let failedVFS = ViewFixture()
        failedVFS.mgr.installedEngine = "lara"
        failedVFS.tap()
        failedVFS.mgr.finishVFS(false)
        precondition(failedVFS.mgr.events == ["compatibility", "vfs-start", "vfs-failed"],
                     "Failed Lara VFS reached sandbox")
        if case .failed = failedVFS.state {} else { preconditionFailure("Failed VFS reached ready") }
        precondition(offsetCalls == 0 && failedVFS.legacyPipelineCalls == 0)

        let privateLab = EaglePrepareViewAdmission(
            route: EagleAccessRoute(engineID: "darksword", scope: .kernelStageOnly),
            fullPrepareBackendRegistered: false
        )
        precondition(!privateLab.canAttemptPrepare(privateKernelStageLab: false))
        precondition(privateLab.canAttemptPrepare(privateKernelStageLab: true))
        precondition(!privateLab.canResumeLegacyCompatibility(preparedEngineIdentifier: "darksword"))
        precondition(!EaglePrepareViewAdmission(route: kernelOnly,
            fullPrepareBackendRegistered: true).canAttemptPrepare(privateKernelStageLab: true))
        print("PASS: provider ownership stays isolated; Lara verifies compatibility, VFS, then sandbox")
    }
}
'''
for name, value in {
    "ROUTES": routes, "ADMISSION": admission, "CACHE_GATE": cache_gate,
    "PROPERTIES": properties, "PREPARE": prepare, "RESOLVE": resolve_fixture,
    "FAILURE": failure,
    "ENGINE_COMPATIBILITY": engine_compatibility,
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
