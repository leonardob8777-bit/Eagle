#!/usr/bin/env python3
"""Exercise the actual bounded Island catalog disk fallback."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/EagleAdapters/IslandGallery/EagleIslandGalleryCatalogLoader.swift"


def main() -> None:
    source = SOURCE.read_text()
    helper = declaration(source, "static func readCachedCatalog(")
    assert "readCachedCatalog(at: saved, maximumBytes: 2 * 1024 * 1024)" in source
    fixture = r'''
import Darwin
import Foundation

nonisolated enum CacheRead {
/* ACTUAL_HELPER */
}

@main struct Checks {
    static func error(_ url: URL) -> (String, Int) {
        do {
            _ = try CacheRead.readCachedCatalog(at: url, maximumBytes: 2 * 1024 * 1024)
            preconditionFailure("Expected a rejected cache")
        } catch {
            let error = error as NSError
            return (error.domain, error.code)
        }
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let cache = root.appendingPathComponent("catalog.json")
        let valid = Data(#"{"schemaVersion":1,"themes":[]}"#.utf8)
        try valid.write(to: cache)
        let readValid = try CacheRead.readCachedCatalog(at: cache, maximumBytes: 2 * 1024 * 1024)
        precondition(readValid == valid)
        precondition(error(root.appendingPathComponent("missing")) == (NSCocoaErrorDomain, 260))

        let exact = root.appendingPathComponent("exact")
        try Data(repeating: 32, count: 2 * 1024 * 1024).write(to: exact)
        let readExact = try CacheRead.readCachedCatalog(at: exact, maximumBytes: 2 * 1024 * 1024)
        precondition(readExact.count == 2 * 1024 * 1024)
        let large = root.appendingPathComponent("large")
        try Data(repeating: 32, count: 2 * 1024 * 1024 + 1).write(to: large)
        precondition(error(large) == (NSURLErrorDomain, URLError.cannotParseResponse.rawValue))

        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: cache)
        precondition(error(link) == (NSCocoaErrorDomain, 256))
        let hardlink = root.appendingPathComponent("hardlink")
        try FileManager.default.linkItem(at: cache, to: hardlink)
        precondition(error(hardlink) == (NSCocoaErrorDomain, 256))
        let fifo = root.appendingPathComponent("fifo")
        precondition(fifo.path.withCString { mkfifo($0, 0o600) } == 0)
        precondition(error(fifo) == (NSCocoaErrorDomain, 256))
        let folder = root.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        precondition(error(folder) == (NSCocoaErrorDomain, 256))
        print("PASS: Island cache reader bounds memory and rejects links, FIFO and folders")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-island-cache-") as directory:
        root = Path(directory)
        test = root / "Checks.swift"
        test.write_text(fixture.replace("/* ACTUAL_HELPER */", helper))
        binary = root / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(test), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary), str(root)], cwd=ROOT, check=True, timeout=10)


if __name__ == "__main__":
    main()
