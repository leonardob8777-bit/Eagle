#!/usr/bin/env python3
"""Run the production operation gates with fake sessions; never touches a device."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()

def method(marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]

swift = r'''
import Foundation
nonisolated final class RemoteCall {
    let pid = 42 // PID equality alone cannot distinguish replaced sessions.
    var destroyed = false
    var healthy = true
    var reads = 0
    var isHealthy: Bool {
        precondition(!destroyed, "Touched destroyed native session")
        reads += 1
        return healthy
    }
    var lastCallTimedOut = false
    var lastError: String?
}
nonisolated func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 { 42 }
final class UIApplication {
    static let shared = UIApplication()
    enum State { case active, background }
    var applicationState = State.active
}
final class Manager: EagleRemoteCallExclusiveHost {
    let remoteSessions = EagleRemoteCallSessionStore()
    var fileopinprogress = false
    var storedSBProc: RemoteCall? {
        get { remoteSessions.session }
        set { remoteSessions.replaceSession(newValue) }
    }
    var rcready = true
    var rcrunning = false
    var rcNativeCallInFlight: Bool { remoteSessions.nativeCallInFlight }
    var rcSafetyLocked = false
    var rcNativeCallLabel: String? { remoteSessions.nativeCallLabel }
    var rcLastError: String?
    var validationCount: Int { remoteSessions.session?.reads ?? 0 }
    func logmsg(_ message: String) {}
'''
swift += "\n".join(method(marker) for marker in [
    "private var remoteCallAdmission:", "func beginExclusiveRemoteCall(", "func endExclusiveRemoteCall(",
])
swift += r'''
}
func runScenarios() {
// A resumed continuation must not acquire a different session after cleanup.
do {
    let manager = Manager(); let session = RemoteCall(); manager.storedSBProc = session
    manager.fileopinprogress = true
    precondition(!manager.beginExclusiveRemoteCall(label: "during-recipe", expectedSession: session))
    precondition(manager.validationCount == 0)
}
do {
    let manager = Manager()
    let old = RemoteCall(); old.destroyed = true
    let current = RemoteCall(); manager.storedSBProc = current
    precondition(!manager.beginExclusiveRemoteCall(label: "stale", expectedSession: old))
    precondition(manager.validationCount == 0 && !manager.rcNativeCallInFlight)
    precondition(manager.beginExclusiveRemoteCall(label: "current", expectedSession: current))
    manager.endExclusiveRemoteCall(label: "current")
}
// Late/duplicate completions cannot unlock the current owner or admit a rival.
for index in 0..<100 {
    let manager = Manager(); let session = RemoteCall(); manager.storedSBProc = session
    let owner = "apply-\(index)"
    precondition(manager.beginExclusiveRemoteCall(label: owner, expectedSession: session))
    for stale in ["previous", "restore", "download", "previous"] {
        manager.endExclusiveRemoteCall(label: stale)
        precondition(manager.rcNativeCallInFlight && manager.rcrunning)
        precondition(manager.rcNativeCallLabel == owner)
        precondition(!manager.beginExclusiveRemoteCall(label: "rival", expectedSession: session))
    }
    manager.endExclusiveRemoteCall(label: owner)
    precondition(!manager.rcNativeCallInFlight && !manager.rcrunning)
    precondition(manager.beginExclusiveRemoteCall(label: "next", expectedSession: session))
    manager.endExclusiveRemoteCall(label: owner)
    precondition(manager.rcNativeCallLabel == "next" && manager.rcNativeCallInFlight)
    manager.endExclusiveRemoteCall(label: "next")
    manager.endExclusiveRemoteCall(label: "next")
    precondition(!manager.rcNativeCallInFlight)
}
// Existing foreground, safety and readiness gates must remain intact.
do {
    let manager = Manager(); let session = RemoteCall(); manager.storedSBProc = session
    UIApplication.shared.applicationState = .background
    precondition(!manager.beginExclusiveRemoteCall(label: "background", expectedSession: session))
    UIApplication.shared.applicationState = .active
    manager.rcSafetyLocked = true
    precondition(!manager.beginExclusiveRemoteCall(label: "locked", expectedSession: session))
    manager.rcSafetyLocked = false; manager.rcready = false
    precondition(!manager.beginExclusiveRemoteCall(label: "not-ready", expectedSession: session))
    precondition(manager.validationCount == 0)
}
// A stale or unhealthy current object is rejected by the real validator.
for timedOut in [false, true] {
    let manager = Manager(); let session = RemoteCall(); manager.storedSBProc = session
    session.healthy = timedOut
    session.lastCallTimedOut = timedOut
    precondition(!manager.beginExclusiveRemoteCall(label: "invalid", expectedSession: session))
    precondition(manager.validationCount == 1 && !manager.rcready && !manager.rcrunning)
    precondition(!manager.rcNativeCallInFlight && manager.rcNativeCallLabel == nil)
    precondition(manager.rcLastError == (timedOut ? "SpringBoard RemoteCall timed out" : "SpringBoard RemoteCall is unhealthy"))
}
// Missing objects and active reservations fail before any native validation.
do {
    let manager = Manager(); let expected = RemoteCall(); expected.destroyed = true
    precondition(!manager.beginExclusiveRemoteCall(label: "missing", expectedSession: expected))
    precondition(expected.reads == 0)
    let current = RemoteCall(); manager.storedSBProc = current
    precondition(manager.remoteSessions.beginExclusiveCall(label: "owner"))
    precondition(!manager.beginExclusiveRemoteCall(label: "rival", expectedSession: current))
    precondition(current.reads == 0 && manager.rcNativeCallLabel == "owner")
}
print("PASS: replaced sessions rejected before native access; 100 late-completion sequences preserve ownership; admission and live validation intact")
}
MainActor.assumeIsolated { runScenarios() }
'''
with tempfile.TemporaryDirectory(prefix="eagle-ownership-qa-") as work:
    path = Path(work) / "main.swift"
    path.write_text(swift)
    executable = Path(work) / "verify"
    access = root / app_source_path("EagleAdapters/Access")
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift")),
        str(access / "EagleRemoteCallSessionStore.swift"),
        str(access / "EagleRemoteCallSessionValidator.swift"),
        str(access / "EagleRemoteCallExclusiveCoordinator.swift"),
        str(path), "-o", str(executable),
    ], check=True, timeout=55)
    subprocess.run([str(executable)], check=True, timeout=10)
