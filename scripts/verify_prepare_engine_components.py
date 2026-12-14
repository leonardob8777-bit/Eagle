#!/usr/bin/env python3
"""Exercise manager token/APFS/ASLR dispatch with simulated Prepare engines.

The manager properties and methods are extracted from production source; native
token issuance and APFS mutation are replaced with in-memory sentinels. This
checks engine selection, not access on a device.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration as source_declaration


root = Path(__file__).resolve().parents[1]
manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
engine_contract = (root / app_source_path("EagleCore/Access/EaglePrepareEngine.swift")).read_text()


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
    source_declaration(engine_contract, "nonisolated protocol EagleASLRControl: Sendable {"),
    r'''
protocol EaglePrepareEngine {
    var sandboxTokens: any EagleSandboxTokenAccess { get }
    var apfsOwnership: any EagleAPFSOwnershipAccess { get }
    var aslrControl: (any EagleASLRControl)? { get }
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
struct ASLRAdapter: EagleASLRControl {
    let name: String
    func readState() -> Bool? {
        calls.record("\(name)-aslr-read")
        return name == "legacy"
    }
    func toggle() -> Bool? {
        calls.record("\(name)-aslr-toggle")
        return name != "legacy"
    }
}
struct SimulatedEngine: EaglePrepareEngine {
    let sandboxTokens: any EagleSandboxTokenAccess
    let apfsOwnership: any EagleAPFSOwnershipAccess
    let aslrControl: (any EagleASLRControl)?
    init(_ name: String) {
        sandboxTokens = TokenAdapter(name: name)
        apfsOwnership = APFSAdapter(name: name)
        aslrControl = name == "alternate" ? nil : ASLRAdapter(name: name)
    }
}

@MainActor final class EagleAccessManager {
    private var prepareEngine: any EaglePrepareEngine = SimulatedEngine("legacy")
    private var prepareEngineGeneration = UUID()
    var dsready = false
''',
    declaration("private var sandboxTokens:"),
    declaration("private var apfsOwnership:"),
    declaration("func installPrepareEngine("),
    declaration("var isASLRAvailable: Bool {"),
    declaration("func readASLRState()"),
    declaration("func toggleASLR()"),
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
    precondition(!manager.isASLRAvailable && manager.readASLRState() == nil)
    precondition(manager.toggleASLR() == nil && !calls.contains("legacy-aslr-read"))
    manager.dsready = true
    precondition(manager.isASLRAvailable && manager.readASLRState() == true)
    precondition(manager.toggleASLR() == false)
    precondition(calls.contains("legacy-aslr-read") && calls.contains("legacy-aslr-toggle"))
    precondition(manager.sbxgettoken(pid: 1) == 0x11)
    precondition(manager.sbxgettokenstring(pid: 1) == "legacy-copy")
    precondition(manager.sbxissuetoken(extClass: "x", path: "y") == "legacy-issue")
    precondition(manager.isapfs("test"))
    precondition(manager.apfsown(path: "test", uid: 1, gid: 1))
    precondition(calls.contains("legacy-owner"))
    // The queued operation must retain the backend selected at request time.
    manager.sbxelevate()
    manager.installPrepareEngine(SimulatedEngine("alternate"))
    precondition(!manager.dsready)
    precondition(!manager.isASLRAvailable && manager.readASLRState() == nil)
    precondition(manager.toggleASLR() == nil && !calls.contains("alternate-aslr-read"))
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
    manager.installPrepareEngine(SimulatedEngine("candidate"))
    precondition(!manager.dsready && !manager.isASLRAvailable)
    precondition(manager.readASLRState() == nil && manager.toggleASLR() == nil)
    precondition(!calls.contains("candidate-aslr-read") && !calls.contains("candidate-aslr-toggle"))
    manager.dsready = true
    precondition(manager.isASLRAvailable && manager.readASLRState() == false)
    precondition(manager.toggleASLR() == true)
    precondition(calls.contains("candidate-aslr-read") && calls.contains("candidate-aslr-toggle"))
    print("PASS: selected engine dispatches tokens/APFS/ASLR; missing ASLR capability never enters DarkSword")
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
