#!/usr/bin/env python3
"""Exercise Eagle's real manual KRW transfer admission and late-result handling."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def block(source: str, marker: str) -> str:
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def main():
    root = Path(__file__).resolve().parents[1]
    manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
    admission = block(manager, "private var remoteCallAdmission:")
    transfer = block(manager, "func stashKRWToLaunchd(")
    fixture = r'''
import Foundation

final class UIApplication {
    static let shared = UIApplication()
    enum State { case active, background }
    var applicationState = State.active
}

nonisolated final class Controls: @unchecked Sendable {
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    var result = true
}

nonisolated struct Factory {
    let controls: Controls
    func transferKRWToLaunchd() -> Bool {
        precondition(!Thread.isMainThread)
        controls.entered.signal()
        controls.proceed.wait()
        return controls.result
    }
    func lastError() -> String? { "native transfer failed" }
}

@MainActor final class Store {
    var generation: UInt64 = 0
    var daemonRunning = false
    var freshSessionInFlight = false
    var nativeCallInFlight = false
    @discardableResult func advanceGeneration() -> UInt64 {
        generation &+= 1
        return generation
    }
    func isCurrent(generation candidate: UInt64) -> Bool { generation == candidate }
}

@MainActor final class Manager {
    var dsready = true
    var dsrunning = false
    var fileopinprogress = false
    var rcrunning = false
    var rcSafetyLocked = false
    var rcLastError: String?
    let remoteSessions = Store()
    let controls = Controls()
    var remoteFactory: Factory { Factory(controls: controls) }
    var messages: [String] = []
    func logmsg(_ message: String) { messages.append(message) }
''' + admission + '\n' + transfer + r'''
}

@MainActor func until(_ predicate: () -> Bool) {
    let deadline = Date().addingTimeInterval(2)
    while !predicate() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.005))
    }
    precondition(predicate(), "Transfer callback did not finish")
}

@MainActor func runScenarios() {
    let gates: [(Manager) -> Void] = [
        { $0.dsready = false }, { $0.dsrunning = true },
        { $0.fileopinprogress = true }, { $0.rcrunning = true },
        { $0.rcSafetyLocked = true },
        { $0.remoteSessions.freshSessionInFlight = true },
        { $0.remoteSessions.nativeCallInFlight = true },
        { $0.remoteSessions.daemonRunning = true },
        { _ in UIApplication.shared.applicationState = .background },
    ]
    for gate in gates {
        let manager = Manager()
        UIApplication.shared.applicationState = .active
        gate(manager)
        var result: Bool?
        manager.stashKRWToLaunchd { result = $0 }
        precondition(result == false &&
                     manager.controls.entered.wait(timeout: .now()) == .timedOut)
    }
    UIApplication.shared.applicationState = .active

    do {
        let manager = Manager()
        var result: Bool?
        manager.stashKRWToLaunchd { result = $0 }
        precondition(manager.rcrunning && result == nil)
        precondition(manager.controls.entered.wait(timeout: .now() + 2) == .success)
        manager.controls.proceed.signal()
        until { result != nil }
        precondition(result == true && !manager.rcrunning && manager.rcLastError == nil)
    }
    do {
        let manager = Manager()
        manager.controls.result = false
        var result: Bool?
        manager.stashKRWToLaunchd { result = $0 }
        precondition(manager.controls.entered.wait(timeout: .now() + 2) == .success)
        manager.controls.proceed.signal()
        until { result != nil }
        precondition(result == false && !manager.rcrunning &&
                     manager.rcLastError == "native transfer failed")
    }
    do {
        let manager = Manager()
        var result: Bool?
        manager.stashKRWToLaunchd { result = $0 }
        precondition(manager.controls.entered.wait(timeout: .now() + 2) == .success)
        manager.remoteSessions.advanceGeneration()
        manager.rcSafetyLocked = true
        manager.rcLastError = "background expired"
        manager.rcrunning = false
        manager.controls.proceed.signal()
        until { result != nil }
        precondition(result == false && manager.rcLastError == "background expired")
        precondition(!manager.messages.contains("(persist) manual KRW transfer to launchd succeeded"))
    }
    do {
        let manager = Manager()
        var result: Bool?
        manager.stashKRWToLaunchd { result = $0 }
        precondition(manager.controls.entered.wait(timeout: .now() + 2) == .success)
        manager.remoteSessions.advanceGeneration()
        manager.controls.proceed.signal()
        until { result != nil }
        precondition(result == false && manager.rcrunning,
                     "Stale transfer must not clear a newer operation's running state")
    }
    print("PASS: persistence transfer rejects busy/locked/background states and ignores stale native success")
}

MainActor.assumeIsolated { runScenarios() }
'''
    with tempfile.TemporaryDirectory(prefix="eagle-persistence-admission-") as directory:
        work = Path(directory)
        source = work / "main.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors",
            str(root / app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift")),
            str(source), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
