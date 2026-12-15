#!/usr/bin/env python3
"""Exercise the real 3 App Bypass handler with scratch app bundles and fake xattrs."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/AppsView.swift")).read_text()
action = declaration(view, "    private func sbx3apbypass(").replace("private func", "func", 1)
original_roots = '''let roots = [
            "/private/var/containers/Bundle/Application",
            "/var/containers/Bundle/Application"
        ]'''
assert action.count(original_roots) == 1
assert action.count("removexattr(bundlepath, testkey, 0)") == 1
assert action.count("getxattr(bundlepath, testkey, nil, 0, 0, 0)") == 1
action = action.replace(original_roots, "let roots = [testRoot]")
action = action.replace("removexattr(bundlepath, testkey, 0)", "testRemoveXattr(bundlepath, testkey, 0)")
action = action.replace("getxattr(bundlepath, testkey, nil, 0, 0, 0)",
                        "testGetXattr(bundlepath, testkey, nil, 0, 0, 0)")

fixture = r'''
import Darwin
import Foundation

@MainActor enum XattrTrace {
    static var removed: [String] = []
    static var checked: [String] = []
    static func reset() { removed = []; checked = [] }
}

@MainActor func testRemoveXattr(_ path: String, _ key: String, _ options: Int32) -> Int32 {
    XattrTrace.removed.append(path)
    if path.hasSuffix("Missing.app") {
        errno = ENOATTR
        return -1
    }
    return 0
}

@MainActor func testGetXattr(
    _ path: String, _ key: String, _ value: UnsafeMutableRawPointer?,
    _ size: Int, _ position: UInt32, _ options: Int32
) -> Int {
    XattrTrace.checked.append(path)
    if path.hasSuffix("Stays.app") { return 1 }
    errno = ENOATTR
    return -1
}

@MainActor final class OwnerProbe {
    var isSandboxReady = true
    var owned: [String] = []
    var messages: [String] = []

    func setOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        precondition(uid == 501 && gid == 501)
        owned.append(path)
        return !path.hasSuffix("BadOwner.app")
    }

    func record(_ message: String) { messages.append(message) }
}

@MainActor final class Harness {
    let testRoot: String
    let engine = OwnerProbe()
    init(testRoot: String) { self.testRoot = testRoot }
/* ACTION */
}

@main struct Checks {
    @MainActor static func main() throws {
        let testRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("eagle-three-app-owner-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: testRoot) }
        for name in ["BadOwner.app", "Stays.app", "Missing.app"] {
            let app = testRoot.appendingPathComponent("UUID-1/\(name)")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try Data().write(to: app.appendingPathComponent("embedded.mobileprovision"))
        }

        let handler = Harness(testRoot: testRoot.path)
        handler.sbx3apbypass()
        precondition(handler.engine.owned.count == 3, "All eligible apps must be considered")
        precondition(XattrTrace.removed.count == 3 && XattrTrace.checked.count == 3,
                     "An ownership failure skipped the existing xattr route")
        precondition(XattrTrace.removed.contains { $0.hasSuffix("BadOwner.app") },
                     "Owner failure prevented an otherwise successful bypass")
        precondition(handler.engine.messages.contains("(sbx) processed 2 app(s)"),
                     "Only readback-confirmed xattr absence may be counted")
        precondition(handler.engine.messages.contains { $0.contains("xattr already missing") },
                     "ENOATTR must preserve the existing successful route")
        precondition(handler.engine.messages.contains { $0.contains("xattr still exists on") },
                     "Removal without readback was incorrectly treated as success")

        XattrTrace.reset()
        handler.engine.owned = []
        handler.engine.isSandboxReady = false
        handler.sbx3apbypass()
        precondition(handler.engine.owned.isEmpty && XattrTrace.removed.isEmpty,
                     "Unready sandbox reached an app mutation")
        print("PASS: owner failure keeps xattr route; only verified absence counts; sandbox readiness remains gated")
    }
}
'''.replace("/* ACTION */", action)

with tempfile.TemporaryDirectory(prefix="eagle-three-app-owner-gate-") as directory:
    source = Path(directory) / "Fixture.swift"
    source.write_text(fixture)
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source), "-o", str(binary),
    ], cwd=root, check=True, timeout=70)
    subprocess.run([str(binary)], cwd=root, check=True, timeout=20)
