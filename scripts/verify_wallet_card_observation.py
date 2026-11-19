#!/usr/bin/env python3
"""Verify Wallet readiness observation and explicit respring through Eagle."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from manager_name_test_support import require_no_manager_dependency

root = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/tweaks/CardView.swift")
before = subprocess.check_output(
    ["git", "show", "006930a:lara/views/tweaks/CardView.swift"], cwd=root, text=True,
)
assert before.count("LaraL10n.text(") == 42
before = before.replace("LaraL10n.text(", "EagleLocalization.text(")
old_observation = "    @ObservedObject private var mgr = laramgr.shared\n    private var fileAccess: EagleWalletCardFileAccess { .legacy(manager: mgr) }"
new_observation = "    @ObservedObject private var access = EagleWalletCardAccess.live\n    private var fileAccess: EagleWalletCardFileAccess { access.files }"
assert before.count(old_observation) == 1
assert before.count("mgr.sbxready") == 4 and before.count("mgr.respring()") == 1
before = before.replace(old_observation, new_observation)
before = before.replace("mgr.sbxready", "access.sandboxReady")
before = before.replace("mgr.respring()", "access.respring()")
current = (root / view_path).read_text()
# Safety delta: backup/restore/document reads now require complete file data.
current = current.replace("backupService.readVerifiedBackup(", "fileAccess.readPreferLocal(")
current = current.replace("fileAccess.readCompletePreferLocal(", "fileAccess.readPreferLocal(")
for start, end in [
    ("    private func readcardnum(for card: carditem) -> String? {", "    private func backuppassjsonifneeded("),
    ("    private func applycardnum(card: carditem, newsuffix: String) {", "    private func restorepassjson("),
]:
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    before = before.replace(start + old_body, start + "<pass document seam>\n", 1)
    current = current.replace(start + new_body, start + "<pass document seam>\n", 1)
backup_property = "    private var backupService: EagleWalletCardBackupService { .init(files: fileAccess) }\n"
assert current.count(backup_property) == 1
current = current.replace(backup_property, "", 1)
for start, end in [
    ("    private func applyreplace(", "    private func backupifneeded("),
    ("    private func backupifneeded(", "    private func restoreimg("),
    ("    private func backuppassjsonifneeded(", "    private func applycardnum("),
]:
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    before = before.replace(start + old_body, start + "<backup seam>\n", 1)
    current = current.replace(start + new_body, start + "<backup seam>\n", 1)
assert before.count("LaraAccessView(compact: true)") == 1
before = before.replace("LaraAccessView(compact: true)", "EagleAccessView(compact: true)", 1)
assert before == project_previous_manager_name(current), "Wallet UI, restore or respring confirmation changed outside documented seams"
require_no_manager_dependency(current)
assert "mgr." not in current
print("PASS: Card view parity outside observable access substitutions", flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    @Published var sbxready = false
    var vfsready = false
    var restarts = 0
    var reads = 0
    var writes = 0
    func respring() { restarts += 1 }
    func vfssize(path: String) -> Int64 { 1 }
    func vfsread(path: String, maxSize: Int) -> Data? {
        reads += 1
        return Data([7])
    }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        writes += 1
        return true
    }
}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    @MainActor static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleWalletCardAccess.legacy(manager: manager)
        require(!access.sandboxReady && manager.restarts == 0 && manager.reads == 0 && manager.writes == 0,
                "Construction has no native operation")
        require(access.objectWillChange === manager.objectWillChange,
                "Eagle access forwards the exact existing observation publisher")
        require(access.files.readVFS(path: "/card", maximumSize: 10) == nil && manager.reads == 0,
                "Unavailable VFS is not called")
        manager.sbxready = true
        require(access.sandboxReady && manager.restarts == 0, "Readiness updates without restarting")
        manager.sbxready = false
        require(!access.sandboxReady, "Readiness can fall")
        manager.vfsready = true
        require(access.files.readVFS(path: "/card", maximumSize: 10) == Data([7]) && manager.reads == 1,
                "File access uses the supplied manager")
        require(manager.restarts == 0 && other.restarts == 0, "No automatic respring")
        access.respring()
        require(manager.restarts == 1 && other.restarts == 0, "Explicit respring uses supplied manager only")
        print("PASS: live readiness, forwarded observation, supplied file adapter and explicit-only respring")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-wallet-observation-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardFileAccess.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
