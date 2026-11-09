#!/usr/bin/env python3
"""Exercise production lifecycle methods with a fake OS and transport on macOS.

No device, kernel access, or SpringBoard mutations are performed.
"""
from pathlib import Path
import subprocess
import tempfile
from textwrap import indent

repo = Path(__file__).resolve().parents[1]
source = (repo / "lara/classes/laramgr.swift").read_text()

def block(marker):
    start = source.index(marker)
    opening = source.index("{", start)
    end, depth = opening + 1, 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]

methods = "\n".join(block(marker) for marker in [
    "func remoteAppDidEnterBackground()", "func remoteAppDidBecomeActive()",
    "private func beginRemoteBackgroundTask()", "private func endRemoteBackgroundTask()",
    "private func finishRemoteWorkIfIdle()", "private var remoteCallAdmission:",
    "func quarantineRemoteCall(", "func publishRemoteCallSafetyLock(", "func rcdestroy(",
])
running = block("@Published var rcrunning:").replace("@Published ", "")
safety = source[source.index("@Published private var remoteSafety ="):
                source.index("    @Published var showrespring:")]
prefix = r'''
import Foundation
import Combine
struct UIBackgroundTaskIdentifier: Equatable {
    let value: Int
    static let invalid = Self(value: -1)
}
final class UIApplication {
    static let shared = UIApplication()
    var serial = 0
    var handlers: [Int: () -> Void] = [:]
    func beginBackgroundTask(withName: String, expirationHandler: @escaping () -> Void) -> UIBackgroundTaskIdentifier {
        serial += 1; handlers[serial] = expirationHandler
        return UIBackgroundTaskIdentifier(value: serial)
    }
    func endBackgroundTask(_ task: UIBackgroundTaskIdentifier) {
        precondition(handlers.removeValue(forKey: task.value) != nil, "Duplicate task end")
    }
    func expire() { Array(handlers.values).forEach { $0() } }
}
nonisolated final class RemoteCall: Sendable {
    let result: Int32
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    init(result: Int32 = 0) { self.result = result }
    func destroy() -> Int32 {
        precondition(!Thread.isMainThread, "Native teardown must run on a worker")
        entered.signal()
        proceed.wait()
        return result
    }
}
nonisolated struct EagleRemoteCallFactory {
    func destroy(_ session: RemoteCall?) -> Int32 { session?.destroy() ?? 0 }
}
final class Manager: ObservableObject, EagleRemoteCallTeardownHost, EagleRemoteCallSafetyHost {
    var fileopinprogress = false
    let remoteSessions = EagleRemoteCallSessionStore()
    var dsrunning = false
    var rcready = false
    var rcfailed = false
    var rcLastError: String?
    private var remoteBackgroundTask = UIBackgroundTaskIdentifier.invalid
    private var remoteCleanupPending = false
    private var appIsBackgrounded = false
    private(set) var messages: [String] = []
    func logmsg(_ message: String) { messages.append(message) }
'''
tests = r'''
}
func drain() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}
func session(_ manager: Manager, result: Int32 = 0) -> RemoteCall {
    let remote = RemoteCall(result: result)
    manager.remoteSessions.replaceSession(remote)
    manager.rcready = true
    return remote
}
'''
scenarios = r'''
// Quarantine publishes the lock, invalidates preparation and retains active ownership.
do {
    let m = Manager(); let remote = session(m)
    check(!m.rcSafetyLocked && m.rcSafetyReason == nil, "New process starts unlocked")
    let generation = m.remoteSessions.advanceGeneration()
    m.remoteSessions.beginFreshSession()
    check(m.remoteSessions.beginExclusiveCall(label: "pending"), "Exclusive setup failed")
    m.rcrunning = true
    var notifications = 0
    let observer = m.objectWillChange.sink { notifications += 1 }
    m.quarantineRemoteCall(reason: "timed out")
    check(m.rcSafetyLocked && m.rcSafetyReason == "timed out", "Lock state was not published")
    check(notifications > 0, "SwiftUI manager observers must still receive lock changes")
    check(!m.remoteSessions.isCurrent(generation: generation), "Late preparation was not invalidated")
    check(!m.remoteSessions.freshSessionInFlight && m.rcfailed && !m.rcready && !m.rcrunning,
          "Quarantine status was not updated")
    check(m.remoteSessions.nativeCallInFlight && m.remoteSessions.nativeCallLabel == "pending",
          "Quarantine must not release in-flight native ownership")
    check(m.remoteSessions.session === remote && remote.entered.wait(timeout: .now()) == .timedOut,
          "Quarantine must retain the native session without teardown")
    m.quarantineRemoteCall(reason: "")
    check(m.rcSafetyLocked && m.rcSafetyReason == "" && m.rcLastError == "",
          "Even an empty diagnostic must not clear the lock")
    observer.cancel()
    _ = m.remoteSessions.endExclusiveCall(label: "pending")
    m.rcrunning = false; drain()
    check(UIApplication.shared.handlers.isEmpty, "Quarantine leaves no idle assertion")
}
// Going home while Apply is running must wait, then clean exactly once.
do {
    let m = Manager(); let remote = session(m)
    m.fileopinprogress = true
    m.remoteAppDidEnterBackground()
    check(remote.entered.wait(timeout: .now()) == .timedOut, "Dock recipe write must defer session teardown")
    m.fileopinprogress = false
    m.remoteAppDidBecomeActive()
    check(UIApplication.shared.handlers.isEmpty, "Recipe reservation ends after returning to foreground")
}
do {
    let m = Manager(); let remote = session(m)
    m.rcrunning = true
    check(m.remoteSessions.beginExclusiveCall(label: "apply"), "Exclusive setup failed")
    m.remoteAppDidEnterBackground(); m.remoteAppDidEnterBackground()
    check(remote.entered.wait(timeout: .now()) == .timedOut, "Must not destroy an active operation")
    check(UIApplication.shared.handlers.count == 1, "Only one assertion for duplicate background events")
    check(m.remoteSessions.endExclusiveCall(label: "apply") == .finished, "Exclusive cleanup failed")
    m.rcrunning = false; drain()
    check(remote.entered.wait(timeout: .now() + 1) == .success, "Deferred cleanup must run")
    m.remoteAppDidEnterBackground()
    remote.proceed.signal(); drain()
    check(m.remoteSessions.session == nil && !m.rcrunning, "Cleanup clears transport and running state")
    check(UIApplication.shared.handlers.isEmpty, "Cleanup must release execution assertion")
    check(remote.entered.wait(timeout: .now()) == .timedOut, "Must not destroy twice")
}
// Returning before completion cancels pending background cleanup.
do {
    let m = Manager(); let remote = session(m)
    m.rcrunning = true; m.remoteAppDidEnterBackground(); m.remoteAppDidBecomeActive()
    m.rcrunning = false; drain()
    check(m.remoteSessions.session === remote, "Foreground return preserves usable session")
    check(remote.entered.wait(timeout: .now()) == .timedOut, "Foreground must not trigger teardown")
    check(UIApplication.shared.handlers.isEmpty, "Foreground idle releases assertion")
}
// Expiration locks further changes, but never destroys a live native call.
do {
    let m = Manager(); let remote = session(m)
    m.rcrunning = true
    check(m.remoteSessions.beginExclusiveCall(label: "apply"), "Exclusive setup failed")
    m.remoteAppDidEnterBackground()
    UIApplication.shared.expire()
    check(m.rcSafetyLocked, "Expired work must be quarantined")
    check(remote.entered.wait(timeout: .now()) == .timedOut, "Expiration cannot destroy in-flight work")
    check(m.remoteSessions.endExclusiveCall(label: "apply") == .finished, "Exclusive cleanup failed")
    m.rcrunning = false; drain()
    check(UIApplication.shared.handlers.isEmpty, "Expired assertion must end once")
}
// A failed teardown is never reported as success or made reusable.
do {
    let m = Manager(); let remote = session(m, result: -1)
    m.remoteAppDidEnterBackground()
    check(remote.entered.wait(timeout: .now() + 1) == .success, "Idle background cleanup starts")
    remote.proceed.signal(); drain()
    check(m.rcSafetyLocked && !m.rcready, "Failed cleanup must lock retries")
    check(m.remoteSessions.session === remote, "Failed cleanup must retain the original session")
    var rejected = false
    m.rcdestroy { rejected = true }
    check(rejected && remote.entered.wait(timeout: .now()) == .timedOut, "Quarantined session was retried")
    check(UIApplication.shared.handlers.isEmpty, "Failed cleanup releases assertion")
}
// A stale failure must never restore the old session or clear a newer operation.
do {
    let m = Manager(); let old = session(m, result: -1)
    var completions = 0
    m.rcdestroy {
        check(Thread.isMainThread, "Teardown completion must run on the main thread")
        completions += 1
    }
    check(old.entered.wait(timeout: .now() + 1) == .success, "Old teardown did not start")
    check(m.remoteSessions.session == nil && m.rcrunning, "Teardown did not detach the old session")
    m.remoteSessions.advanceGeneration()
    let replacement = session(m)
    old.proceed.signal(); drain()
    check(completions == 1, "Stale teardown must still finish its callback")
    check(m.remoteSessions.session === replacement && m.rcrunning && m.rcready,
          "Stale teardown changed the replacement state")
    check(!m.rcSafetyLocked, "Stale teardown quarantined the replacement")
    check(m.messages.last == "ignored stale remote call teardown result",
          "Stale teardown reported a lock for the replacement")
    m.rcrunning = false; drain()
    check(UIApplication.shared.handlers.isEmpty, "Replacement leaves no assertion")
}
// Preparation can finish after the background notification.
do {
    let m = Manager(); m.rcrunning = true; m.remoteSessions.beginFreshSession()
    m.remoteAppDidEnterBackground()
    let remote = session(m); m.remoteSessions.endFreshSession(); m.rcrunning = false; drain()
    check(remote.entered.wait(timeout: .now() + 1) == .success, "Late preparation must also be cleaned")
    remote.proceed.signal(); drain()
    check(UIApplication.shared.handlers.isEmpty, "Late preparation leaves no assertion")
}
print("PASS: background Apply, foreground return, duplicate events, expiration, teardown failure and stale completion, late preparation")
'''
with tempfile.TemporaryDirectory(prefix="eagle-lifecycle-qa-") as temp:
    swift = Path(temp) / "main.swift"
    swift.write_text(
        prefix + safety + running + "\n" + methods + tests
        + "\n@MainActor func runScenarios() {\n" + indent(scenarios, "    ")
        + "}\nMainActor.assumeIsolated { runScenarios() }\n"
    )
    binary = Path(temp) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        str(repo / "lara/EagleCore/Access/EagleRemoteCallAdmission.swift"),
        str(repo / "lara/EagleCore/Access/EagleRemoteCallSafetyState.swift"),
        str(repo / "lara/EagleAdapters/Access/EagleRemoteCallSafetyCoordinator.swift"),
        str(repo / "lara/EagleAdapters/Access/EagleRemoteCallSessionStore.swift"),
        str(repo / "lara/EagleAdapters/Access/EagleRemoteCallTeardownCoordinator.swift"),
        str(swift), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary)], check=True, timeout=15)
