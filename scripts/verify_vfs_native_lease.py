#!/usr/bin/env python3
"""Exercise real DarkSword VFS methods against Prepare's native lease gate.

The old adapter is included to reproduce the former overlap. No kernel or
device operation is performed. The lease implementation itself has a separate
native fixture in verify_eagle_native_remote_lease.py.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
ADAPTER = app_source_path("EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift")
current = (ROOT / ADAPTER).read_text()
previous = subprocess.check_output(["git", "show", f"6146ca22:{ADAPTER}"], cwd=ROOT, text=True)
methods = (
    "func listDirectory(path:", "func readFile(path:", "func readFileChunk(path:",
    "func fileSize(path:", "func writeFile(path:", "func overwriteFile(target:",
    "func zeroFile(path:",
)


def extracted(source: str) -> str:
    return "\n\n".join(declaration(source, marker) for marker in methods)


for marker in methods:
    method = declaration(current, marker)
    assert method.count("eagle_rc_lease_begin_operation()") == 1, marker
    assert method.count("eagle_rc_lease_end_operation()") == 1, marker
    assert method.index("eagle_rc_lease_begin_operation()") < method.index("EagleVFSOperationGate.with"), marker
for marker in ("func configureCallbacks(", "func configureVFSCallbacks(", "func initializeVFS()"):
    assert declaration(current, marker) == declaration(previous, marker), marker

fixture = r'''
import Darwin
import Foundation

struct vfs_entry_t {
    var name = [CChar](repeating: 0, count: 256)
    var d_type: UInt8 = 0
}

final class MockNative: @unchecked Sendable {
    static let shared = MockNative()
    private let lock = NSLock()
    private var preparing = false
    private var active = 0
    private var starts = 0
    private var finishes = 0
    private var nativeCalls = 0
    private var listFailure = false
    private var writeFailure = false
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)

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
    func setPreparing(_ value: Bool) {
        lock.lock(); preparing = value; lock.unlock()
    }
    func setListFailure(_ value: Bool) {
        lock.lock(); listFailure = value; lock.unlock()
    }
    func setWriteFailure(_ value: Bool) {
        lock.lock(); writeFailure = value; lock.unlock()
    }
    func shouldFailList() -> Bool {
        lock.lock(); defer { lock.unlock() }; return listFailure
    }
    func shouldFailWrite() -> Bool {
        lock.lock(); defer { lock.unlock() }; return writeFailure
    }
    func enteredNative() {
        lock.lock(); nativeCalls += 1; lock.unlock()
    }
    func snapshot() -> (active: Int, starts: Int, finishes: Int, native: Int) {
        lock.lock(); defer { lock.unlock() }
        return (active, starts, finishes, nativeCalls)
    }
}

func eagle_rc_lease_begin_operation() -> Bool { MockNative.shared.begin() }
func eagle_rc_lease_end_operation() { MockNative.shared.end() }

func vfs_listdir(_ path: String, _ pointer: inout UnsafeMutablePointer<vfs_entry_t>?,
                 _ count: inout Int32) -> Int32 {
    MockNative.shared.enteredNative()
    if MockNative.shared.shouldFailList() { return -8 }
    pointer = .allocate(capacity: 1)
    pointer?.initialize(to: vfs_entry_t())
    count = 0
    return 0
}
func vfs_freelisting(_ pointer: UnsafeMutablePointer<vfs_entry_t>) {
    pointer.deinitialize(count: 1)
    pointer.deallocate()
}
func vfs_filesize(_ path: String) -> Int64 {
    MockNative.shared.enteredNative()
    if path == "hold" {
        MockNative.shared.entered.signal()
        MockNative.shared.release.wait()
    }
    return 4
}
func vfs_read(_ path: String, _ buffer: inout [UInt8], _ count: Int, _ offset: off_t) -> Int {
    MockNative.shared.enteredNative()
    let bytes: [UInt8] = [1, 2, 3, 4]
    let start = Int(offset)
    guard start >= 0 && start < bytes.count else { return -1 }
    let copied = min(count, bytes.count - start)
    for index in 0..<copied { buffer[index] = bytes[start + index] }
    return copied
}
func vfs_write(_ path: String, _ buffer: UnsafeRawPointer, _ count: Int, _ offset: off_t) -> Int64 {
    MockNative.shared.enteredNative()
    return MockNative.shared.shouldFailWrite() ? -1 : Int64(count)
}
func vfs_overwritefile(_ target: String, _ source: String) -> Int32 {
    MockNative.shared.enteredNative()
    return 0
}
func vfs_zerofile(_ path: UnsafePointer<CChar>) -> Int32 {
    MockNative.shared.enteredNative()
    return 0
}
func vfs_zeropage(_ path: UnsafePointer<CChar>, _ offset: off_t) -> Int32 {
    MockNative.shared.enteredNative()
    return 0
}

struct TestedEngine {
/* METHODS */
}

@main struct Checks {
    static func main() {
        let native = MockNative.shared
        let engine = TestedEngine()
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            precondition(engine.fileSize(path: "hold") == 4)
            finished.signal()
        }
        precondition(native.entered.wait(timeout: .now() + 5) == .success)
        let canPrepare = native.tryPrepare()
        native.release.signal()
        precondition(finished.wait(timeout: .now() + 5) == .success)
        let held = native.snapshot()
        precondition(held.active == 0)
#if BASELINE
        precondition(canPrepare && held.starts == 0 && held.native == 1)
        print("RED baseline: Prepare could enter while an old VFS read was active")
#else
        precondition(!canPrepare && held.starts == 1 && held.finishes == 1 && held.native == 1)

        native.setPreparing(true)
        let before = native.snapshot()
        let mutation = EagleVFSOperationGate.mutationGeneration()
        if case .failed(let code) = engine.listDirectory(path: "/") {
            precondition(code == -1)
        } else { preconditionFailure("busy list accepted") }
        precondition(engine.readFile(path: "x", maxSize: 4) == nil)
        precondition(engine.readFileChunk(path: "x", count: 2, offset: 0) == nil)
        precondition(engine.fileSize(path: "x") == -1)
        precondition(!engine.writeFile(path: "x", data: Data([9, 8])))
        precondition(engine.overwriteFile(target: "x", source: "y") == -1)
        precondition(engine.zeroFile(path: "x", entireFile: true) == -1)
        precondition(engine.zeroFile(path: "x", entireFile: false) == -1)
        let rejected = native.snapshot()
        precondition(rejected.native == before.native && rejected.starts == before.starts)
        precondition(EagleVFSOperationGate.isUnchanged(since: mutation))

        native.setPreparing(false)
        if case .listed(let entries) = engine.listDirectory(path: "/") {
            precondition(entries.isEmpty)
        } else { preconditionFailure("valid list failed") }
        precondition(engine.readFile(path: "x", maxSize: 4) == Data([1, 2, 3, 4]))
        precondition(engine.readFileChunk(path: "x", count: 2, offset: 1) == Data([2, 3]))
        precondition(engine.fileSize(path: "x") == 4)
        precondition(engine.writeFile(path: "x", data: Data([9, 8])))
        precondition(engine.overwriteFile(target: "x", source: "y") == 0)
        precondition(engine.zeroFile(path: "x", entireFile: true) == 0)
        precondition(engine.zeroFile(path: "x", entireFile: false) == 0)
        precondition(!EagleVFSOperationGate.isUnchanged(since: mutation))

        let beforeInvalid = native.snapshot()
        precondition(engine.readFileChunk(path: "x", count: 0, offset: 0) == nil)
        precondition(native.snapshot().starts == beforeInvalid.starts)
        precondition(engine.readFile(path: "x", maxSize: 0) == nil)

        native.setListFailure(true)
        if case .failed(let code) = engine.listDirectory(path: "/") {
            precondition(code == -8)
        } else { preconditionFailure("list failure lost") }
        native.setWriteFailure(true)
        precondition(!engine.writeFile(path: "x", data: Data([1])))
        let balanced = native.snapshot()
        precondition(balanced.active == 0 && balanced.starts == balanced.finishes)
        print("GREEN: VFS lease excludes Prepare, rejects busy calls and balances success/failure")
#endif
    }
}
'''


with tempfile.TemporaryDirectory(prefix="eagle-vfs-native-lease-") as temporary:
    work = Path(temporary)
    for label, source, defines in (("baseline", previous, ["-D", "BASELINE"]),
                                   ("current", current, [])):
        code = work / f"{label}.swift"
        code.write_text(fixture.replace("/* METHODS */", extracted(source)))
        binary = work / label
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
            "-strict-concurrency=complete", "-warnings-as-errors", *defines,
            str(code), str(ROOT / app_source_path("EagleCore/Access/EagleVFSOperationGate.swift")),
            str(ROOT / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
            "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=20)
