#!/usr/bin/env python3
"""Check the Tools manager boundary without running native actions."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from eagle_aslr_source_review import reviewed_tools_aslr

root = Path(__file__).resolve().parents[1]
path = app_source_path("views/tweaks/ToolsView.swift")
current = (root / path).read_text()
reviewed = subprocess.check_output(["git", "show", f"856a8306:{path}"], cwd=root, text=True)
expected = reviewed.replace(
    'access.isEngineReady ? String(format: "0x%llx", ds_get_our_proc()) : "N/A"',
    'access.currentProcessAddress.map { String(format: "0x%llx", $0) } ?? "N/A"',
).replace(
    'access.isEngineReady ? String(format: "0x%llx", ds_get_our_task()) : "N/A"',
    'access.currentTaskAddress.map { String(format: "0x%llx", $0) } ?? "N/A"',
)
assert current == reviewed_tools_aslr(expected), "Tools changed outside the reviewed engine-address and ASLR bindings"
for binding in (
    "@ObservedObject var access: EagleToolsAccess",
    "access.isEngineReady", "access.isSandboxReady", "access.requestRespring()",
    "access.preparePocketPosterHashes()",
    "access.issueToken(extensionClass: issueclass.rawValue, path: issuepath)",
    "EagleUtilityPreferences.migrateIssuedToken(defaults: defaults)",
):
    assert binding in current, binding
host = app_source_path("views/tweaks/TweaksView.swift")
host_current = (root / host).read_text()
host_reviewed = subprocess.check_output(["git", "show", f"4587e5d0:{host}"], cwd=root, text=True)
host_expected = host_reviewed.replace(
    'NavigationLink("Passcode Theme", destination: PasscodeView(access: .legacy(manager: mgr)))\n'
    '                            .disabled(!mgr.sbxready)',
    'NavigationLink("Passcode Theme", destination: PasscodeView(access: .legacy(manager: mgr)))',
).replace(
    'NavigationLink("Card Overwrite", destination: CardView())\n'
    '                            .disabled(!mgr.sbxready)',
    'NavigationLink("Card Overwrite", destination: CardView())',
)
assert host_current == host_expected, "Tools host changed outside Card/Passcode entry access"
assert 'NavigationLink("Extra Tools", destination: ToolsView(access: .legacy(manager: mgr)))' in host_current

swift = r'''
import Combine
import Foundation

final class EagleAccessManager: ObservableObject {
    @Published var dsready = false
    @Published var sbxready = false
    var restarts = 0
    var pocketResult = false
    var tokenResult: String?
    var requests: [(String, String)] = []
    var procAddress: UInt64 = 0
    var taskAddress: UInt64 = 0
    var processReads = 0
    var taskReads = 0
    var selectedASLRAvailable = true
    var aslrState: Bool? = true
    var toggleResult: Bool? = false
    var aslrReads = 0
    var aslrToggles = 0
    var isASLRAvailable: Bool { dsready && selectedASLRAvailable }
    func readASLRState() -> Bool? { aslrReads += 1; return aslrState }
    func toggleASLR() -> Bool? { aslrToggles += 1; return toggleResult }
    func currentProcessAddress() -> UInt64 { processReads += 1; return procAddress }
    func currentTaskAddress() -> UInt64 { taskReads += 1; return taskAddress }
    func respring() { restarts += 1 }
    func PPHelper() -> Bool { pocketResult }
    func sbxissuetoken(extClass: String, path: String) -> String? {
        requests.append((extClass, path))
        return tokenResult
    }
}

@main struct Checks {
    static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleToolsAccess.legacy(manager: manager)
        precondition(access.objectWillChange === manager.objectWillChange)
        precondition(!access.isEngineReady && !access.isSandboxReady)
        precondition(!access.isASLRAvailable)
        precondition(access.currentASLRState() == nil && access.requestASLRToggle() == nil)
        precondition(manager.aslrReads == 0 && manager.aslrToggles == 0)
        precondition(access.currentProcessAddress == nil && access.currentTaskAddress == nil)
        precondition(manager.processReads == 0 && manager.taskReads == 0)
        manager.dsready = true
        manager.sbxready = true
        precondition(access.isEngineReady && access.isSandboxReady)
        precondition(access.isASLRAvailable)
        precondition(access.currentASLRState() == true)
        precondition(access.requestASLRToggle() == false)
        precondition(manager.aslrReads == 1 && manager.aslrToggles == 1)
        manager.selectedASLRAvailable = false
        precondition(!access.isASLRAvailable)
        precondition(access.currentASLRState() == nil && access.requestASLRToggle() == nil)
        precondition(manager.aslrReads == 1 && manager.aslrToggles == 1)
        manager.selectedASLRAvailable = true
        manager.aslrState = nil
        manager.toggleResult = nil
        precondition(access.currentASLRState() == nil && access.requestASLRToggle() == nil)
        precondition(manager.aslrReads == 2 && manager.aslrToggles == 2)
        manager.procAddress = 0x1234
        manager.taskAddress = 0x5678
        other.procAddress = 0xaaaa
        other.taskAddress = 0xbbbb
        precondition(access.currentProcessAddress == 0x1234 && access.currentTaskAddress == 0x5678)
        precondition(other.processReads == 0 && other.taskReads == 0)
        precondition(other.aslrReads == 0 && other.aslrToggles == 0)
        manager.procAddress = 0
        precondition(access.currentProcessAddress == nil)
        manager.dsready = false
        let processReads = manager.processReads
        let taskReads = manager.taskReads
        precondition(access.currentProcessAddress == nil && access.currentTaskAddress == nil)
        precondition(access.currentASLRState() == nil && access.requestASLRToggle() == nil)
        precondition(manager.processReads == processReads && manager.taskReads == taskReads)
        precondition(manager.aslrReads == 2 && manager.aslrToggles == 2)
        manager.dsready = true
        precondition(!access.preparePocketPosterHashes())
        manager.pocketResult = true
        precondition(access.preparePocketPosterHashes())
        precondition(access.issueToken(extensionClass: "read", path: "/first") == nil)
        manager.tokenResult = "issued"
        precondition(access.issueToken(extensionClass: "write", path: "/second") == "issued")
        precondition(manager.requests.count == 2)
        precondition(manager.requests[0].0 == "read" && manager.requests[0].1 == "/first")
        precondition(manager.requests[1].0 == "write" && manager.requests[1].1 == "/second")
        access.requestRespring()
        precondition(manager.restarts == 1)
        precondition(other.restarts == 0 && other.requests.isEmpty)
        print("PASS: Tools engine-scoped addresses and ASLR capability, readiness, observation, Pocket Poster, token and respring forwarding")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-tools-access-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/System/EagleToolsAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
