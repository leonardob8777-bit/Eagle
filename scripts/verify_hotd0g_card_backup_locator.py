#!/usr/bin/env python3
"""Check stable Card backup provenance with disposable roots."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
swift = r'''
import CryptoKit
import Foundation
func require(_ value: Bool, _ message: String) { precondition(value, message) }
@main struct Tests {
    static func main() throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1])
        let target = "/private/var/mobile/Library/Passes/Cards/example/cardBackground@2x.png"
        let alias = "/var/mobile/Library/Passes/Cards/example/cardBackground@2x.png"
        require(EagleHotd0gCardBackupLocator.canonicalTarget(alias) == target,
                "Wallet aliases must share one target identity")

        let legacyRoot = base.appendingPathComponent("legacy")
        let legacy = EagleHotd0gCardBackupLocator.resolve(target: target, root: legacyRoot) { path in
            require(path == target + ".backup", "Legacy path must be canonical")
            return .valid
        }
        require(legacy == target + ".backup", "Verified legacy original is preserved")
        let same = EagleHotd0gCardBackupLocator.resolve(target: alias, root: legacyRoot) { _ in
            preconditionFailure("Recorded selection must not be reconsidered")
        }
        require(same == legacy, "Alias and later lookup retain legacy original")

        let privateRoot = base.appendingPathComponent("private")
        let fresh = EagleHotd0gCardBackupLocator.resolve(target: target, root: privateRoot) { _ in
            .absent
        }
        require(fresh.hasPrefix(privateRoot.path + "/") && fresh.hasSuffix(".backup"),
                "Proven absence selects a private original")
        let stillPrivate = EagleHotd0gCardBackupLocator.resolve(target: target, root: privateRoot) { _ in
            preconditionFailure("Later legacy backup must not redirect Restore")
        }
        require(stillPrivate == fresh, "Private choice is stable")

        let uncertainRoot = base.appendingPathComponent("uncertain")
        let uncertain = EagleHotd0gCardBackupLocator.resolve(target: target, root: uncertainRoot) { _ in
            .uncertain
        }
        require(uncertain.hasPrefix("/invalid-eagle-card-backup-selection/"),
                "Uncertain legacy provenance must fail closed")
        let retry = EagleHotd0gCardBackupLocator.resolve(target: target, root: uncertainRoot) { _ in
            .valid
        }
        require(retry == legacy, "An uncertain probe must not pin a false original")

        let hash = SHA256.hash(data: Data(target.utf8))
            .map { String(format: "%02x", $0) }.joined()
        try Data([88]).write(to: privateRoot.appendingPathComponent("selection-" + hash))
        let corrupt = EagleHotd0gCardBackupLocator.resolve(target: target, root: privateRoot) { _ in
            preconditionFailure("Corrupt selection must not be reclassified")
        }
        require(corrupt.hasPrefix("/invalid-eagle-card-backup-selection/"),
                "Corrupt selection fails closed")
        print("PASS: legacy, absent, uncertain, alias and corrupt Card backup selection")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-hotd0g-backup-locator-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleHotd0gCardBackupLocator.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
