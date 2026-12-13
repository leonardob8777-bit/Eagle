#!/usr/bin/env python3
"""Exercise manager token/APFS dispatch with two simulated Prepare engines.

The manager properties and methods are extracted from production source; native
token issuance and APFS mutation are replaced with in-memory sentinels. This
checks engine selection, not access on a device.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()


def declaration(marker):
    start = manager.index(marker)
    opening = manager.index("{", start)
    position = opening + 1
    depth = 1
    while depth:
        depth += (manager[position] == "{") - (manager[position] == "}")
        position += 1
    return manager[start:position]


swift = "\n".join((
    "import Foundation",
    (root / app_source_path("EagleCore/Access/EagleSandboxTokenAccess.swift")).read_text(),
    (root / app_source_path("EagleCore/Access/EagleAPFSOwnershipAccess.swift")).read_text(),
    r'''
protocol EaglePrepareEngine {
    var sandboxTokens: any EagleSandboxTokenAccess { get }
    var apfsOwnership: any EagleAPFSOwnershipAccess { get }
}

final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func record(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
    func contains(_ value: String) -> Bool {
        lock.lock(); defer { lock.unlock() }; return values.contains(value)
    }
}
let calls = Calls()

struct TokenAdapter: EagleSandboxTokenAccess {
    let name: String
    func tokenAddress(pid: Int32) -> UInt64? { name == "legacy" ? 0x11 : 0x22 }
    func copyToken(pid: Int32) -> String? { "\(name)-copy" }
    func issueToken(extensionClass: String, path: String) -> String? { "\(name)-issue" }
    func elevate() { calls.record("\(name)-elevate") }
}
struct APFSAdapter: EagleAPFSOwnershipAccess {
    let name: String
    func isAPFS(path: String) -> Bool { name == "legacy" }
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        calls.record("\(name)-owner"); return name == "legacy"
    }
}
struct SimulatedEngine: EaglePrepareEngine {
    let sandboxTokens: any EagleSandboxTokenAccess
    let apfsOwnership: any EagleAPFSOwnershipAccess
    init(_ name: String) {
        sandboxTokens = TokenAdapter(name: name)
        apfsOwnership = APFSAdapter(name: name)
    }
}

@MainActor final class EagleAccessManager {
    private var prepareEngine: any EaglePrepareEngine = SimulatedEngine("legacy")
''',
    declaration("private var sandboxTokens:"),
    declaration("private var apfsOwnership:"),
    declaration("func installPrepareEngine("),
    declaration("func sbxgettoken(pid:"),
    declaration("func sbxgettokenstring(pid:"),
    declaration("func sbxissuetoken(extClass:"),
    declaration("func sbxelevate()"),
    declaration("func isapfs(_ path:"),
    declaration("func apfsown(path:"),
    r'''
}

@MainActor func verify() {
    let manager = EagleAccessManager()
    precondition(manager.sbxgettoken(pid: 1) == 0x11)
    precondition(manager.sbxgettokenstring(pid: 1) == "legacy-copy")
    precondition(manager.sbxissuetoken(extClass: "x", path: "y") == "legacy-issue")
    precondition(manager.isapfs("test"))
    precondition(manager.apfsown(path: "test", uid: 1, gid: 1))
    precondition(calls.contains("legacy-owner"))
    // The queued operation must retain the backend selected at request time.
    manager.sbxelevate()
    manager.installPrepareEngine(SimulatedEngine("alternate"))
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    precondition(calls.contains("legacy-elevate"))
    precondition(!calls.contains("alternate-elevate"))

    precondition(manager.sbxgettoken(pid: 1) == 0x22)
    precondition(manager.sbxgettokenstring(pid: 1) == "alternate-copy")
    precondition(manager.sbxissuetoken(extClass: "x", path: "y") == "alternate-issue")
    precondition(!manager.isapfs("test"))
    precondition(!manager.apfsown(path: "test", uid: 1, gid: 1))
    precondition(calls.contains("alternate-owner"))
    manager.sbxelevate()
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    precondition(calls.contains("alternate-elevate"))
    print("PASS: legacy and alternate engine dispatch tokens/APFS through selected adapters")
}
MainActor.assumeIsolated { verify() }
'''
))

with tempfile.TemporaryDirectory(prefix="eagle-prepare-components-") as directory:
    source = Path(directory) / "main.swift"
    binary = Path(directory) / "verify"
    source.write_text(swift)
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(source), "-o", str(binary)],
                   check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=20)
