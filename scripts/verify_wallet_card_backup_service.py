#!/usr/bin/env python3
"""Check Wallet first-copy backups on temporary files and a recording VFS."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name

root = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/tweaks/CardView.swift")
before = subprocess.check_output(["git", "show", f"e4b535e:lara/views/tweaks/CardView.swift"], cwd=root, text=True)
assert before.count("LaraL10n.text(") == 42
before = before.replace("LaraL10n.text(", "EagleLocalization.text(")
current = (root / view_path).read_text()
# Safety delta: backup/restore/document reads now require complete file data.
for method, backup in [("restoreimg", "backuppath"), ("restorepassjson", "backup")]:
    action = current.split(f"    private func {method}(", 1)[1].split("    private func ", 1)[0]
    assert action.index(f"backupService.readVerifiedBackup(path: {backup},") < action.index("fileAccess.writePreferLocal(")
current = current.replace("backupService.readVerifiedBackup(", "fileAccess.readPreferLocal(")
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
assert before.count("LaraAccessView(compact: true)") == 1
before = before.replace("LaraAccessView(compact: true)", "EagleAccessView(compact: true)", 1)
assert before == project_previous_manager_name(current), "Wallet restore, cache or UI changed outside backup safety seams"
print("PASS: Wallet view parity outside backup safety gates; backup precedes writes", flush=True)

swift = r'''
import Foundation
@MainActor final class EagleAccessManager {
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
        let manager = EagleAccessManager()
        let files = EagleWalletCardFileAccess.legacy(manager: manager)
        let domain = "wallet-backup-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let service = EagleWalletCardBackupService(files: files, defaults: defaults)
        require(manager.reads.isEmpty && manager.writes.isEmpty, "Construction has no file operation")
        let original = Data([1, 2, 3])
        try original.write(to: source)
        let first = service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 16 * 1024 * 1024)
        require(first == .created, "First backup reports success")
        let firstBackup = try Data(contentsOf: backup)
        require(firstBackup == original, "First backup preserves original bytes")
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == original,
                "A confirmed backup remains usable for restoration")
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
        for reportsSuccess in [false, true] {
            let partial = root.appendingPathComponent("partial-\(reportsSuccess)/card.backup")
            var writes = 0
            let partialFiles = EagleWalletCardFileAccess(
                vfsReady: { true }, vfsRead: { _, _ in nil },
                vfsWrite: { path, _ in
                    writes += 1
                    do {
                        try FileManager.default.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try Data([9]).write(to: URL(fileURLWithPath: path))
                    } catch { preconditionFailure(error.localizedDescription) }
                    return reportsSuccess
                }
            )
            let partialService = EagleWalletCardBackupService(files: partialFiles, defaults: defaults)
            require(partialService.saveIfMissing(source: source.path, backup: partial.path, maximumSize: 4096) == .failed,
                    "Partial failed or mismatched backup cannot succeed")
            require(!FileManager.default.fileExists(atPath: partial.path), "Newly owned partial backup is discarded")
            // Recreate the failed bytes as though cleanup were denied or the app
            // relaunched before cleanup. The persistent marker must reject it.
            try Data([9]).write(to: partial)
            let retry = EagleWalletCardBackupService(files: partialFiles, defaults: UserDefaults(suiteName: domain)!)
            require(retry.saveIfMissing(source: source.path, backup: partial.path, maximumSize: 4096) == .failed && writes == 1,
                    "Unverified partial backup is never accepted as legacy")
            require(retry.readVerifiedBackup(path: partial.path, maximumSize: 4096) == nil,
                    "Restore rejects unverified bytes even when the whole partial file can be read")
            let rejectedBytes = try Data(contentsOf: partial)
            require(rejectedBytes == Data([9]), "Retry does not delete an existing backup")
            try FileManager.default.removeItem(at: partial)
            require(service.saveIfMissing(source: source.path, backup: partial.path, maximumSize: 4096) == .created,
                    "A later attempt with no backup can create and verify a complete copy")
            require(retry.readVerifiedBackup(path: partial.path, maximumSize: 4096) == Data([4, 5]),
                    "Successful retry clears the pending marker")
        }
        let unexpectedDirectory = root.appendingPathComponent("directory-fallback/card.backup")
        let sentinel = unexpectedDirectory.appendingPathComponent("keep")
        let directoryCollision = EagleWalletCardFileAccess(
            vfsReady: { true }, vfsRead: { _, _ in nil },
            vfsWrite: { _, _ in
                do {
                    try FileManager.default.createDirectory(at: unexpectedDirectory, withIntermediateDirectories: true)
                    try Data([5]).write(to: sentinel)
                } catch { preconditionFailure(error.localizedDescription) }
                return false
            }
        )
        let safeCleanup = EagleWalletCardBackupService(files: directoryCollision, defaults: defaults)
        require(safeCleanup.saveIfMissing(source: source.path, backup: unexpectedDirectory.path, maximumSize: 4096) == .failed,
                "A directory at the failed backup destination cannot become an original")
        require(FileManager.default.fileExists(atPath: sentinel.path), "Cleanup must not remove an unexpected directory")
        print("PASS: first-copy bytes, preserved existing backups, read/write failures, unverified retry and restore rejection, verified retry and VFS fallback")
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
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardFileAccess.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardBackupService.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
