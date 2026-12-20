#!/usr/bin/env python3
"""Exercise production diagnostic batching with worker bursts, without an engine."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
bridge = '''@MainActor final class Logger {
    var messages: [String] = []
    func log(_ message: String) { precondition(Thread.isMainThread); messages.append(message) }
    func presentNativeLog(_ message: String) {
        precondition(Thread.isMainThread)
        DispatchQueue.main.async { self.messages.append(message) }
    }
}
let globallogger = Logger()
@MainActor final class Host {
    nonisolated private let prepareDiagnostics = EaglePrepareDiagnosticBuffer()
    let logHistory = EagleLogHistory()
    var dsrunning = true
    var dsprogress = 0.0
    var prepareAttemptID: String?
''' + "\n".join(declaration(manager, marker) for marker in [
    "    nonisolated func enqueueDSLog(", "    nonisolated func enqueueDSProgress(",
    "    private func consumePrepareDiagnostics(",
    "    func installPrepareAttempt(",
    "    func flushPrepareDiagnostics(",
]) + "\n}\n"
fixture = r'''
import Foundation

@MainActor func waitFor(_ predicate: () -> Bool) {
    let deadline = Date().addingTimeInterval(2)
    repeat {
        if predicate() { return }
        RunLoop.current.run(until: Date().addingTimeInterval(0.005))
    } while Date() < deadline
    preconditionFailure("Missing diagnostic delivery")
}

@MainActor func runScenarios() {
    let buffer = EaglePrepareDiagnosticBuffer()
    var batches: [EaglePrepareDiagnosticBatch] = []
    let deliver: @MainActor @Sendable (EaglePrepareDiagnosticBatch) -> Void = {
        precondition(Thread.isMainThread)
        batches.append($0)
    }
    let started = DispatchTime.now().uptimeNanoseconds
    for index in 0..<450 {
        buffer.enqueue(logLine: "line-\(index)", progress: Double(index), deliver: deliver)
    }
    precondition(batches.isEmpty, "Batching must remain deferred")
    waitFor { batches.count == 1 }
    precondition(DispatchTime.now().uptimeNanoseconds - started >= 40_000_000,
                 "Delivery interval was shortened")
    precondition(batches[0].lines == (50..<450).map { "line-\($0)" })
    precondition(batches[0].progress == 449, "Only latest progress should be delivered")

    let longLine = String(repeating: "💙", count: 9000)
    buffer.enqueue(logLine: longLine, progress: nil, deliver: deliver)
    waitFor { batches.count == 2 }
    precondition(batches[1].lines == [String(longLine.prefix(8192))])
    precondition(batches[1].progress == nil, "Previous batch progress leaked")

    // Block the main queue until all producers finish: this is one bounded burst.
    let group = DispatchGroup()
    for producer in 0..<8 {
        DispatchQueue.global().async(group: group) {
            for index in 0..<100 {
                buffer.enqueue(logLine: "\(producer):\(index)", progress: 0.5, deliver: deliver)
            }
        }
    }
    precondition(group.wait(timeout: .now() + 2) == .success)
    buffer.enqueue(logLine: nil, progress: 1, deliver: deliver)
    waitFor { batches.count == 3 }
    precondition(batches[2].lines.count == 400 && Set(batches[2].lines).count == 400,
                 "Concurrent producers lost the bound or duplicated messages")
    precondition(batches[2].progress == 1)
    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
    precondition(batches.count == 3, "A burst scheduled more than one delivery")

    // Delivery must run outside the lock and permit a new batch immediately.
    var reentrant: [String] = []
    buffer.enqueue(logLine: "first", progress: nil) { batch in
        reentrant += batch.lines
        buffer.enqueue(logLine: "second", progress: 0) { batch in
            reentrant += batch.lines
            precondition(batch.progress == 0)
        }
    }
    waitFor { reentrant.count == 2 }
    precondition(reentrant == ["first", "second"])

    var staleTimerDeliveries = 0
    var freshBatches: [EaglePrepareDiagnosticBatch] = []
    buffer.enqueue(logLine: "previous", progress: 0.8) { _ in staleTimerDeliveries += 1 }
    let pending = buffer.takePending()
    precondition(pending.lines == ["previous"] && pending.progress == 0.8,
                 "Attempt transition lost queued diagnostics")
    buffer.enqueue(logLine: "fresh", progress: 0.2) { freshBatches.append($0) }
    waitFor { freshBatches.count == 1 }
    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
    precondition(staleTimerDeliveries == 0 && freshBatches[0].lines == ["fresh"] &&
                 freshBatches[0].progress == 0.2,
                 "Previous attempt timer drained fresh diagnostics")

    var abandoned: EaglePrepareDiagnosticBuffer? = EaglePrepareDiagnosticBuffer()
    weak var weakBuffer = abandoned
    var deliveredAfterRelease = false
    abandoned!.enqueue(logLine: "abandoned", progress: nil) { _ in deliveredAfterRelease = true }
    abandoned = nil
    precondition(weakBuffer == nil, "Scheduled delivery must not retain its buffer owner")
    weakBuffer = nil
    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
    precondition(!deliveredAfterRelease)
    // Compile and exercise the actual manager callbacks and history consumer.
    let host = Host()
    DispatchQueue.global().async(group: group) {
        host.enqueueDSLog("bridge message")
        host.enqueueDSProgress(0.6)
    }
    precondition(group.wait(timeout: .now() + 2) == .success)
    waitFor {
        host.logHistory.text == "bridge message\n" &&
            globallogger.messages == ["bridge message"] && host.dsprogress == 0.6
    }
    // Invalid callbacks must not replace a valid value waiting in the batch.
    host.enqueueDSProgress(0.75)
    host.enqueueDSProgress(.nan)
    host.enqueueDSProgress(.infinity)
    host.enqueueDSProgress(-.infinity)
    waitFor { host.dsprogress == 0.75 }
    precondition(Int(host.dsprogress * 100) == 75)
    host.enqueueDSProgress(-0.4)
    waitFor { host.dsprogress == 0 }
    precondition(Int(host.dsprogress * 100) == 0)
    host.enqueueDSProgress(1.4)
    waitFor { host.dsprogress == 1 }
    precondition(Int(host.dsprogress * 100) == 100)
    host.enqueueDSProgress(0.35)
    waitFor { host.dsprogress == 0.35 }
    precondition(Int(host.dsprogress * 100) == 35)
    // The native worker can finish before the 50 ms batch delivery. A late
    // progress value must not overwrite terminal state or a fresh attempt.
    host.enqueueDSProgress(0.91)
    host.dsrunning = false
    host.dsprogress = 1
    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
    precondition(host.dsprogress == 1, "Late diagnostics overwrote completed Prepare")

    host.enqueueDSLog("previous tail")
    host.enqueueDSProgress(0.82)
    host.installPrepareAttempt("next-attempt")
    waitFor { globallogger.messages.last == "previous tail" }
    host.dsrunning = true
    host.dsprogress = 0
    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
    precondition(host.dsprogress == 0, "Previous attempt diagnostics leaked into retry")
    host.enqueueDSProgress(0.44)
    waitFor { host.dsprogress == 0.44 }
    host.enqueueDSLog("completion tail")
    host.enqueueDSProgress(0.93)
    host.flushPrepareDiagnostics()
    precondition(host.dsprogress == 0.93 &&
                 host.logHistory.text.hasSuffix("completion tail\n"),
                 "Worker completion did not synchronously drain the final batch")
    waitFor { globallogger.messages.last == "completion tail" }
    host.dsrunning = false
    host.dsprogress = 1
    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
    precondition(host.dsprogress == 1, "Flushed completion timer overwrote terminal progress")
    print("PASS: bounded batching, concurrent producers, actual manager callbacks and finite UI progress")
}
MainActor.assumeIsolated { runScenarios() }
'''

with tempfile.TemporaryDirectory(prefix="eagle-prepare-diagnostics-") as directory:
    code = Path(directory) / "main.swift"
    code.write_text("import Foundation\n" + bridge + fixture)
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Diagnostics/EaglePrepareDiagnosticBuffer.swift")),
        str(root / app_source_path("EagleAdapters/Diagnostics/EagleLogHistory.swift")),
        str(code), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary)], check=True, timeout=15)
