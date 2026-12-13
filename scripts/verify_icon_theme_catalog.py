#!/usr/bin/env python3
"""Exercise the local icon theme catalog against temporary directories."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Foundation

@main enum Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let catalog = root.appendingPathComponent("catalog", isDirectory: true)
        let missing = root.appendingPathComponent("absent", isDirectory: true)
        let file = root.appendingPathComponent("not-a-directory")
        try Data().write(to: file)

        precondition(EagleIconThemeCatalog.load(in: missing, fileManager: fm).isEmpty)
        precondition(EagleIconThemeCatalog.load(in: file, fileManager: fm).isEmpty)
        try fm.createDirectory(at: catalog, withIntermediateDirectories: false)
        precondition(EagleIconThemeCatalog.load(in: catalog, fileManager: fm).isEmpty)
        try Data().write(to: catalog.appendingPathComponent("ignored.png"))
        try Data().write(to: catalog.appendingPathComponent(".ignored.png"))

        let expectedCounts = [
            "Zorro": 0,
            "beta": 3,
            "Árbol": 1,
            ".oculto": 1,
            "東京": 0,
        ]
        for name in ["Zorro", "東京", "beta", "Árbol", ".oculto"] {
            try fm.createDirectory(
                at: catalog.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: false
            )
        }
        for name in [".theme-import-draft", ".theme-previous-recovery"] {
            let pending = catalog.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: pending, withIntermediateDirectories: false)
            try Data().write(to: pending.appendingPathComponent("icon.png"))
        }
        let beta = catalog.appendingPathComponent("beta", isDirectory: true)
        for name in ["first.PNG", ".hidden.png", "README", "photo.jpg"] {
            try Data().write(to: beta.appendingPathComponent(name))
        }
        let pngDirectory = beta.appendingPathComponent("nested.png", isDirectory: true)
        try fm.createDirectory(at: pngDirectory, withIntermediateDirectories: false)
        try Data().write(to: pngDirectory.appendingPathComponent("ignored.png"))
        try Data().write(to: catalog.appendingPathComponent("Árbol/icon.PnG"))
        try Data().write(to: catalog.appendingPathComponent(".oculto/.icon.png"))

        let entries = EagleIconThemeCatalog.load(in: catalog, fileManager: fm)
        let expectedNames = expectedCounts.keys.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        precondition(entries.map(\.name) == expectedNames, "Catalog order or directory filtering changed")
        precondition(entries.allSatisfy { expectedCounts[$0.name] == $0.iconCount },
                     "Direct PNG entry counts changed")
        let selection = EagleIconThemeCatalog.retainedSelection(
            ["東京", "beta", "Beta", "absent", ".oculto", "beta", "Árbol", "Zorro", "zorro"],
            availableNames: entries.map(\.name)
        )
        precondition(selection == ["東京", "beta", ".oculto", "beta", "Árbol", "Zorro"],
                     "Selection lost exact matching, its order or duplicates")
        precondition(EagleIconThemeCatalog.retainedSelection(["missing"], availableNames: []).isEmpty)
        print("PASS: local catalog filtering, PNG counts, localized order and exact selection retention")
    }
}
'''


def main():
    root = Path(__file__).resolve().parents[1]
    source = root / app_source_path("EagleAdapters/IconThemes/EagleIconThemeCatalog.swift")
    with tempfile.TemporaryDirectory(prefix="eagle-icon-theme-catalog-") as directory:
        work = Path(directory)
        fixture = work / "Fixture.swift"
        fixture.write_text(FIXTURE)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(fixture), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary), str(work)], check=True, timeout=15)


if __name__ == "__main__":
    main()
