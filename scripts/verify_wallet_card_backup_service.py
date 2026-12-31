#!/usr/bin/env python3
"""Check Wallet first-copy backups on temporary files and a recording VFS."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/tweaks/CardView.swift")
current = (root / view_path).read_text()
service_source = (root / app_source_path("EagleServices/Wallet/EagleWalletCardBackupService.swift")).read_text()
receipt_publish = service_source.split("private func persistReceipt(", 1)[1].split("private func receiptRequiredPaths(", 1)[0]
assert receipt_publish.index("try encoded.write(to: url, options: .atomic)") < receipt_publish.index(
    "synchronizePrivateReceipt(at: url)"
) < receipt_publish.index("receiptState(for: backup)", receipt_publish.index("synchronizePrivateReceipt(at: url)"))
assert all(f"fsync({descriptor})" in service_source for descriptor in ("fd", "rootFD", "parentFD"))
# Card now includes a new gallery, so whole-file comparison with the original
# Lara view would reject intentional UI changes. Keep the safety ordering gate.
for method, backup in [("restoreimg", "backuppath"), ("restorepassjson", "backup")]:
    action = current.split(f"    private func {method}(", 1)[1].split("    private func ", 1)[0]
    write_call = "fileAccess.writePreferLocal(" if method == "restoreimg" else "writepassjson("
    assert action.index(f"backupService.readVerifiedBackup(path: {backup},") < action.index(write_call)
image_apply = current.split("    private func applyreplace(", 1)[1].split("    private func backupifneeded(", 1)[0]
json_apply = current.split("    private func applycardnum(", 1)[1].split("    private func restorepassjson(", 1)[0]
assert image_apply.index("guard backupifneeded(card: card) else") < image_apply.index("fileAccess.writePreferLocal(")
assert json_apply.index("guard backuppassjsonifneeded(card: card) else") < json_apply.index("document.settingSuffix(newsuffix)")
assert json_apply.index("document.settingSuffix(newsuffix)") < json_apply.index("writepassjson(")
json_writer = current.split("    private func writepassjson(", 1)[1].split("    private func ", 1)[0]
assert "EagleVerifiedFileTransaction.run(" in json_writer
assert "fileAccess.writePreferLocal(" in json_writer and "fileAccess.readCompletePreferLocal(" in json_writer
assert "promptforrespring = false" in image_apply.split("guard backupifneeded(card: card) else", 1)[1].split("fileAccess.writePreferLocal(", 1)[0]
assert "return" in image_apply.split("guard backupifneeded(card: card) else", 1)[1].split("fileAccess.writePreferLocal(", 1)[0]
assert "return" in json_apply.split("guard backuppassjsonifneeded(card: card) else", 1)[1].split("document.settingSuffix(newsuffix)", 1)[0]
assert "No changes were made." in image_apply and "No changes were made." in json_apply
assert image_apply.index("fileAccess.writePreferLocal(") < image_apply.index("observed == data")
assert image_apply.index("observed == data") < image_apply.index("themeSelection.markApplied(")
assert "CardThemeGalleryView(" in current and "begin(.restore)" in current
# Restore is always offered, so each way of restoring has to say by itself that there is nothing saved.
restore = current.split("    private func restoreimg(", 1)[1].split("    private func ", 1)[0]
assert restore.index("guard backupService.backupExists(path: backuppath) else") < restore.index("fileAccess.writePreferLocal(")
hotd0g_restore = current.split("    private func restoreHotd0gArtwork(", 1)[1].split("    private func ", 1)[0]
assert "case .missingBackup:" in hotd0g_restore and "worker.restoreArtwork()" in hotd0g_restore
assert "backup: backupPath(for: card.imgpath)" in current
assert "backupPath(for: passjsonpath(for: card))" in current
assert "(activeMutationContext ?? cardsContext)?.backupPath(for: target)" in current
for action in (image_apply, json_apply, restore):
    assert "activeMutationContext = context" in action
    assert "defer { activeMutationContext = previousContext }" in action
assert "EagleHotd0gWalletCardProvider.worker(context: context, card: card)" in hotd0g_restore
assert "guard backupService.backupExists(path: backuppath) else" in current
assert "backupService.backupExists(path: passjsonbackuppath(for: card))" in current
assert "guard backupService.backupExists(path: backup) else" in current
styles = (root / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
card_engine = styles.split("enum CompleteCardStyleEngine {", 1)[1].split("enum CompleteWallpaperStyleEngine {", 1)[0]
card_apply = card_engine.split("    static func apply(imageData: Data) throws {", 1)[1].split("    static func restoreOriginal()", 1)[0]
card_restore = card_engine.split("    static func restoreOriginal() throws -> Bool {", 1)[1].split("    private static func firstCard()", 1)[0]
card_undo = card_engine.split("    static func restoreSnapshot(", 1)[1].split("    static func previewImage(", 1)[0]
card_writer = card_engine.split("    private static func verifiedWrite(", 1)[1].split("    private static func clearCache(", 1)[0]
assert card_apply.index("backupService.saveIfMissing(") < card_apply.index("backupService.readVerifiedBackup(") < card_apply.index("try verifiedWrite(imageData") < card_apply.index("clearCache(for: card)")
assert card_restore.index("readVerifiedBackup(") < card_restore.index("try verifiedWrite(data") < card_restore.index("clearCache(for: card)")
assert "files.vfsFileSize(backup) >= 0" in card_restore
assert card_undo.index("try verifiedWrite(file.data") < card_undo.index("clearCache(for:")
assert "EagleVerifiedFileTransaction.run(" in card_writer
assert "manager.overwriteFile(target: path, data: $0).ok" in card_writer
assert "files.readCompletePreferLocal(path: path" in card_writer
assert card_writer.index("EagleVerifiedFileTransaction.run(") < card_writer.index("guard outcome == .applied || outcome == .alreadyDesired")
print("PASS: Wallet backup and readback gate precede success and gallery state", flush=True)

swift = r'''
import Foundation
@MainActor final class EagleAccessManager {
    var vfsready = false
    var reads: [(String, Int)] = []
    var writes: [(String, Data)] = []
    var sizes: [String: Int64] = [:]
    var readResult: Data? = Data([8, 9])
    var writeResult = false
    func vfssize(path: String) -> Int64 { sizes[path] ?? -1 }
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
nonisolated final class DroppedMarkerDefaults: UserDefaults, @unchecked Sendable {
    var dropMarkerWrites = false
    override func set(_ value: Any?, forKey key: String) {
        if dropMarkerWrites && key == "eagle.wallet.invalidBackups" { return }
        super.set(value, forKey: key)
    }
}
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
        let receiptRoot = root.appendingPathComponent("Receipts", isDirectory: true)
        let service = EagleWalletCardBackupService(files: files, defaults: defaults, receiptRoot: receiptRoot)
        require(manager.reads.isEmpty && manager.writes.isEmpty, "Construction has no file operation")
        let original = Data([1, 2, 3])
        try original.write(to: source)
        let first = service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 16 * 1024 * 1024)
        require(first == .created, "First backup reports success")
        let firstBackup = try Data(contentsOf: backup)
        require(firstBackup == original, "First backup preserves original bytes")
        require((defaults.stringArray(forKey: "eagle.wallet.invalidBackups") ?? []).contains(backup.path),
                "A new backup keeps its receipt-required marker")
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == original,
                "A confirmed backup remains usable for restoration")
        require(manager.reads.isEmpty && manager.writes.isEmpty, "Local backup avoids VFS")
        let receiptNames = try FileManager.default.contentsOfDirectory(atPath: receiptRoot.path)
        require(receiptNames.count == 1, "First backup has one prior receipt")
        let receiptURL = receiptRoot.appendingPathComponent(receiptNames[0])
        let receiptBytes = try Data(contentsOf: receiptURL)
        try Data("broken".utf8).write(to: receiptURL)
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == nil,
                "A malformed receipt fails closed")
        try receiptBytes.write(to: receiptURL)
        try Data([4, 5]).write(to: source)
        // A new backup keeps the marker, so a relaunched service must recover
        // the exact original through its prior receipt, even after an edit.
        let completedAfterCrash = EagleWalletCardBackupService(
            files: files, defaults: UserDefaults(suiteName: domain)!, receiptRoot: receiptRoot
        )
        require(completedAfterCrash.readVerifiedBackup(path: backup.path, maximumSize: 4096) == original,
                "Complete pending backup is recoverable from its prior receipt")
        require(completedAfterCrash.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 4096) == .existing,
                "A complete pending backup does not permanently block Card")
        let existing = service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 16 * 1024 * 1024)
        require(existing == .existing, "Existing backup reports preserved state")
        let savedAfterChange = try Data(contentsOf: backup)
        require(savedAfterChange == original, "Existing backup never overwritten")
        try Data([1, 2, 4]).write(to: backup)
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == nil,
                "A same-size changed backup cannot satisfy the prior SHA256 receipt")
        require(service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 4096) == .failed,
                "A changed backup cannot be silently accepted as original")
        try original.write(to: backup)
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == original,
                "Restoring exact original bytes restores backup availability")
        try FileManager.default.removeItem(at: receiptURL)
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == nil,
                "A new backup with a lost receipt must not fall back to legacy trust")
        require(service.saveIfMissing(source: source.path, backup: backup.path, maximumSize: 4096) == .failed,
                "A lost receipt blocks later edits until exact evidence is recovered")
        defaults.set("malformed marker", forKey: "eagle.wallet.invalidBackups")
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == nil,
                "A malformed marker cannot admit a backup with a lost receipt as legacy")
        let blockedBackup = root.appendingPathComponent("blocked-while-marker-malformed.backup")
        require(service.saveIfMissing(
            source: source.path, backup: blockedBackup.path, maximumSize: 4096
        ) == .failed, "A malformed marker blocks a new Wallet backup before its write")
        require(!FileManager.default.fileExists(atPath: blockedBackup.path),
                "Malformed marker did not create a new backup")
        require(defaults.string(forKey: "eagle.wallet.invalidBackups") == "malformed marker",
                "Failed backup overwrote the malformed marker")
        defaults.set([backup.path], forKey: "eagle.wallet.invalidBackups")
        try receiptBytes.write(to: receiptURL)
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == original,
                "Returning the exact receipt restores backup availability")
        defaults.set("malformed marker", forKey: "eagle.wallet.invalidBackups")
        require(service.readVerifiedBackup(path: backup.path, maximumSize: 4096) == original,
                "Exact receipt still verifies an existing backup despite malformed marker")
        defaults.set([backup.path], forKey: "eagle.wallet.invalidBackups")
        // A substituted Application Support parent must not relocate the
        // receipt directory outside its intended path.
        let redirectedParent = root.appendingPathComponent("redirected-support")
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: redirectedParent, withDestinationURL: outside)
        let redirectedRoot = redirectedParent.appendingPathComponent("Receipts", isDirectory: true)
        let redirectedBackup = root.appendingPathComponent("redirected.backup")
        let redirectedService = EagleWalletCardBackupService(
            files: files, defaults: defaults, receiptRoot: redirectedRoot
        )
        require(redirectedService.saveIfMissing(
            source: source.path, backup: redirectedBackup.path, maximumSize: 4096
        ) == .failed, "A symlinked receipt parent must block a new Card backup")
        require(!FileManager.default.fileExists(atPath: outside.appendingPathComponent("Receipts").path),
                "A symlinked parent must not publish a receipt outside its path")
        require(!FileManager.default.fileExists(atPath: redirectedBackup.path),
                "A rejected receipt parent must not write Wallet backup bytes")
        let unmarkedLegacy = root.appendingPathComponent("unmarked-legacy.backup")
        try original.write(to: unmarkedLegacy)
        require(redirectedService.readVerifiedBackup(path: unmarkedLegacy.path, maximumSize: 4096) == original,
                "A symlinked receipt parent does not disable unmarked legacy restore")
        try original.write(to: redirectedBackup)
        defaults.set([redirectedBackup.path], forKey: "eagle.wallet.invalidBackups")
        require(redirectedService.readVerifiedBackup(path: redirectedBackup.path, maximumSize: 4096) == nil,
                "A marked new backup stays blocked when its parent is a symlink")
        defaults.set([], forKey: "eagle.wallet.invalidBackups")
        let missingParentService = EagleWalletCardBackupService(
            files: files, defaults: defaults,
            receiptRoot: root.appendingPathComponent("absent-support/Receipts", isDirectory: true)
        )
        require(missingParentService.readVerifiedBackup(path: unmarkedLegacy.path, maximumSize: 4096) == original,
                "An ordinary legacy backup remains readable before Application Support exists")
        let lostBackup = root.appendingPathComponent("lost-original.backup")
        require(service.saveIfMissing(source: source.path, backup: lostBackup.path, maximumSize: 4096) == .created,
                "Separate original is backed up")
        try FileManager.default.removeItem(at: lostBackup)
        try Data([7, 7]).write(to: source)
        require(service.saveIfMissing(source: source.path, backup: lostBackup.path, maximumSize: 4096) == .failed,
                "A missing original cannot be replaced with edited bytes under its prior receipt")
        try Data([4, 5]).write(to: source)
        let missing = root.appendingPathComponent("missing.png")
        let missingBackup = root.appendingPathComponent("missing.png.backup")
        let unreadable = service.saveIfMissing(source: missing.path, backup: missingBackup.path, maximumSize: 512 * 1024)
        require(unreadable == .failed, "Unreadable source fails backup")
        require(!FileManager.default.fileExists(atPath: missingBackup.path), "Missing source creates no backup")
        manager.vfsready = true
        manager.sizes[missing.path] = 2
        let fromVFS = service.saveIfMissing(source: missing.path, backup: missingBackup.path, maximumSize: 512 * 1024)
        require(fromVFS == .created, "VFS source can create backup")
        require(manager.reads.count == 1 && manager.reads[0].0 == missing.path && manager.reads[0].1 == 512 * 1024,
                "VFS source path and limit forwarded")
        let vfsBackup = try Data(contentsOf: missingBackup)
        require(vfsBackup == Data([8, 9]), "VFS source can be backed up locally")
        let hiddenBackup = root.appendingPathComponent("native-only.backup")
        var hiddenWrites = 0
        let hiddenFiles = EagleWalletCardFileAccess(
            vfsReady: { true },
            vfsRead: { path, _ in path == hiddenBackup.path ? original : nil },
            vfsWrite: { _, _ in hiddenWrites += 1; return true },
            vfsFileSize: { path in path == hiddenBackup.path ? Int64(original.count) : -1 }
        )
        let hiddenService = EagleWalletCardBackupService(files: hiddenFiles, defaults: defaults, receiptRoot: receiptRoot)
        require(!FileManager.default.fileExists(atPath: hiddenBackup.path), "Native-only fixture is absent locally")
        require(hiddenService.backupExists(path: hiddenBackup.path),
                "Restore detects a VFS-only original even when FileManager cannot see it")
        require(!hiddenService.backupExists(path: root.appendingPathComponent("unknown.backup").path),
                "Restore does not offer a missing native backup")
        require(hiddenService.saveIfMissing(source: source.path, backup: hiddenBackup.path, maximumSize: 4096) == .existing,
                "VFS-visible original is recognized despite local invisibility")
        require(hiddenWrites == 0, "Existing native-only original is never overwritten")
        var shortFiles = hiddenFiles
        shortFiles.vfsFileSize = { path in path == hiddenBackup.path ? Int64(original.count + 1) : -1 }
        let shortService = EagleWalletCardBackupService(files: shortFiles, defaults: defaults, receiptRoot: receiptRoot)
        require(shortService.saveIfMissing(source: source.path, backup: hiddenBackup.path, maximumSize: 4096) == .failed,
                "Incomplete native-only backup stops the edit")
        require(hiddenWrites == 0, "Incomplete native-only backup is preserved untouched")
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
        manager.sizes[missing.path] = 10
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
            let partialService = EagleWalletCardBackupService(files: partialFiles, defaults: defaults, receiptRoot: receiptRoot)
            require(partialService.saveIfMissing(source: source.path, backup: partial.path, maximumSize: 4096) == .failed,
                    "Partial failed or mismatched backup cannot succeed")
            require(!FileManager.default.fileExists(atPath: partial.path), "Newly owned partial backup is discarded")
            // Recreate the failed bytes as though cleanup were denied or the app
            // relaunched before cleanup. The persistent marker must reject it.
            try Data([9]).write(to: partial)
            let retry = EagleWalletCardBackupService(
                files: partialFiles, defaults: UserDefaults(suiteName: domain)!, receiptRoot: receiptRoot
            )
            require(retry.saveIfMissing(source: source.path, backup: partial.path, maximumSize: 4096) == .failed && writes == 1,
                    "Unverified partial backup is never accepted as legacy")
            require(retry.readVerifiedBackup(path: partial.path, maximumSize: 4096) == nil,
                    "Restore rejects unverified bytes even when the whole partial file can be read")
            // A lost UserDefaults update must not authorize a partial backup.
            defaults.set([], forKey: "eagle.wallet.invalidBackups")
            require(retry.readVerifiedBackup(path: partial.path, maximumSize: 4096) == nil,
                    "Prior receipt rejects partial bytes even without a pending marker")
            let rejectedBytes = try Data(contentsOf: partial)
            require(rejectedBytes == Data([9]), "Retry does not delete an existing backup")
            try FileManager.default.removeItem(at: partial)
            require(service.saveIfMissing(source: source.path, backup: partial.path, maximumSize: 4096) == .created,
                    "A later attempt with no backup can create and verify a complete copy")
            require(retry.readVerifiedBackup(path: partial.path, maximumSize: 4096) == Data([4, 5]),
                    "Successful retry verifies exact bytes through its receipt")
        }
        let legacyPending = root.appendingPathComponent("legacy-pending.backup")
        try original.write(to: legacyPending)
        defaults.set([legacyPending.path], forKey: "eagle.wallet.invalidBackups")
        require(service.readVerifiedBackup(path: legacyPending.path, maximumSize: 4096) == nil,
                "Legacy pending marker without a receipt remains fail closed")
        require(service.saveIfMissing(source: source.path, backup: legacyPending.path, maximumSize: 4096) == .failed,
                "An unreceipted legacy backup cannot be rehabilitated by arbitrary bytes")
        defaults.set([], forKey: "eagle.wallet.invalidBackups")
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
        let safeCleanup = EagleWalletCardBackupService(files: directoryCollision, defaults: defaults, receiptRoot: receiptRoot)
        require(safeCleanup.saveIfMissing(source: source.path, backup: unexpectedDirectory.path, maximumSize: 4096) == .failed,
                "A directory at the failed backup destination cannot become an original")
        require(FileManager.default.fileExists(atPath: sentinel.path), "Cleanup must not remove an unexpected directory")

        let droppedDomain = "wallet-backup-dropped-\(UUID().uuidString)"
        let droppedDefaults = DroppedMarkerDefaults(suiteName: droppedDomain)!
        defer { droppedDefaults.removePersistentDomain(forName: droppedDomain) }
        let droppedBackup = root.appendingPathComponent("dropped-marker.backup")
        droppedDefaults.dropMarkerWrites = true
        let droppedService = EagleWalletCardBackupService(
            files: files, defaults: droppedDefaults, receiptRoot: receiptRoot
        )
        require(droppedService.saveIfMissing(
            source: source.path, backup: droppedBackup.path, maximumSize: 4096
        ) == .failed, "Dropped receipt-required marker blocks the backup write")
        require(!FileManager.default.fileExists(atPath: droppedBackup.path),
                "No backup is written after a dropped marker update")
        droppedDefaults.dropMarkerWrites = false
        require(droppedService.saveIfMissing(
            source: source.path, backup: droppedBackup.path, maximumSize: 4096
        ) == .created, "A verified marker retry can create the original backup")
        require(droppedService.readVerifiedBackup(path: droppedBackup.path, maximumSize: 4096) == Data([4, 5]),
                "Verified retry reads its exact backup bytes")
        let privateRoot = root.appendingPathComponent("private-originals")
        try FileManager.default.createDirectory(at: privateRoot, withIntermediateDirectories: false)
        let privateBackup = privateRoot.appendingPathComponent(
            String(repeating: "a", count: 64) + ".backup"
        )
        try Data([4, 5]).write(to: privateBackup)
        let strictPrivate = EagleWalletCardBackupService(
            files: files, defaults: defaults, receiptRoot: receiptRoot,
            protectedBackupRoot: privateRoot
        )
        require(strictPrivate.readVerifiedBackup(path: privateBackup.path, maximumSize: 4096) == nil,
                "A private backup without a receipt is never a legacy original")
        require(strictPrivate.saveIfMissing(
            source: source.path, backup: privateBackup.path, maximumSize: 4096
        ) == .failed, "An unreceipted private file cannot be adopted")
        try FileManager.default.removeItem(at: privateBackup)
        require(strictPrivate.saveIfMissing(
            source: source.path, backup: privateBackup.path, maximumSize: 4096
        ) == .created, "A new private original receives a verified receipt")
        require(strictPrivate.readVerifiedBackup(path: privateBackup.path, maximumSize: 4096) == Data([4, 5]),
                "A receipted private original remains readable")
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
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardFileAccess.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardBackupService.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
