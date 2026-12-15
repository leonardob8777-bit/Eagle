#!/usr/bin/env python3
"""Run the selected engine's exact kernel primitive methods against the native Prepare lease.

The historical adapter is run as a counterexample. This fixture never touches
kernel memory or a device; the real C lease controls stubbed native calls.
"""

from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
ADAPTER = app_source_path("EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift")
LEASE = ROOT / app_source_path("kexploit/TaskRop/EagleNativeRemoteLease.c")
HEADER = ROOT / app_source_path("kexploit/TaskRop/EagleNativeRemoteLease.h")
METHODS = (
    "func read64(address:", "func read32(address:",
    "func write64(address:", "func write32(address:",
    "func currentKernelBase()", "func currentProcessAddress()",
    "func currentTaskAddress()",
)


def projected_methods(source: str) -> str:
    return "\n\n".join(declaration(source, marker) for marker in METHODS)


current = (ROOT / ADAPTER).read_text()
previous = subprocess.check_output(
    ["git", "show", f"97630b9f:{ADAPTER}"], cwd=ROOT, text=True
)
for marker in METHODS:
    method = declaration(current, marker)
    assert method.count("eagle_rc_lease_begin_operation()") == 1, marker
    assert method.count("eagle_rc_lease_end_operation()") == 1, marker
    assert method.index("eagle_rc_lease_begin_operation()") < method.index("ds_"), marker
for marker in ("func enterNative()", "func verifyNativeEntry(returnCode:",
               "func initializeVFS()", "func openSandbox()"):
    body = declaration(current, marker)
    assert not re.search(r"\b(read64|read32|write64|write32|currentKernelBase|"
                         r"currentProcessAddress|currentTaskAddress)\s*\(", body), marker

fixture = r'''
import Dispatch
import Foundation

nonisolated final class Probe: @unchecked Sendable {
    static let shared = Probe()
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var calls = 0
    private var writes = 0

    func read64(_ address: UInt64) -> UInt64 {
        lock.lock(); calls += 1; lock.unlock()
        if address == 0xAA {
            entered.signal()
            release.wait()
        }
        return address + 1
    }
    func read32(_ address: UInt64) -> UInt32 {
        lock.lock(); calls += 1; lock.unlock()
        return UInt32(address + 2)
    }
    func write() {
        lock.lock(); writes += 1; lock.unlock()
    }
    func identity(_ value: UInt64) -> UInt64 {
        lock.lock(); calls += 1; lock.unlock()
        return value
    }
    func snapshot() -> (calls: Int, writes: Int) {
        lock.lock(); defer { lock.unlock() }
        return (calls, writes)
    }
}

nonisolated func ds_kread64(_ address: UInt64) -> UInt64 { Probe.shared.read64(address) }
nonisolated func ds_kread32(_ address: UInt64) -> UInt32 { Probe.shared.read32(address) }
nonisolated func ds_kwrite64(_ address: UInt64, _ value: UInt64) { Probe.shared.write() }
nonisolated func ds_kwrite32(_ address: UInt64, _ value: UInt32) { Probe.shared.write() }
nonisolated func ds_get_kernel_base() -> UInt64 { Probe.shared.identity(0x1000) }
nonisolated func ds_get_our_proc() -> UInt64 { Probe.shared.identity(0x2000) }
nonisolated func ds_get_our_task() -> UInt64 { Probe.shared.identity(0x3000) }

nonisolated struct TestedEngine: Sendable {
/* METHODS */
}

@main struct Checks {
    nonisolated static func main() {
        let probe = Probe.shared
        let engine = TestedEngine()
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            precondition(engine.read64(address: 0xAA) == 0xAB)
            finished.signal()
        }
        precondition(probe.entered.wait(timeout: .now() + 5) == .success)
        let overlappingPrepare = eagle_rc_lease_try_prepare(nil)
#if BASELINE
        precondition(overlappingPrepare != 0,
                     "historical primitive unexpectedly reserved native transport")
        eagle_rc_lease_abort_prepare(overlappingPrepare)
        probe.release.signal()
        precondition(finished.wait(timeout: .now() + 5) == .success)
        print("RED baseline: Prepare can replace native transport during primitive read")
#else
        precondition(overlappingPrepare == 0,
                     "Prepare entered while the kernel read was active")
        probe.release.signal()
        precondition(finished.wait(timeout: .now() + 5) == .success)

        let token = eagle_rc_lease_try_prepare(nil)
        precondition(token != 0, "completed read did not release its reservation")
        let before = probe.snapshot()
        precondition(engine.read64(address: 1) == 0 && engine.read32(address: 1) == 0)
        precondition(engine.currentKernelBase() == 0 &&
                     engine.currentProcessAddress() == 0 &&
                     engine.currentTaskAddress() == 0)
        engine.write64(address: 1, value: 2)
        engine.write32(address: 1, value: 2)
        let blocked = probe.snapshot()
        precondition(blocked.calls == before.calls && blocked.writes == before.writes,
                     "primitive reached the backend during Prepare")
        eagle_rc_lease_abort_prepare(token)

        // A caller already holding a native operation may enter a primitive
        // without blocking itself. The C lease counts both reservations.
        precondition(eagle_rc_lease_begin_operation())
        precondition(engine.read64(address: 3) == 4)
        precondition(eagle_rc_lease_try_prepare(nil) == 0)
        eagle_rc_lease_end_operation()

        precondition(engine.read64(address: 1) == 2 && engine.read32(address: 1) == 3)
        precondition(engine.currentKernelBase() == 0x1000 &&
                     engine.currentProcessAddress() == 0x2000 &&
                     engine.currentTaskAddress() == 0x3000)
        engine.write64(address: 1, value: 2)
        engine.write32(address: 1, value: 2)
        let after = probe.snapshot()
        precondition(after.calls == blocked.calls + 6 && after.writes == blocked.writes + 2,
                     "ordinary operations changed after the lease was released")
        precondition(eagle_rc_lease_try_prepare(nil) != 0,
                     "kernel operations left a native reservation active")
        print("PASS: seven real primitive methods block Prepare overlap and fail closed while reserved")
#endif
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-kernel-primitive-lease-") as temp:
    work = Path(temp)
    native = work / "lease.o"
    subprocess.run(["xcrun", "clang", "-std=c11", "-c", str(LEASE), "-o", str(native)],
                   check=True, timeout=45)
    for label, source in (("baseline", previous), ("current", current)):
        swift = work / f"{label}.swift"
        swift.write_text(fixture.replace("/* METHODS */", projected_methods(source)))
        binary = work / label
        command = [
            "xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
            "-strict-concurrency=complete", "-warnings-as-errors",
            "-import-objc-header", str(HEADER), str(swift), str(native),
            "-o", str(binary),
        ]
        if label == "baseline":
            command.insert(2, "-DBASELINE")
        subprocess.run(command, check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=15)
        if label == "current":
            sdk = subprocess.check_output(
                ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
            ).strip()
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
                "-strict-concurrency=complete", "-warnings-as-errors", "-typecheck",
                "-target", "arm64e-apple-ios16.0", "-sdk", sdk,
                "-import-objc-header", str(HEADER), str(swift),
            ], check=True, timeout=60)
            print("PASS: exact primitive methods typecheck for iOS arm64e")
