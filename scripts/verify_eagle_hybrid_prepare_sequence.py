#!/usr/bin/env python3
"""Exercise the hybrid button's production handoff with delayed native stages.

The method is extracted from ContentView. The fixture replaces VFS and sandbox
with controlled callbacks; it neither enters the kernel nor opens a sandbox.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("views/app/ContentView.swift")).read_text()
assert 'Button("Initialize System", action: initializeHybridSystem)' in source

start = source.index("private func initializeHybridSystem() {")
opening = source.index("{", start)
depth = 1
end = opening + 1
while depth:
    depth += (source[end] == "{") - (source[end] == "}")
    end += 1
method = source[start:end]
# Swift `private` is lexical to the view; expose only the extracted fixture
# method so top-level scenarios can invoke its production body.
method = method.replace("private func initializeHybridSystem()", "func initializeHybridSystem()", 1)

fixture = r'''
import Foundation

var debuggerAttached = false
func isdebugged() -> Bool { debuggerAttached }

final class FakeManager {
    var dsready = true
    var hasOffsets = true
    var vfsready = false
    var sbxready = false
    var vfsrunning = false
    var sbxrunning = false
    var events: [String] = []
    var completion: ((Bool) -> Void)?

    func vfsinit(completion: @escaping (Bool) -> Void) {
        precondition(self.completion == nil)
        events.append("vfs-start")
        vfsrunning = true
        self.completion = completion
    }

    func finishVFS(_ succeeded: Bool) {
        precondition(vfsrunning)
        vfsrunning = false
        vfsready = succeeded
        events.append(succeeded ? "vfs-ready" : "vfs-failed")
        let callback = completion!
        completion = nil
        callback(succeeded)
    }

    func sbxescape() {
        precondition(!vfsrunning, "sandbox overlapped VFS")
        events.append("sandbox-start")
    }
}

struct ContentView {
    let mgr: FakeManager
    /* ACTUAL_METHOD */
}

let ready = FakeManager()
ContentView(mgr: ready).initializeHybridSystem()
precondition(ready.events == ["vfs-start"])
ready.finishVFS(true)
precondition(ready.events == ["vfs-start", "vfs-ready", "sandbox-start"])

let vfsFailed = FakeManager()
ContentView(mgr: vfsFailed).initializeHybridSystem()
vfsFailed.finishVFS(false)
precondition(vfsFailed.events == ["vfs-start", "vfs-failed", "sandbox-start"],
             "A VFS-specific failure must leave sandbox access available")

let vfsAlreadyReady = FakeManager()
vfsAlreadyReady.vfsready = true
ContentView(mgr: vfsAlreadyReady).initializeHybridSystem()
precondition(vfsAlreadyReady.events == ["sandbox-start"],
             "An already ready VFS must not be initialized again")

let sandboxAlreadyReady = FakeManager()
sandboxAlreadyReady.sbxready = true
ContentView(mgr: sandboxAlreadyReady).initializeHybridSystem()
sandboxAlreadyReady.finishVFS(true)
precondition(sandboxAlreadyReady.events == ["vfs-start", "vfs-ready"],
             "An already ready sandbox must not be opened again")

let accessLost = FakeManager()
ContentView(mgr: accessLost).initializeHybridSystem()
accessLost.dsready = false
accessLost.finishVFS(false)
precondition(accessLost.events == ["vfs-start", "vfs-failed"])

let sandboxBusy = FakeManager()
ContentView(mgr: sandboxBusy).initializeHybridSystem()
sandboxBusy.sbxrunning = true
sandboxBusy.finishVFS(true)
precondition(sandboxBusy.events == ["vfs-start", "vfs-ready"])

let vfsBusy = FakeManager()
vfsBusy.vfsrunning = true
ContentView(mgr: vfsBusy).initializeHybridSystem()
precondition(vfsBusy.events.isEmpty)

debuggerAttached = true
let debugBlocked = FakeManager()
ContentView(mgr: debugBlocked).initializeHybridSystem()
precondition(debugBlocked.events.isEmpty)

print("PASS: hybrid VFS and sandbox stages are sequential; failures remain independent")
'''
assert fixture.count("/* ACTUAL_METHOD */") == 1
fixture = fixture.replace("/* ACTUAL_METHOD */", method)

with tempfile.TemporaryDirectory(prefix="eagle-hybrid-prepare-") as directory:
    work = Path(directory)
    path = work / "main.swift"
    executable = work / "verify"
    path.write_text(fixture)
    subprocess.run(
        ["xcrun", "swiftc", "-swift-version", "5", str(path), "-o", str(executable)],
        check=True, timeout=60,
    )
    subprocess.run([str(executable)], check=True, timeout=20)
