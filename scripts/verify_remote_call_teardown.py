#!/usr/bin/env python3
"""Exercise managed RemoteCall teardown and quarantined ownership with a fake transport."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
access = root / app_source_path("EagleAdapters/Access")

harness = r'''
import Foundation

nonisolated final class RemoteCall: Sendable {
    let result: Int32
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    init(result: Int32 = 0) { self.result = result }
    func destroy() -> Int32 {
        precondition(!Thread.isMainThread)
        entered.signal(); proceed.wait()
        return result
    }
}

nonisolated struct EagleRemoteCallFactory {
    func destroy(_ session: RemoteCall?) -> Int32 { session?.destroy() ?? 0 }
}

final class Host: EagleRemoteCallTeardownHost {
    let store = EagleRemoteCallSessionStore()
    var rcready = false
    var rcrunning = false
    var rcSafetyLocked = false
    var rcLastError: String?
    var sbProc: RemoteCall? { store.session }
    func logmsg(_ message: String) {}
    func quarantineRemoteCall(reason: String) {
        rcSafetyLocked = true
        rcLastError = reason
        rcready = false
        rcrunning = false
    }
}

func admission(locked: Bool = false) -> EagleRemoteCallAdmission {
    EagleRemoteCallAdmission(
        fileOperationInProgress: false, remoteRunning: false,
        freshSessionInFlight: false, nativeCallInFlight: false,
        safetyLocked: locked
    )
}

func until(_ predicate: () -> Bool) {
    let deadline = Date().addingTimeInterval(2)
    while !predicate() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.005))
    }
    precondition(predicate(), "Teardown callback did not finish")
}

func runScenarios() {
    let coordinator = EagleRemoteCallTeardownCoordinator()
    do {
        let host = Host(), failed = RemoteCall(result: -1)
        host.store.replaceSession(failed); host.rcready = true
        var callbacks = 0
        coordinator.destroy(admission: admission(), store: host.store, host: host) { callbacks += 1 }
        precondition(host.store.session == nil && host.sbProc == nil && host.rcrunning)
        precondition(failed.entered.wait(timeout: .now() + 2) == .success)
        failed.proceed.signal(); until { callbacks == 1 }
        precondition(host.rcSafetyLocked && !host.rcready && !host.rcrunning)
        precondition(host.store.session == nil && host.sbProc == nil)
        precondition(host.store.quarantinedSessions.contains(where: { $0 === failed }))
        host.store.resetTransientLifecycle()
        precondition(host.store.quarantinedSessions.contains(where: { $0 === failed }))
    }
    do {
        let host = Host(), old = RemoteCall(result: -1), replacement = RemoteCall()
        host.store.replaceSession(old); host.rcready = true
        var callbacks = 0
        coordinator.destroy(admission: admission(), store: host.store, host: host) { callbacks += 1 }
        precondition(old.entered.wait(timeout: .now() + 2) == .success)
        host.store.advanceGeneration(); host.store.replaceSession(replacement)
        old.proceed.signal(); until { callbacks == 1 }
        precondition(host.rcSafetyLocked && host.store.session === replacement)
        precondition(host.store.quarantinedSessions.contains(where: { $0 === old }))
        precondition(!host.store.quarantinedSessions.contains(where: { $0 === replacement }))
    }
    do {
        let host = Host(), old = RemoteCall()
        host.store.replaceSession(old); host.rcready = true
        var callbacks = 0
        coordinator.destroy(admission: admission(), store: host.store, host: host) { callbacks += 1 }
        precondition(old.entered.wait(timeout: .now() + 2) == .success)
        old.proceed.signal(); until { callbacks == 1 }
        precondition(!host.rcSafetyLocked && !host.rcready && !host.rcrunning)
        precondition(host.store.session == nil && host.store.quarantinedSessions.isEmpty)
    }
    do {
        let host = Host(), old = RemoteCall()
        host.store.replaceSession(old); host.rcready = true
        var callbacks = 0
        coordinator.destroy(admission: admission(locked: true), store: host.store, host: host) { callbacks += 1 }
        precondition(callbacks == 1 && host.store.session === old)
        precondition(old.entered.wait(timeout: .now()) == .timedOut)
    }
    print("PASS: teardown success, failure, stale failure, quarantine ownership and admission")
}

MainActor.assumeIsolated { runScenarios() }
'''

with tempfile.TemporaryDirectory(prefix="eagle-remote-teardown-") as directory:
    source = Path(directory) / "main.swift"
    source.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift")),
        str(access / "EagleRemoteCallSessionStore.swift"),
        str(access / "EagleRemoteCallHandoff.swift"),
        str(access / "EagleRemoteCallTeardownCoordinator.swift"),
        str(source), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary)], check=True, timeout=15)
