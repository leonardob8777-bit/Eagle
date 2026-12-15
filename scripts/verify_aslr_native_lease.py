#!/usr/bin/env python3
"""Exercise the real DarkSword ASLR adapter against a simulated native lease.

This checks exclusion with Prepare and balanced release. It does not perform a
kernel operation or establish physical ASLR behavior.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
adapter = (root / app_source_path("EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift")).read_text()
actual_class = declaration(
    adapter,
    "private nonisolated final class EagleDarkSwordASLRState: @unchecked Sendable {",
)

fixture = r'''
import Foundation

nonisolated(unsafe) var aslrstate = true

final class MockNative: @unchecked Sendable {
    static let shared = MockNative()
    private let lock = NSLock()
    private var preparing = false
    private var active = 0
    private var starts = 0
    private var finishes = 0
    private var nativeReads = 0
    private var nativeToggles = 0
    private var readSucceeds = true
    private var toggleSucceeds = true
    private var readHook: (@Sendable () -> Void)?

    func setPreparing(_ value: Bool) {
        lock.lock(); preparing = value; lock.unlock()
    }
    func setReadSucceeds(_ value: Bool) {
        lock.lock(); readSucceeds = value; lock.unlock()
    }
    func setToggleSucceeds(_ value: Bool) {
        lock.lock(); toggleSucceeds = value; lock.unlock()
    }
    func setReadHook(_ hook: (@Sendable () -> Void)?) {
        lock.lock(); readHook = hook; lock.unlock()
    }
    func snapshot() -> (Int, Int, Int, Int, Int) {
        lock.lock(); defer { lock.unlock() }
        return (active, starts, finishes, nativeReads, nativeToggles)
    }
    func begin() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !preparing else { return false }
        active += 1; starts += 1
        return true
    }
    func end() {
        lock.lock(); defer { lock.unlock() }
        precondition(active > 0)
        active -= 1; finishes += 1
    }
    func tryPrepare() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return !preparing && active == 0
    }
    func read() -> Bool {
        lock.lock()
        nativeReads += 1
        let succeeds = readSucceeds
        let hook = readHook
        lock.unlock()
        hook?()
        return succeeds
    }
    func toggle() -> Int32 {
        lock.lock()
        nativeToggles += 1
        let succeeds = toggleSucceeds
        lock.unlock()
        if succeeds { aslrstate.toggle(); return 0 }
        return -1
    }
}

func eagle_rc_lease_begin_operation() -> Bool { MockNative.shared.begin() }
func eagle_rc_lease_end_operation() { MockNative.shared.end() }
func getaslrstate() -> Bool { MockNative.shared.read() }
func toggleaslr() -> Int32 { MockNative.shared.toggle() }

/* ACTUAL_CLASS */

@main struct Check {
    static func main() {
        let native = MockNative.shared
        let state = EagleDarkSwordASLRState.shared

        native.setPreparing(true)
        precondition(state.read() == nil && state.toggle() == nil)
        var counts = native.snapshot()
        precondition(counts.0 == 0 && counts.1 == 0 && counts.2 == 0)
        precondition(counts.3 == 0 && counts.4 == 0)

        native.setPreparing(false)
        precondition(state.read() == true)
        precondition(state.toggle() == false)
        counts = native.snapshot()
        precondition(counts.0 == 0 && counts.1 == 2 && counts.2 == 2)
        precondition(counts.3 == 1 && counts.4 == 1)

        native.setReadSucceeds(false)
        precondition(state.read() == nil)
        native.setToggleSucceeds(false)
        precondition(state.toggle() == nil)
        counts = native.snapshot()
        precondition(counts.0 == 0 && counts.1 == 4 && counts.2 == 4)

        native.setReadSucceeds(true)
        native.setToggleSucceeds(true)
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        native.setReadHook { entered.signal(); release.wait() }
        DispatchQueue.global().async {
            precondition(state.read() == false)
            finished.signal()
        }
        precondition(entered.wait(timeout: .now() + 2) == .success)
        precondition(!native.tryPrepare())
        release.signal()
        precondition(finished.wait(timeout: .now() + 2) == .success)
        native.setReadHook(nil)
        precondition(native.tryPrepare())
        counts = native.snapshot()
        precondition(counts.0 == 0 && counts.1 == 5 && counts.2 == 5)
        print("PASS: ASLR adapter rejects Prepare overlap and balances native lease")
    }
}
'''.replace("/* ACTUAL_CLASS */", actual_class)

with tempfile.TemporaryDirectory(prefix="eagle-aslr-lease-") as directory:
    source = Path(directory) / "ASLRLease.swift"
    binary = Path(directory) / "ASLRLease"
    source.write_text(fixture)
    subprocess.run(["swiftc", "-parse-as-library", str(source), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
