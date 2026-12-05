#!/usr/bin/env python3
"""Exercise bounded Wallet image imports and exact card-cache path mapping."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/EagleServices/Wallet/EagleWalletCardSafety.swift"
VIEW = ROOT / "EagleSources/views/tweaks/CardView.swift"


def main() -> None:
    view = VIEW.read_text()
    assert "EagleWalletCardImportReader.read(url)" in view
    assert "EagleWalletCardCachePath.path(for: card.dirpath)" in view
    assert 'replacingOccurrences(of: "pkpass", with: "cache")' not in view

    fixture = r'''
import Foundation

func require(_ condition: Bool, _ message: String) {
    precondition(condition, message)
}

@main struct Verify {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let exact = root.appendingPathComponent("exact.png")
        let oversized = root.appendingPathComponent("oversized.png")
        let empty = root.appendingPathComponent("empty.png")
        try Data([1, 2, 3, 4, 5, 6, 7, 8]).write(to: exact)
        try Data([1, 2, 3, 4, 5, 6, 7, 8, 9]).write(to: oversized)
        try Data().write(to: empty)

        switch EagleWalletCardImportReader.read(exact, maximumSize: 8) {
        case .loaded(let data):
            require(data == Data([1, 2, 3, 4, 5, 6, 7, 8]), "Exact limit must load all bytes")
        default:
            preconditionFailure("Exact limit was rejected")
        }
        if case .tooLarge = EagleWalletCardImportReader.read(oversized, maximumSize: 8) {
        } else { preconditionFailure("Oversized image was not rejected") }
        if case .unreadable = EagleWalletCardImportReader.read(empty, maximumSize: 8) {
        } else { preconditionFailure("Empty image was not rejected") }
        if case .unreadable = EagleWalletCardImportReader.read(root.appendingPathComponent("missing"), maximumSize: 8) {
        } else { preconditionFailure("Missing image was not rejected") }

        let ancestor = root.appendingPathComponent("ancestor-pkpass", isDirectory: true)
        let unrelated = root.appendingPathComponent("ancestor-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: ancestor, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        let cardDirectory = ancestor.appendingPathComponent("card.pkpass", isDirectory: true)
        let expectedCache = ancestor.appendingPathComponent("card.cache", isDirectory: true)
        let wrongCache = unrelated.appendingPathComponent("card.cache", isDirectory: true)
        try FileManager.default.createDirectory(at: expectedCache, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wrongCache, withIntermediateDirectories: true)
        let mapped = EagleWalletCardCachePath.path(for: cardDirectory.path)
        require(mapped == expectedCache.path, "Only card extension should change")
        require(mapped != cardDirectory.path.replacingOccurrences(of: "pkpass", with: "cache"),
                "Fixture must expose the old global replacement")
        try FileManager.default.removeItem(atPath: mapped)
        require(!FileManager.default.fileExists(atPath: expectedCache.path), "Card cache was not removed")
        require(FileManager.default.fileExists(atPath: wrongCache.path), "Unrelated folder was removed")
        require(EagleWalletCardCachePath.path(for: ancestor.appendingPathComponent("plain").path)
                == ancestor.appendingPathComponent("plain.cache").path,
                "Non-pkpass mapping changed")
        print("PASS: bounded import and exact Wallet cache deletion")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-wallet-card-safety-") as directory:
        temp = Path(directory)
        fixture_file = temp / "Verify.swift"
        fixture_file.write_text(fixture)
        binary = temp / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(SOURCE), str(fixture_file), "-o", str(binary),
        ], check=True, cwd=ROOT)
        subprocess.run([str(binary), str(temp)], check=True, cwd=ROOT)


if __name__ == "__main__":
    main()
