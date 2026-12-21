#!/usr/bin/env python3
"""Exercise the Card file worker against disposable files and receipts."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
worker = (root / app_source_path("EagleServices/Wallet/EagleHotd0gWalletCardWorker.swift")).read_text()
assert "backup.saveIfMissing(" in worker
assert worker.index("backup.saveIfMissing(") < worker.index("EagleVerifiedFileTransaction.run(")
assert "backup.readVerifiedBackup(" in worker
assert "files.readCompletePreferLocal(" in worker

swift = r'''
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
