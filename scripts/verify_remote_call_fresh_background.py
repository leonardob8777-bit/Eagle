#!/usr/bin/env python3
"""Exercise fresh preparation and background quarantine together with a fake transport."""
import ast
from eagle_project_paths import app_source_path
from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
# Reuse only the existing transport/host fixture constants, not its test runner.
tree = ast.parse((root / "scripts/verify_remote_call_fresh_session.py").read_text())
constants = {node.targets[0].id: ast.literal_eval(node.value) for node in tree.body
             if isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name)
             and node.targets[0].id in ("prefix", "tests")}
prefix = constants["prefix"].replace(
    "final class Host: EagleRemoteCallFreshSessionHost, EagleRemoteCallSafetyHost {",
    "final class Host: EagleRemoteCallFreshSessionHost, EagleRemoteCallSafetyHost, EagleRemoteCallBackgroundHost {\n"
    "    var dsrunning = false\n"
    '    func rcdestroy(completion: (() -> Void)?) { fatalError("Unexpected teardown") }\n',
)
manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
methods = "\n".join(declaration(manager, marker) for marker in (
    "private var remoteCallAdmission:", "var sbProc: RemoteCall?",
    "private func remoteCallSessionIssue(", "func prepareFreshRemoteCall(",
    "func quarantineRemoteCall(", "func publishRemoteCallSafetyLock(",
))
helpers = constants["tests"][constants["tests"].index("func entered("):constants["tests"].index("func runScenarios()")]
scenarios = r'''
struct EagleRemoteBackgroundTask {}
@MainActor struct EagleRemoteBackgroundTasks {
    static var expiration: (@MainActor @Sendable () -> Void)?
    func begin(expiration: @escaping @MainActor @Sendable () -> Void) -> EagleRemoteBackgroundTask? {
        Self.expiration = expiration
        return EagleRemoteBackgroundTask()
    }
    func end(_ task: EagleRemoteBackgroundTask) { Self.expiration = nil }
}

func runBackgroundScenarios() {
    let plan = EagleRemoteCallFactory.plan
    var retained: [(Host, () -> Int)] = []
    for duringCleanup in [true, false] {
        let host = Host()
        let previous = RemoteCall()
        if duringCleanup { host.sbProc = previous }
        let candidate = RemoteCall()
        plan.configure(candidate)
        var callbacks = 0
        host.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
            precondition(Thread.isMainThread && session == nil)
            precondition(error == "Background time expired before the remote operation completed")
            precondition(host.rcfailed && !host.rcready && !host.rcrunning)
            precondition(!host.remoteSessions.freshSessionInFlight)
            rejectRetry(host) // The safety lock must precede failure delivery.
            callbacks += 1
        }
        if duringCleanup { entered(previous.entered) }
        else { until { !plan.snapshot().isEmpty }; entered(plan.entered) }
        precondition(host.rcrunning && host.remoteSessions.freshSessionInFlight)
        let background = EagleRemoteCallBackgroundCoordinator()
        background.appDidEnterBackground(store: host.remoteSessions, host: host)
        guard let expire = EagleRemoteBackgroundTasks.expiration else { fatalError("Missing expiration") }
        expire()
        precondition(callbacks == 1 && host.rcSafetyLocked)
        expire() // Duplicate/stale OS callbacks cannot complete the attempt twice.
        if duringCleanup {
            previous.proceed.signal()
            entered(previous.finished)
            drain()
            precondition(plan.snapshot().isEmpty, "Quarantine must prevent candidate creation")
        } else {
            plan.proceed.signal()
            until { candidate.entered.wait(timeout: .now()) == .success }
            candidate.proceed.signal()
            entered(candidate.finished)
        }
        background.appDidBecomeActive(store: host.remoteSessions, host: host)
        precondition(host.rcSafetyLocked && host.remoteSessions.session == nil)
        precondition(callbacks == 1)
        retained.append((host, { callbacks }))
    }
    drain(4.2) // Exceed the real minimum deadline after both cancellations.
    for (host, count) in retained {
        precondition(count() == 1 && host.rcSafetyLocked && host.remoteSessions.session == nil)
    }
    let control = Host()
    let valid = RemoteCall()
    plan.configure(valid)
    var completed = 0
    control.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
        precondition(session === valid && error == nil)
        completed += 1
    }
    until { !plan.snapshot().isEmpty }
    entered(plan.entered)
    plan.proceed.signal()
    until { completed == 1 }
    precondition(control.rcready && !control.rcSafetyLocked)
    // A later quarantine has no completed preparation left to notify.
    control.quarantineRemoteCall(reason: "subsequent operation")
    precondition(completed == 1)
    print("PASS: background expiry during teardown/creation completes once, locks retries before callback, preserves quarantine and discards late native work; normal creation unaffected")
}
MainActor.assumeIsolated { runBackgroundScenarios() }
'''
with tempfile.TemporaryDirectory(prefix="eagle-fresh-background-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(prefix + methods + "\n}\n" + helpers + scenarios)
    binary = work / "verify"
    access = root / app_source_path("EagleAdapters/Access")
    files = [
        root / app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift"),
        root / app_source_path("EagleCore/Access/EagleRemoteCallSafetyState.swift"),
        *[access / name for name in (
            "EagleRemoteCallSafetyCoordinator.swift", "EagleRemoteCallSessionStore.swift",
            "EagleRemoteCallHandoff.swift",
            "EagleRemoteCallSessionValidator.swift", "EagleRemoteCallFreshSessionCoordinator.swift",
            "EagleRemoteCallBackgroundCoordinator.swift",
        )],
    ]
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-warnings-as-errors", *map(str, files), str(main), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary)], check=True, timeout=15)
