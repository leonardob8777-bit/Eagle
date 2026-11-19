#!/usr/bin/env python3
"""Check Wallet's local-first file boundary with disposable paths and fake VFS."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name

root = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/tweaks/CardView.swift")
before = subprocess.check_output(["git", "show", f"024d517:lara/views/tweaks/CardView.swift"], cwd=root, text=True)
assert before.count("LaraL10n.text(") == 42
before = before.replace("LaraL10n.text(", "EagleLocalization.text(")
old_property = "    @ObservedObject private var mgr = laramgr.shared\n"
assert before.count(old_property) == 1
before = before.replace(old_property, old_property + "    private var fileAccess: EagleWalletCardFileAccess { .legacy(manager: mgr) }\n", 1)
old_preview = "if mgr.vfsready, let data = mgr.vfsread(path: card.imgpath, maxSize: 8 * 1024 * 1024) {"
assert before.count(old_preview) == 1
before = before.replace(old_preview, "if let data = fileAccess.readVFS(path: card.imgpath, maximumSize: 8 * 1024 * 1024) {", 1)
start = "    private func readprefersbx(path: String, maxsize: Int) -> Data? {"
end = "\n}\n\nstruct CardImageDocumentPicker"
assert before.count(start) == before.count(end) == 1
before = before[:before.index(start)] + before[before.index(end, before.index(start)):]
assert before.count("readprefersbx(path: ") == 5
assert before.count("writeprefersbx(path: ") == 6
before = before.replace("readprefersbx(path: ", "fileAccess.readPreferLocal(path: ")
before = before.replace(", maxsize: ", ", maximumSize: ")
before = before.replace("writeprefersbx(path: ", "fileAccess.writePreferLocal(path: ")
old_observation = "    @ObservedObject private var mgr = laramgr.shared\n    private var fileAccess: EagleWalletCardFileAccess { .legacy(manager: mgr) }"
new_observation = "    @ObservedObject private var access = EagleWalletCardAccess.live\n    private var fileAccess: EagleWalletCardFileAccess { access.files }"
assert before.count(old_observation) == 1 and before.count("mgr.sbxready") == 4 and before.count("mgr.respring()") == 1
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
assert project_previous_manager_name(current) == before, "Wallet selection, restore, cache or alert flow changed outside documented seams"
service = (root / app_source_path("EagleServices/Wallet/EagleWalletCardFileAccess.swift")).read_text()
assert all(name + ".shared" not in service for name in ("laramgr", "EagleAccessManager"))
assert "mgr.vfsread" not in current and "mgr.vfsoverwritewithdata" not in current
print("PASS: Wallet view parity outside access substitutions; no direct VFS calls", flush=True)

swift = r'''
import Foundation
@MainActor final class EagleAccessManager {
    var vfsready = false
    var reads: [(String, Int)] = []
    var writes: [(String, Data)] = []
    var readResult: Data? = Data([8, 9])
    var writeResult = true
    func vfssize(path: String) -> Int64 { 2 }
    func vfsread(path: String, maxSize: Int) -> Data? {
        reads.append((path, maxSize))
        return readResult
    }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        writes.append((target, data))
        return writeResult
    }
}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let local = root.appendingPathComponent("card.png")
        let missing = root.appendingPathComponent("missing.png")
        let denied = root.appendingPathComponent("absent-parent/card.png")
        let manager = EagleAccessManager()
        let unrelated = EagleAccessManager()
        let access = EagleWalletCardFileAccess.legacy(manager: manager)
        require(manager.reads.isEmpty && manager.writes.isEmpty, "Construction must not access files")
        require(access.readVFS(path: missing.path, maximumSize: 10) == nil && manager.reads.isEmpty,
                "Unavailable VFS read must not call native reader")
        let original = Data([1, 2, 3, 4])
        try original.write(to: local)
        require(access.readPreferLocal(path: local.path, maximumSize: 2) == Data([1, 2]),
                "Local read keeps original maximum-size truncation")
        require(manager.reads.isEmpty, "Local success must not call VFS")
        require(access.readPreferLocal(path: missing.path, maximumSize: 10) == nil && manager.reads.isEmpty,
                "Missing local file with unavailable VFS")
        manager.vfsready = true
        require(access.readPreferLocal(path: missing.path, maximumSize: 10) == Data([8, 9]),
                "Missing local file falls back to VFS")
        require(manager.reads.count == 1 && manager.reads[0].0 == missing.path && manager.reads[0].1 == 10,
                "VFS read path and limit forwarded")
        require(access.readVFS(path: local.path, maximumSize: 20) == Data([8, 9]) && manager.reads.count == 2,
                "Preview uses VFS-only read even when local file exists")
        let replacement = Data([5, 6])
        require(access.writePreferLocal(path: local.path, data: replacement), "Local atomic write succeeds")
        let localAfterWrite = try Data(contentsOf: local)
        require(localAfterWrite == replacement && manager.writes.isEmpty, "Local success does not call VFS")
        require(access.writePreferLocal(path: denied.path, data: replacement), "Failed local write falls back to VFS")
        require(manager.writes.count == 1 && manager.writes[0].0 == denied.path && manager.writes[0].1 == replacement,
                "VFS write path and bytes forwarded once")
        manager.writeResult = false
        require(!access.writePreferLocal(path: denied.path, data: replacement) && manager.writes.count == 2,
                "VFS failure forwarded without retry")
        manager.vfsready = false
        require(!access.writePreferLocal(path: denied.path, data: replacement) && manager.writes.count == 2,
                "Unavailable VFS does not receive failed local write")
        require(unrelated.reads.isEmpty && unrelated.writes.isEmpty, "Only supplied manager is used")
        require(!FileManager.default.fileExists(atPath: denied.path), "Fake fallback never writes denied fixture")
        print("PASS: local truncation, VFS preview/read/write fallback, failure forwarding and manager isolation")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-wallet-file-access-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardFileAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
