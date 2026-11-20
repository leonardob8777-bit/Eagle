#!/usr/bin/env python3
"""Check the Tools manager boundary without running native actions."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name

root = Path(__file__).resolve().parents[1]
path = app_source_path("views/tweaks/ToolsView.swift")
before = subprocess.check_output(["git", "show", "08684ff:lara/views/tweaks/ToolsView.swift"], cwd=root, text=True)
for old, new, count in [
    ("@ObservedObject private var mgr = laramgr.shared", "@ObservedObject var access: EagleToolsAccess", 1),
    ("mgr.dsready", "access.isEngineReady", 4),
    ("mgr.sbxready", "access.isSandboxReady", 3),
    ("mgr.respring()", "access.requestRespring()", 1),
    ("mgr.PPHelper()", "access.preparePocketPosterHashes()", 1),
    ("mgr.sbxissuetoken(extClass: issueclass.rawValue, path: issuepath)",
     "access.issueToken(extensionClass: issueclass.rawValue, path: issuepath)", 1),
]:
    assert before.count(old) == count, old
    before = before.replace(old, new)
old_token = '    @AppStorage("lara.sbx.issuedToken") private var token: String = ""'
assert before.count(old_token) == 1
before = before.replace(old_token, "    @AppStorage private var token: String", 1)
token_init = '''
    init(access: EagleToolsAccess, defaults: UserDefaults = .standard) {
        self.access = access
        EagleUtilityPreferences.migrateIssuedToken(defaults: defaults)
        _token = AppStorage(
            wrappedValue: EagleUtilityPreferences.issuedToken(defaults: defaults),
            EagleUtilityPreferences.issuedTokenKey,
            store: defaults
        )
    }
'''
marker = '    @State private var crashname: String = "SpringBoard"\n'
assert before.count(marker) == 1
before = before.replace(marker, marker + token_init, 1)
assert before == project_previous_manager_name((root / path).read_text()), "Tools native diagnostics, UI or timing changed"
host = app_source_path("views/tweaks/TweaksView.swift")
before = subprocess.check_output(["git", "show", "08684ff:lara/views/tweaks/TweaksView.swift"], cwd=root, text=True)
before = before.replace('LaraL10n.', 'EagleLocalization.')
assert before.count('NavigationLink("Extra Tools", destination: ToolsView())') == 1
assert before.replace(
    'NavigationLink("Extra Tools", destination: ToolsView())',
    'NavigationLink("Extra Tools", destination: ToolsView(access: .legacy(manager: mgr)))',
) == project_previous_manager_name((root / host).read_text())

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
        manager.dsready = true
        manager.sbxready = true
        precondition(access.isEngineReady && access.isSandboxReady)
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
        print("PASS: Tools readiness, observation, Pocket Poster, token and respring forwarding")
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
