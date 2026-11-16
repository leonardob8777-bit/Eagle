#!/usr/bin/env python3
"""Check Wallet first-copy backups on temporary files and a recording VFS."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
view_path = "lara/views/tweaks/CardView.swift"
before = subprocess.check_output(["git", "show", f"e4b535e:{view_path}"], cwd=root, text=True)
current = (root / view_path).read_text()
# Safety delta: backup/restore/document reads now require complete file data.
current = current.replace("fileAccess.readCompletePreferLocal(", "fileAccess.readPreferLocal(")
image_apply = current.split("    private func applyreplace(", 1)[1].split("    private func backupifneeded(", 1)[0]
json_apply = current.split("    private func applycardnum(", 1)[1].split("    private func restorepassjson(", 1)[0]
assert image_apply.index("guard backupifneeded(card: card) else") < image_apply.index("fileAccess.writePreferLocal(")
assert json_apply.index("guard backuppassjsonifneeded(card: card) else") < json_apply.index("document.settingSuffix(newsuffix)")
assert "promptforrespring = false" in image_apply.split("guard backupifneeded(card: card) else", 1)[1].split("fileAccess.writePreferLocal(", 1)[0]
assert "return" in image_apply.split("guard backupifneeded(card: card) else", 1)[1].split("fileAccess.writePreferLocal(", 1)[0]
assert "return" in json_apply.split("guard backuppassjsonifneeded(card: card) else", 1)[1].split("document.settingSuffix(newsuffix)", 1)[0]
assert "No changes were made." in image_apply and "No changes were made." in json_apply
for start, end in [
    ("    private func applyreplace(", "    private func backupifneeded("),
    ("    private func backupifneeded(", "    private func restoreimg("),
    ("    private func backuppassjsonifneeded(", "    private func applycardnum("),
    ("    private func applycardnum(", "    private func restorepassjson("),
]:
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    before = before.replace(start + old_body, "    <backup safety seam>\n", 1)
    current = current.replace(start + new_body, "    <backup safety seam>\n", 1)
assert before == current, "Wallet restore, cache or UI changed outside backup safety seams"
print("PASS: Wallet view parity outside backup safety gates; backup precedes writes", flush=True)

swift = r'''
import Foundation
@MainActor final class laramgr {
    var vfsready = false
    var reads: [(String, Int)] = []
    var writes: [(String, Data)] = []
    var readResult: Data? = Data([8, 9])
    var writeResult = false
    func vfssize(path: String) -> Int64 { readResult.map { Int64($0.count) } ?? -1 }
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
        let first = service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 16 * 1024 * 1024)
        require(first == .created, "First backup reports success")
        let firstBackup = try Data(contentsOf: backup)
        require(firstBackup == original, "First backup preserves original bytes")
        require(manager.reads.isEmpty && manager.writes.isEmpty, "Local backup avoids VFS")
        try Data([4, 5]).write(to: source)
        let existing = service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 16 * 1024 * 1024)
        require(existing == .existing, "Existing backup reports preserved state")
        let savedAfterChange = try Data(contentsOf: backup)
        require(savedAfterChange == original, "Existing backup never overwritten")
        let missing = root.appendingPathComponent("missing.png")
        let missingBackup = root.appendingPathComponent("missing.png.backup")
        let unreadable = service.saveIfMissing(source: missing.path, backup: missingBackup.path, maximumSize: 512 * 1024)
        require(unreadable == .failed, "Unreadable source fails backup")
        require(!FileManager.default.fileExists(atPath: missingBackup.path), "Missing source creates no backup")
        manager.vfsready = true
        let fromVFS = service.saveIfMissing(source: missing.path, backup: missingBackup.path, maximumSize: 512 * 1024)
        require(fromVFS == .created, "VFS source can create backup")
        require(manager.reads.count == 1 && manager.reads[0].0 == missing.path && manager.reads[0].1 == 512 * 1024,
                "VFS source path and limit forwarded")
        let vfsBackup = try Data(contentsOf: missingBackup)
        require(vfsBackup == Data([8, 9]), "VFS source can be backed up locally")
        let deniedBackup = root.appendingPathComponent("absent-parent/card.png.backup")
        let denied = service.saveIfMissing(source: source.path, backup: deniedBackup.path, maximumSize: 16 * 1024 * 1024)
        require(denied == .failed, "Failed local and VFS write fails backup")
        require(manager.writes.count == 1 && manager.writes[0].0 == deniedBackup.path && manager.writes[0].1 == Data([4, 5]),
                "Failed local backup reaches VFS once")
        require(!FileManager.default.fileExists(atPath: deniedBackup.path),
                "Failed write leaves no local backup")
        manager.writeResult = true
        let vfsWritten = service.saveIfMissing(source: source.path, backup: deniedBackup.path, maximumSize: 16 * 1024 * 1024)
        require(vfsWritten == .failed && manager.writes.count == 2,
                "Unverified VFS backup readback stops the edit")
        let oversized = root.appendingPathComponent("oversized.png")
        let oversizedBackup = root.appendingPathComponent("oversized.png.backup")
        try Data(repeating: 7, count: 16 * 1024 * 1024 + 1).write(to: oversized)
        require(service.saveIfMissing(source: oversized.path, backup: oversizedBackup.path, maximumSize: 16 * 1024 * 1024) == .failed,
                "Oversized source must not create a prefix backup")
        require(!FileManager.default.fileExists(atPath: oversizedBackup.path), "No partial original created")
        let emptyBackup = root.appendingPathComponent("empty.backup")
        try Data().write(to: emptyBackup)
        require(service.saveIfMissing(source: source.path, backup: emptyBackup.path, maximumSize: 4096) == .failed,
                "Empty existing backup blocks edits")
        manager.readResult = Data([8])
        var incomplete = files
        incomplete.vfsFileSize = { _ in 10 }
        require(incomplete.readCompletePreferLocal(path: missing.path, maximumSize: 4096) == nil,
                "Short native read cannot be a complete original")
        print("PASS: first-copy bytes, existing backup, read/write failures and VFS fallback results")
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
