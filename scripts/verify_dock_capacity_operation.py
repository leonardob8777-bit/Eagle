#!/usr/bin/env python3
"""Exercise the actual Dock action and shared gate with a suspended fake native call."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
dock = (root / app_source_path("views/new/DockCustomizerView.swift")).read_text()
system = (root / app_source_path("views/system/EagleSystemView.swift")).read_text()
manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
effects = (root / app_source_path("EagleAdapters/Access/EagleRemoteSpringBoardEffects.swift")).read_text()
assert '@AppStorage("rcDockUnlimited") private var allowExtendedCapacity = false' in dock
assert 'Stepper(value: extendedCapacityBinding, in: 7...50)' in dock
assert 'applyDockCapacity(safeExtendedCapacity)' in dock
assert 'let count = EagleStoredThemeValues.dockPreviewCapacity(selectedCapacity)' in dock

def block(source, marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]

for source, method in ((dock, "private func applyDockCapacity("), (system, "func applyForScene(")):
    operation = block(source, method)
    assert "set_dock_icon_count(" not in operation
    assert operation.count("EagleRemoteSpringBoardEffects().setDockIconCount(") == 1

swift = r'''
import Foundation
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
struct EagleDockAlert { let message: String }
final class UIApplication {
    static let shared = UIApplication()
    enum State { case active, background }
    var applicationState = State.active
}
nonisolated final class RemoteCall: @unchecked Sendable {
    var isHealthy = true
    var lastCallTimedOut = false
    let lastError: String? = nil
    let pid: Int32 = 42
    let started = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    var result: Int32 = 0
    var requested = 0
}
nonisolated func set_dock_icon_count(_ process: RemoteCall?, _ count: Int32) -> Int32 {
    guard let process else { preconditionFailure("Expected the admitted Dock session") }
    process.requested = Int(count)
    process.started.signal()
    precondition(process.proceed.wait(timeout: .now() + 5) == .success)
    return process.result
}
nonisolated func find_process_pid(_ process: UnsafePointer<CChar>) -> Int32 { 42 }
'''
swift += "nonisolated struct EagleRemoteSpringBoardEffects {\n"
swift += block(effects, "func setDockIconCount(") + "\n}\n"
swift += r'''
final class Manager: EagleRemoteCallExclusiveHost {
    var fileopinprogress = false
    var dsrunning = false
    var dsready = true
    var rcrunning = false
    var rcready = true
    let remoteSessions = EagleRemoteCallSessionStore()
    var rcNativeCallInFlight: Bool { remoteSessions.nativeCallInFlight }
    var rcSafetyLocked = false
    var rcNativeCallLabel: String? { remoteSessions.nativeCallLabel }
    var rcLastError: String?
    init() { remoteSessions.replaceSession(RemoteCall()) }
    var sbProc: RemoteCall? { remoteSessions.session }
    func logmsg(_ message: String) {}
    func quarantineRemoteCall(reason: String) { rcSafetyLocked = true; rcLastError = reason }
    func rcinit(process: String, completion: (Bool) -> Void) { rcready = true; completion(false) }
'''
swift += block(manager, "private var remoteCallAdmission:") + "\n"
swift += block(manager, "func beginExclusiveRemoteCall(") + "\n"
swift += block(manager, "func endExclusiveRemoteCall(") + "\n}\n"
swift += r'''
final class Dock {
    let mgr: Manager
    init(_ mgr: Manager) { self.mgr = mgr }
    var isApplying = false
    var selectedCapacity = 5
    var allowExtendedCapacity = false
    var extendedCapacity = 7
    let capacities = [4,5,6]
    var alert: EagleDockAlert?
    func message(forResult: Int32) -> String { "Native failure" }
'''
swift += block(dock, "private func applySelectedCapacity()").replace("private func", "func", 1) + "\n"
swift += block(dock, "private func applyDockCapacity(").replace("private func", "func", 1) + "\n"
swift += block(dock, "private var safeExtendedCapacity:").replace("private var", "var", 1) + "\n"
swift += block(dock, "private func finishWithError(") + "\n}\n"
swift += r'''
func drain(_ done: () -> Bool) {
    let deadline = Date().addingTimeInterval(5)
    while !done() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    precondition(done(), "Action did not finish")
}
@MainActor func verifyCapacity() {
for (stored, safe) in [(Int.min, 7), (6, 7), (7, 7), (10, 10), (50, 50), (51, 50), (Int.max, 50)] {
    let view = Dock(Manager())
    view.extendedCapacity = stored
    precondition(view.safeExtendedCapacity == safe)
}
for unhealthy in [false, true] {
    let mgr = Manager(), view: Dock
    view = Dock(mgr)
    let process = mgr.sbProc!
    view.applySelectedCapacity()
    precondition(process.started.wait(timeout: .now() + 3) == .success)
    precondition(process.requested == view.selectedCapacity)
    precondition(mgr.rcNativeCallInFlight && mgr.rcrunning)
    let second = Dock(mgr)
    second.applySelectedCapacity()
    precondition(!second.isApplying)
    precondition(!mgr.beginExclusiveRemoteCall(label: "theme", expectedSession: process))
    if unhealthy { process.lastCallTimedOut = true }
    process.proceed.signal()
    drain { !view.isApplying }
    precondition(!mgr.rcNativeCallInFlight && !mgr.rcrunning)
    precondition(mgr.rcSafetyLocked == unhealthy)
    precondition(view.alert!.message.contains(unhealthy ? "could not be verified" : "now accepts 5"))
}
for invalid in [Int.min, 0, 50, Int.max] {
    let mgr = Manager(), view: Dock
    view = Dock(mgr); view.selectedCapacity = invalid
    view.applySelectedCapacity()
    drain { view.alert != nil }
    precondition(!mgr.rcNativeCallInFlight && mgr.sbProc!.requested == 0)
}
for (enabled, requested) in [(false, 7), (false, 11), (true, 51)] {
    let mgr = Manager(), view = Dock(mgr)
    view.allowExtendedCapacity = enabled
    view.applyDockCapacity(requested)
    drain { view.alert != nil }
    precondition(!mgr.rcNativeCallInFlight && mgr.sbProc!.requested == 0)
}
for requested in [4, 7, 10, 11, 50] {
    let mgr = Manager(), view = Dock(mgr)
    view.allowExtendedCapacity = true
    view.applyDockCapacity(requested)
    let process = mgr.sbProc!
    precondition(process.started.wait(timeout: .now() + 3) == .success)
    precondition(process.requested == requested)
    process.proceed.signal()
    drain { !view.isApplying }
    precondition(!mgr.rcNativeCallInFlight && !mgr.rcrunning)
    precondition(view.alert!.message.contains(requested > 6 ? "reported success" : "now accepts 4"))
}
do {
    let mgr = Manager(), view: Dock
    view = Dock(mgr); mgr.rcready = false
    view.applySelectedCapacity() // failed initialization must not use an incidental ready session
    drain { !view.isApplying }
    precondition(mgr.sbProc!.requested == 0)
    UIApplication.shared.applicationState = .background
    view.applySelectedCapacity()
    precondition(!view.isApplying && !mgr.rcNativeCallInFlight)
}
print("PASS: Dock owns session through completion; competing themes rejected; timeout cannot report success; extended 7–50 requires opt-in; invalid capacities/background/failed init send nothing")
}
MainActor.assumeIsolated { verifyCapacity() }
'''
with tempfile.TemporaryDirectory(prefix="eagle-dock-operation-") as directory:
    directory = Path(directory)
    code = directory / "main.swift"
    code.write_text(swift)
    binary = directory / "verify"
    access = root / app_source_path("EagleAdapters/Access")
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor", "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift")),
        str(access / "EagleRemoteCallSessionStore.swift"),
        str(access / "EagleRemoteCallSessionValidator.swift"),
        str(access / "EagleRemoteCallExclusiveCoordinator.swift"), str(code), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary)], check=True)
