#!/usr/bin/env python3
"""Exercise the Card file worker against disposable files and receipts."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
worker = (root / app_source_path("EagleServices/Wallet/EagleHotd0gWalletCardWorker.swift")).read_text()
apply_artwork = worker.split("    func applyArtwork(", 1)[1].split("    func restoreArtwork(", 1)[0]
assert apply_artwork.index("backup.saveIfMissing(") < apply_artwork.index("verifiedTransaction(")
assert "expectedSourceData: previous" in apply_artwork
assert "backup.readVerifiedBackup(" in worker
assert "files.readCompletePreferLocal(" in worker

swift = r'''
import Darwin
import Foundation
@MainActor final class EagleAccessManager {
    var vfsready = false
    func vfssize(path: String) -> Int64 { -1 }
    func vfsread(path: String, maxSize: Int) -> Data? { nil }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool { false }
}
final class FailureSwitch {
    var failNextArtworkWrite = false
}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let art = root.appendingPathComponent("cardBackground@2x.png")
        let artBackup = root.appendingPathComponent("art.backup")
        let document = root.appendingPathComponent("pass.json")
        let documentBackup = root.appendingPathComponent("pass.backup")
        let originalArt = Data([137, 80, 78, 71, 13, 10, 26, 10, 1])
        let newArt = Data([137, 80, 78, 71, 13, 10, 26, 10, 2])
        try originalArt.write(to: art)
        try Data(#"{"primaryAccountSuffix":"1234"}"#.utf8).write(to: document)
        let failure = FailureSwitch()
        var files = EagleWalletCardFileAccess(
            vfsReady: { true },
            vfsRead: { _, _ in nil },
            vfsWrite: { _, _ in false },
            vfsFileSize: { path in
                (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? -1
            }
        )
        files.completeRead = { path, maximum in
            try? EagleBoundedDownloadedData.read(
                at: URL(fileURLWithPath: path), maximumBytes: maximum
            )
        }
        files.checkedWrite = { path, data in
            if path == art.path && failure.failNextArtworkWrite {
                failure.failNextArtworkWrite = false
                try? data.prefix(4).write(to: URL(fileURLWithPath: path))
                return false
            }
            do {
                try data.write(to: URL(fileURLWithPath: path))
                return true
            } catch { return false }
        }
        let suite = "eagle-hotd0g-worker-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let backup = EagleWalletCardBackupService(
            files: files, defaults: defaults,
            receiptRoot: root.appendingPathComponent("receipts")
        )
        let worker = EagleHotd0gWalletCardWorker(
            files: files, artworkPath: art.path, artworkBackup: artBackup.path,
            documentPath: document.path, documentBackup: documentBackup.path,
            backup: backup
        )
        if case .transaction(.applied) = worker.applyArtwork(newArt) {} else {
            preconditionFailure("Artwork Apply must verify readback")
        }
        require(try Data(contentsOf: artBackup) == originalArt,
                "First-copy backup must contain the original")
        require(try Data(contentsOf: art) == newArt, "Apply target must match")
        if case .transaction(.applied) = worker.restoreArtwork() {} else {
            preconditionFailure("Artwork Restore must verify readback")
        }
        require(try Data(contentsOf: art) == originalArt, "Restore must recover original")
        failure.failNextArtworkWrite = true
        if case .transaction(.recovered) = worker.applyArtwork(newArt) {} else {
            preconditionFailure("Partial write must roll back exact previous bytes")
        }
        require(try Data(contentsOf: art) == originalArt, "Rollback must match previous")
        if case .transaction(.applied, "5678") = worker.editSuffix("5678") {} else {
            preconditionFailure("Suffix Apply must verify readback")
        }
        require(EagleWalletPassDocument(data: try Data(contentsOf: document))?.suffix == "5678",
                "Suffix target must match")
        if case .transaction(.applied, "1234") = worker.restoreSuffix() {} else {
            preconditionFailure("Suffix Restore must verify readback")
        }
        require(EagleWalletPassDocument(data: try Data(contentsOf: document))?.suffix == "1234",
                "Suffix original must return")
        // Private hotd0g backups bind the original to the existing target
        // inode. They alone may repair an old truncate-before-write crash.
        let privateRoot = root.appendingPathComponent("private-originals")
        try FileManager.default.createDirectory(at: privateRoot, withIntermediateDirectories: true)
        let privateArtBackup = privateRoot.appendingPathComponent(
            String(repeating: "a", count: 64) + ".backup"
        )
        func identity(_ path: String) -> EagleWalletCardFileAccess.FileIdentity? {
            var info = stat()
            guard Darwin.lstat(path, &info) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_nlink == 1 else { return nil }
            return .init(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
        }
        var privateFiles = files
        privateFiles.checkedIdentity = identity
        privateFiles.readExistingAllowEmpty = { path, maximum, expected in
            guard identity(path) == expected,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  data.count <= maximum,
                  identity(path) == expected else { return nil }
            return data
        }
        var failEmptyRepair = false
        var privateTargetWrites = 0
        privateFiles.writeExistingMatchingIdentity = { path, data, expected, allowEmpty in
            guard identity(path) == expected,
                  let old = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  allowEmpty || !old.isEmpty else { return false }
            privateTargetWrites += 1
            if allowEmpty && failEmptyRepair {
                failEmptyRepair = false
                try? data.prefix(4).write(to: URL(fileURLWithPath: path))
                return false
            }
            do {
                try data.write(to: URL(fileURLWithPath: path))
                return identity(path) == expected
            } catch { return false }
        }
        let privateBackup = EagleWalletCardBackupService(
            files: privateFiles, defaults: defaults,
            receiptRoot: root.appendingPathComponent("private-receipts"),
            protectedBackupRoot: privateRoot
        )
        let privateWorker = EagleHotd0gWalletCardWorker(
            files: privateFiles, artworkPath: art.path,
            artworkBackup: privateArtBackup.path,
            documentPath: document.path, documentBackup: documentBackup.path,
            backup: privateBackup
        )
        if case .transaction(.applied) = privateWorker.applyArtwork(newArt) {} else {
            preconditionFailure("Private Apply must create a v2 original")
        }
        let receiptNames = try FileManager.default.contentsOfDirectory(
            atPath: root.appendingPathComponent("private-receipts").path
        )
        require(receiptNames.count == 1, "Private original must have one receipt")
        let receiptURL = root.appendingPathComponent("private-receipts/" + receiptNames[0])
        let receipt = try JSONSerialization.jsonObject(with: Data(contentsOf: receiptURL)) as! [String: Any]
        require(receipt["version"] as? Int == 2 &&
                receipt["sourcePath"] as? String == art.path &&
                receipt["sourceIdentity"] != nil,
                "Private receipt must pin target identity before Apply")
        try Data().write(to: art)
        require(identity(art.path) != nil, "Truncated target remains an existing inode")
        if case .transaction(.applied) = privateWorker.restoreArtwork() {} else {
            preconditionFailure("Exact v2 receipt must repair a zero-byte target")
        }
        require(try Data(contentsOf: art) == originalArt,
                "Zero-byte recovery must read back original bytes")
        try Data().write(to: art)
        failEmptyRepair = true
        if case .transaction(.recoveryUnverified) = privateWorker.restoreArtwork() {} else {
            preconditionFailure("Failed empty repair must remain unverified")
        }
        let partiallyRepaired = try Data(contentsOf: art)
        require(!partiallyRepaired.isEmpty,
                "Failed empty repair must never roll back empty bytes")
        if case .transaction(.applied) = privateWorker.restoreArtwork() {} else {
            preconditionFailure("A later exact restore can finish a partial repair")
        }
        let writesBeforeReplacement = privateTargetWrites
        try FileManager.default.removeItem(at: art)
        let inodeConsumer = root.appendingPathComponent("inode-consumer")
        try Data([9]).write(to: inodeConsumer)
        try Data().write(to: art)
        if case .unreadableCurrent = privateWorker.restoreArtwork() {} else {
            preconditionFailure("Replaced zero-byte target must be rejected")
        }
        require(privateTargetWrites == writesBeforeReplacement,
                "Identity mismatch must not write a replacement inode")
        try originalArt.write(to: art)
        if case .unreadableCurrent = privateWorker.applyArtwork(newArt) {} else {
            preconditionFailure("A v2 original must not mutate a replaced nonempty target")
        }
        require(privateTargetWrites == writesBeforeReplacement,
                "Identity mismatch must block ordinary Apply as well")
        // Existing version-1 receipts remain valid for ordinary restoration,
        // but have no source identity and cannot authorize empty recovery.
        var legacyReceipt = receipt
        legacyReceipt["version"] = 1
        legacyReceipt.removeValue(forKey: "sourcePath")
        legacyReceipt.removeValue(forKey: "sourceIdentity")
        try JSONSerialization.data(withJSONObject: legacyReceipt).write(to: receiptURL)
        try Data().write(to: art)
        if case .unreadableCurrent = privateWorker.restoreArtwork() {} else {
            preconditionFailure("A v1 receipt must not authorize zero-byte recovery")
        }
        try newArt.write(to: art)
        if case .transaction(.applied) = privateWorker.restoreArtwork() {} else {
            preconditionFailure("A v1 receipt must retain ordinary Restore")
        }
        // If the source mutates between the worker's first read and the
        // backup service's second read, no original or target write is valid.
        let racingBackup = privateRoot.appendingPathComponent(
            String(repeating: "b", count: 64) + ".backup"
        )
        try originalArt.write(to: art)
        var racingFiles = privateFiles
        var artReads = 0
        racingFiles.completeRead = { path, maximum in
            guard let data = try? EagleBoundedDownloadedData.read(
                at: URL(fileURLWithPath: path), maximumBytes: maximum
            ) else { return nil }
            if path == art.path {
                artReads += 1
                if artReads == 1 { try? newArt.write(to: art) }
            }
            return data
        }
        let racingService = EagleWalletCardBackupService(
            files: racingFiles, defaults: defaults,
            receiptRoot: root.appendingPathComponent("private-receipts"),
            protectedBackupRoot: privateRoot
        )
        let racingWorker = EagleHotd0gWalletCardWorker(
            files: racingFiles, artworkPath: art.path,
            artworkBackup: racingBackup.path,
            documentPath: document.path, documentBackup: documentBackup.path,
            backup: racingService
        )
        let writesBeforeRace = privateTargetWrites
        if case .backupFailed = racingWorker.applyArtwork(Data([3, 4, 5])) {} else {
            preconditionFailure("Changed source bytes must reject first-copy backup")
        }
        require(privateTargetWrites == writesBeforeRace &&
                !FileManager.default.fileExists(atPath: racingBackup.path),
                "Racing source change must not write artwork or original")
        print("PASS: worker Apply, original backup, readback, rollback and Restore")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-hotd0g-card-worker-") as directory:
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
        str(root / app_source_path("EagleServices/Wallet/EagleWalletPassDocument.swift")),
        str(root / app_source_path("EagleServices/Files/EagleVerifiedFileTransaction.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleHotd0gWalletCardWorker.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=30)
