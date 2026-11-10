#!/usr/bin/env python3
"""Check Wallet first-copy backups on temporary files and a recording VFS."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
view_path = "lara/views/tweaks/CardView.swift"
before = subprocess.check_output(["git", "show", f"ccc70c4:{view_path}"], cwd=root, text=True)
current = (root / view_path).read_text()
property_marker = "    private var fileAccess: EagleWalletCardFileAccess { access.files }\n"
assert before.count(property_marker) == current.count(property_marker) == 1
current = current.replace(property_marker + "    private var backupService: EagleWalletCardBackupService { .init(files: fileAccess) }\n", property_marker, 1)
for start, end in [
    ("    private func backupifneeded(card: carditem) {", "    private func restoreimg("),
    ("    private func backuppassjsonifneeded(card: carditem) {", "    private func applycardnum("),
]:
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    assert "backupService.saveIfMissing(" in new_body
    if "backuppassjson" in start:
        assert "passjsonpath(for: card)" in new_body and "passjsonbackuppath(for: card)" in new_body
        assert "maximumSize: 512 * 1024" in new_body
    else:
        assert 'card.imgpath + ".backup"' in new_body and "maximumSize: 16 * 1024 * 1024" in new_body
    before = before.replace(start + old_body, start + "<backup seam>\n", 1)
    current = current.replace(start + new_body, start + "<backup seam>\n", 1)
assert before == current, "Wallet apply, restore, cache or alerts changed outside backup seams"
print("PASS: Wallet view parity outside first-copy backup substitutions", flush=True)

swift = r'''
import Foundation
@MainActor final class laramgr {
    var vfsready = false
    var reads: [(String, Int)] = []
    var writes: [(String, Data)] = []
    var readResult: Data? = Data([8, 9])
    var writeResult = false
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
        let source = root.appendingPathComponent("card.png")
        let backup = root.appendingPathComponent("card.png.backup")
        let manager = laramgr()
        let files = EagleWalletCardFileAccess.legacy(manager: manager)
        let service = EagleWalletCardBackupService(files: files)
        require(manager.reads.isEmpty && manager.writes.isEmpty, "Construction has no file operation")
        let original = Data([1, 2, 3])
        try original.write(to: source)
        service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 16 * 1024 * 1024)
        let firstBackup = try Data(contentsOf: backup)
        require(firstBackup == original, "First backup preserves original bytes")
        require(manager.reads.isEmpty && manager.writes.isEmpty, "Local backup avoids VFS")
        try Data([4, 5]).write(to: source)
        service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 16 * 1024 * 1024)
        let savedAfterChange = try Data(contentsOf: backup)
        require(savedAfterChange == original, "Existing backup never overwritten")
        let missing = root.appendingPathComponent("missing.png")
        let missingBackup = root.appendingPathComponent("missing.png.backup")
        service.saveIfMissing(source: missing.path, backup: missingBackup.path, maximumSize: 512 * 1024)
        require(!FileManager.default.fileExists(atPath: missingBackup.path), "Missing source creates no backup")
        manager.vfsready = true
        service.saveIfMissing(source: missing.path, backup: missingBackup.path, maximumSize: 512 * 1024)
        require(manager.reads.count == 1 && manager.reads[0].0 == missing.path && manager.reads[0].1 == 512 * 1024,
                "VFS source path and limit forwarded")
        let vfsBackup = try Data(contentsOf: missingBackup)
        require(vfsBackup == Data([8, 9]), "VFS source can be backed up locally")
        let deniedBackup = root.appendingPathComponent("absent-parent/card.png.backup")
        service.saveIfMissing(source: source.path, backup: deniedBackup.path, maximumSize: 16 * 1024 * 1024)
        require(manager.writes.count == 1 && manager.writes[0].0 == deniedBackup.path && manager.writes[0].1 == Data([4, 5]),
                "Failed local backup reaches VFS once")
        require(!FileManager.default.fileExists(atPath: deniedBackup.path),
                "A failed VFS write leaves no local backup; caller still owns the follow-up decision")
        print("PASS: first-copy bytes, no overwrite, missing source, VFS fallback and ignored write failure preserved")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-wallet-backup-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / "lara/EagleServices/Wallet/EagleWalletCardFileAccess.swift"),
        str(root / "lara/EagleServices/Wallet/EagleWalletCardBackupService.swift"),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
