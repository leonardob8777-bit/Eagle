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
for marker, native_entry in [
    ("func stashKRWToLaunchd(", "factory.transferKRWToLaunchd()"),
    ("func rccall(name:", "remoteFactory.call("),
]:
    body = source_declaration(manager, marker)
    gate = "requirePreparedRemoteCallBackend()" if "stash" in marker else "hasPreparedRemoteCallBackend"
    assert body.index(gate) < body.index(native_entry)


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
    var identifier: String { get }
    var sandboxTokens: any EagleSandboxTokenAccess { get }
    var apfsOwnership: any EagleAPFSOwnershipAccess { get }
    var aslrControl: (any EagleASLRControl)? { get }
}
enum EagleLegacyDarkSwordRoute { static let engineID = "darksword" }

final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func record(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
    func contains(_ value: String) -> Bool {
        lock.lock(); defer { lock.unlock() }; return values.contains(value)
    }
    func count(_ value: String) -> Int {
        lock.lock(); defer { lock.unlock() }; return values.filter { $0 == value }.count
    }
}
let calls = Calls()

final class RemoteCall {}
@MainActor final class UIApplication {
    enum State { case active }
    static let shared = UIApplication()
    let applicationState = State.active
}
@MainActor struct EagleRemoteCallSetupCoordinator {
    func start(process: String, migbypass: Bool, store: Int,
               host: EagleAccessManager, isAppActive: () -> Bool,
               completion: ((Bool) -> Void)?) {
        calls.record("remote-setup"); completion?(true)
    }
}
@MainActor struct EagleRemoteCallFreshSessionCoordinator {
    func start(process: String, migbypass: Bool, timeout: TimeInterval,
               admission: Int, store: Int, host: EagleAccessManager,
               isAppActive: Bool, completion: (RemoteCall?, String?) -> Void) {
        calls.record("remote-fresh"); completion(RemoteCall(), nil)
    }
}
@MainActor struct EagleRemoteCallExclusiveCoordinator {
    func begin(label: String, expectedSession: RemoteCall, admission: Int,
               store: Int, host: EagleAccessManager, isAppActive: Bool) -> Bool {
        calls.record("remote-exclusive"); return true
    }
}
struct EagleRemoteCallDaemonRequest {
    let serviceName: String
    let framework: String?
    let process: String
    let migbypass: Bool
    let completion: ((RemoteCall?) -> Void)?
}
@MainActor struct EagleRemoteCallDaemonCoordinator {
    func submit(_ request: EagleRemoteCallDaemonRequest, store: Int,
                host: EagleAccessManager) {
        calls.record("remote-daemon"); request.completion?(RemoteCall())
    }
}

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
    let identifier: String
    let sandboxTokens: any EagleSandboxTokenAccess
    let apfsOwnership: any EagleAPFSOwnershipAccess
    let aslrControl: (any EagleASLRControl)?
    init(_ name: String) {
        identifier = name == "legacy" ? "darksword" : name
        sandboxTokens = TokenAdapter(name: name)
        apfsOwnership = APFSAdapter(name: name)
        aslrControl = name == "alternate" ? nil : ASLRAdapter(name: name)
    }
}

@MainActor final class EagleAccessManager {
    private var prepareEngine: any EaglePrepareEngine = SimulatedEngine("legacy")
    private var prepareEngineGeneration = UUID()
    var dsready = false
    var rcLastError: String?
    let remoteSessions = 0
    let remoteCallAdmission = 0
    func mayStartRemoteCall() -> Bool { requirePreparedRemoteCallBackend() }
''',
    declaration("private var sandboxTokens:"),
    declaration("private var apfsOwnership:"),
    declaration("func installPrepareEngine("),
    declaration("var isASLRAvailable: Bool {"),
    declaration("func readASLRState()"),
    declaration("func toggleASLR()"),
    declaration("var hasPreparedRemoteCallBackend: Bool {"),
    declaration("private func requirePreparedRemoteCallBackend()"),
    declaration("func rcinit(process:"),
    declaration("func prepareFreshRemoteCall("),
    declaration("func beginExclusiveRemoteCall("),
    declaration("func rcinitDaemon("),
    declaration("func sbxgettoken(pid:"),
    declaration("func sbxgettokenstring(pid:"),
    declaration("func sbxissuetoken(extClass:"),
    declaration("func sbxelevate()"),
    declaration("func isapfs(_ path:"),
    declaration("func apfsown(path:"),
    r'''
}

@MainActor func verifyRemoteDispatch(_ manager: EagleAccessManager, allowed: Bool) {
    let entries = ["remote-setup", "remote-fresh", "remote-exclusive", "remote-daemon"]
    let before = entries.map { calls.count($0) }
    var setup: Bool?
    var fresh: Bool?
    var daemon: Bool?
    manager.rcinit(process: "test") { setup = $0 }
    manager.prepareFreshRemoteCall(process: "test") { session, _ in fresh = session != nil }
    let exclusive = manager.beginExclusiveRemoteCall(label: "test", expectedSession: RemoteCall())
    manager.rcinitDaemon(serviceName: "test", process: "test") { daemon = $0 != nil }
    precondition(setup == allowed && fresh == allowed && daemon == allowed && exclusive == allowed)
    for (index, entry) in entries.enumerated() {
        precondition(calls.count(entry) == before[index] + (allowed ? 1 : 0),
                     "An unavailable backend entered a legacy RemoteCall coordinator")
    }
}

@MainActor func verify() {
    let manager = EagleAccessManager()
    precondition(!manager.isASLRAvailable && manager.readASLRState() == nil)
    precondition(manager.toggleASLR() == nil && !calls.contains("legacy-aslr-read"))
    precondition(!manager.mayStartRemoteCall())
    verifyRemoteDispatch(manager, allowed: false)
    manager.dsready = true
    precondition(manager.hasPreparedRemoteCallBackend && manager.mayStartRemoteCall())
    verifyRemoteDispatch(manager, allowed: true)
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
    precondition(!manager.hasPreparedRemoteCallBackend && !manager.mayStartRemoteCall())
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
    verifyRemoteDispatch(manager, allowed: false)
    precondition(!manager.mayStartRemoteCall() && manager.rcLastError != nil,
                 "Foreign Prepare engine entered the legacy RemoteCall backend")
    precondition(manager.isASLRAvailable && manager.readASLRState() == false)
    precondition(manager.toggleASLR() == true)
    precondition(calls.contains("candidate-aslr-read") && calls.contains("candidate-aslr-toggle"))
    print("PASS: selected engine dispatches tokens/APFS/ASLR; foreign providers cannot enter legacy RemoteCall")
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
