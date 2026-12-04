#!/usr/bin/env python3
"""Verify Eagle owns RemoteCall session and serialized lifecycle state."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-remote-session-store-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Foundation

final class RemoteCall {}

@MainActor func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

@MainActor func runScenarios() {
let store = EagleRemoteCallSessionStore()
let first = RemoteCall()
let second = RemoteCall()
require(store.session == nil, "Store must begin empty")
store.replaceSession(first)
require(store.session === first, "Session identity changed")
require(store.detachSession() === first && store.session == nil, "Detach did not transfer ownership")
store.replaceSession(second)

let generation = store.advanceGeneration()
require(store.isCurrent(generation: generation), "Current generation was rejected")
_ = store.advanceGeneration()
require(!store.isCurrent(generation: generation), "Stale generation was accepted")

store.beginFreshSession()
require(store.freshSessionInFlight, "Fresh preparation was not recorded")
store.endFreshSession()
require(!store.freshSessionInFlight, "Fresh preparation did not end")

require(store.beginExclusiveCall(label: "dock"), "Exclusive call did not begin")
require(!store.beginExclusiveCall(label: "island"), "Overlapping exclusive call was accepted")
require(store.endExclusiveCall(label: "island") == .labelMismatch(active: "dock"),
        "Mismatched completion changed the active call")
require(store.nativeCallInFlight, "Mismatch ended the active call")
require(store.endExclusiveCall(label: "dock") == .finished, "Matching call did not finish")
require(store.endExclusiveCall(label: "dock") == .notRunning, "Duplicate completion was accepted")

var order: [String] = []
let firstRequest = EagleRemoteCallDaemonRequest(
    serviceName: "first", framework: nil, process: "one", migbypass: false,
    completion: { _ in order.append("one") }
)
let secondRequest = EagleRemoteCallDaemonRequest(
    serviceName: "second", framework: "Framework", process: "two", migbypass: true,
    completion: { _ in order.append("two") }
)
store.enqueueDaemon(firstRequest)
store.enqueueDaemon(secondRequest)
require(store.dequeueDaemon()?.process == "one", "Daemon queue is not FIFO")
require(store.dequeueDaemon()?.process == "two", "Second daemon request was lost")
require(store.dequeueDaemon() == nil, "Empty daemon queue returned a request")
store.beginDaemon()
require(store.daemonRunning, "Daemon lifecycle did not begin")
store.endDaemon()
require(!store.daemonRunning, "Daemon lifecycle did not end")

store.beginFreshSession()
require(store.beginExclusiveCall(label: "reset"), "Reset setup failed")
store.resetTransientLifecycle()
require(!store.freshSessionInFlight && !store.nativeCallInFlight,
        "Prepare reset retained transient lifecycle state")
require(store.session === second, "Lifecycle reset discarded the owned session")
store.replaceSession(nil)
let quarantined = RemoteCall()
store.retainQuarantinedSession(quarantined)
store.retainQuarantinedSession(quarantined)
require(store.session == nil && store.quarantinedSessions.count == 1,
        "Quarantined transport was exposed or retained twice")
store.resetTransientLifecycle()
require(store.session == nil && store.quarantinedSessions.first === quarantined,
        "Transient reset released a quarantined transport")
print("PASS: RemoteCall session ownership, generations, exclusive calls and daemon queue")
}
MainActor.assumeIsolated { runScenarios() }
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            str(root / app_source_path("EagleAdapters/Access/EagleRemoteCallSessionStore.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
