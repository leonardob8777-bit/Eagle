#!/usr/bin/env python3
"""Exercise the private A18 view's real one-shot admission ordering."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/new/EagleAccessView.swift")).read_text()
gate = declaration(
    (root / app_source_path("funcs/fetchkcache.swift")).read_text(),
    "nonisolated enum EagleKernelCacheOperation",
)
lab = declaration(view, "private func prepareA18KernelStageLab(")
begin = declaration(view, "private func beginA18LabAttempt(")
primitive = declaration(view, "private var hasVerifiedA18LabPrimitive: Bool")

assert lab.index("mgr.runLab(") < lab.index("onAdmitted: {")
assert "EaglePrepareAttemptJournal.begin(" not in lab
assert begin.count("EaglePrepareAttemptJournal.begin(") == 1

fixture = r'''
import Foundation

/* CACHE_GATE */

enum EaglePrepareExecutionRoute: String { case a18KernelStageLab }
enum EagleAccessState {
    case idle
    case preparing(String, Double?)
    case failed(String)
    case kernelStageReady(String)
}

enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}

enum EaglePrepareAttemptJournal {
    enum BeginResult { case started(String), alreadyRecorded, unavailable }
    enum Stage { case offsetsInitialized, darkSwordRunning }
    static var beginCount = 0
    static var available = true
    static var events: [String] = []
    static func begin(route: String, machine: String, systemBuild: String) -> BeginResult {
        beginCount += 1
        events.append("begin")
        return available ? .started("lab-attempt") : .unavailable
    }
    static func mark(_ id: String, stage: Stage) {
        events.append(stage == .offsetsInitialized ? "offsets" : "native")
    }
    static func finish(_ id: String, succeeded: Bool, detail: String) {
        events.append(succeeded ? "finished-success" : "finished-failure")
    }
}

var offsetCalls = 0
func offsets_init() { offsetCalls += 1 }

@MainActor final class Manager {
    var dsready = false
    var admissionAllowed = true
    var runCalls = 0
    var nativeStarts = 0
    var quarantineCount = 0
    func runLab(cacheReservation: UUID, onAdmitted: () -> Bool,
                completion: (Bool) -> Void) {
        runCalls += 1
        guard EagleKernelCacheOperation.owns(cacheReservation) else {
            completion(false)
            return
        }
        guard admissionAllowed else {
            EagleKernelCacheOperation.finish(cacheReservation)
            completion(false)
            return
        }
        guard onAdmitted() else {
            EagleKernelCacheOperation.finish(cacheReservation)
            completion(false)
            return
        }
        nativeStarts += 1
        EagleKernelCacheOperation.finish(cacheReservation)
        completion(true)
    }
    func currentProcessAddress() -> UInt64 { 1 }
    func currentTaskAddress() -> UInt64 { 1 }
    func currentKernelBase() -> UInt64 { 1 }
    func quarantineRemoteCall(reason: String) { quarantineCount += 1 }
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

@MainActor struct LabFixture {
    let mgr = Manager()
    @StateBox var state = EagleAccessState.idle
    @StateBox var labAttemptLocked = false
    func tap() {
        prepareA18KernelStageLab(
            route: .a18KernelStageLab, machine: "iPhone17,3", systemBuild: "22F76"
        )
    }
    /* LAB_METHOD */
    /* BEGIN_METHOD */
    /* PRIMITIVE_PROPERTY */
}

@main struct Checks {
    @MainActor static func main() {
        UserDefaults.standard.removeObject(forKey: "stashKRW")
        for denied in ["route", "lease"] {
            EaglePrepareAttemptJournal.beginCount = 0
            EaglePrepareAttemptJournal.events = []
            offsetCalls = 0
            let lab = LabFixture()
            lab.mgr.admissionAllowed = false
            lab.tap()
            precondition(EaglePrepareAttemptJournal.beginCount == 0 && offsetCalls == 0 &&
                         lab.mgr.nativeStarts == 0 && !lab.labAttemptLocked,
                         "Denied \(denied) consumed one-shot attempt or touched native offsets")
            if case .failed = lab.state {} else { preconditionFailure("Denied lab lacks retry state") }
            precondition(EagleKernelCacheOperation.tryRun { true } == true,
                         "Denied lab retained cache reservation")
        }

        EaglePrepareAttemptJournal.beginCount = 0
        EaglePrepareAttemptJournal.events = []
        EaglePrepareAttemptJournal.available = false
        offsetCalls = 0
        let unavailable = LabFixture()
        unavailable.tap()
        precondition(EaglePrepareAttemptJournal.beginCount == 1 && offsetCalls == 0 &&
                     unavailable.mgr.nativeStarts == 0 && !unavailable.labAttemptLocked,
                     "Unwritable journal entered the kernel")
        precondition(EagleKernelCacheOperation.tryRun { true } == true,
                     "Journal rejection retained cache reservation")

        EaglePrepareAttemptJournal.available = true
        EaglePrepareAttemptJournal.beginCount = 0
        EaglePrepareAttemptJournal.events = []
        offsetCalls = 0
        let admitted = LabFixture()
        admitted.tap()
        precondition(EaglePrepareAttemptJournal.beginCount == 1 && offsetCalls == 1 &&
                     admitted.mgr.nativeStarts == 1 && admitted.labAttemptLocked,
                     "Admitted lab did not run its existing one-shot flow")
        precondition(EaglePrepareAttemptJournal.events.prefix(3).elementsEqual(
            ["begin", "offsets", "native"]), "Journal/offset/native order changed")
        if case .kernelStageReady = admitted.state {} else {
            preconditionFailure("Verified lab did not publish kernel-stage readiness")
        }
        precondition(EagleKernelCacheOperation.tryRun { true } == true,
                     "Admitted lab retained cache reservation")
        print("PASS: private lab records one-shot only after admission and before native entry")
    }
}
'''

fixture = fixture.replace("/* CACHE_GATE */", gate)
fixture = fixture.replace("/* LAB_METHOD */", lab)
fixture = fixture.replace("/* BEGIN_METHOD */", begin)
fixture = fixture.replace("/* PRIMITIVE_PROPERTY */", primitive)
with tempfile.TemporaryDirectory(prefix="eagle-a18-lab-admission-") as directory:
    source = Path(directory) / "Check.swift"
    binary = Path(directory) / "check"
    source.write_text(fixture)
    subprocess.run(
        ["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
         str(source), "-o", str(binary)],
        check=True, timeout=90,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
