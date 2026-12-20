#!/usr/bin/env python3
"""Exercise Dock catalog decoding against independent current contracts.

The fixture supplies its own expected results for malformed JSON, schema
precedence, supported package formats, stable order and duplicate retention.
No historical repository or application process is needed.
"""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


repo = Path(__file__).resolve().parents[1]
core_dir = repo / app_source_path("EagleCore/DockGallery")
model = core_dir / "EagleDockGalleryTheme.swift"
catalog = core_dir / "EagleDockGalleryCatalog.swift"
fixture = repo / "scripts/verify_eagle_dock_catalog.swift"
flags = ["-swift-version", "5", "-default-isolation", "MainActor",
         "-strict-concurrency=complete", "-warnings-as-errors"]

source = catalog.read_text()
assert source.startswith("import Foundation\n"), "Catalog lost its Foundation-only boundary"
assert "import SwiftUI" not in source and "import UIKit" not in source
assert "let schemaVersion: Int" in source and "let themes: [EagleDockGalleryTheme]" in source
assert "JSONDecoder().decode(EagleDockGalleryCatalog.self, from: data)" in source
assert "guard catalog.schemaVersion == 1 else { throw URLError(.cannotParseResponse) }" in source
assert "return catalog.themes.filter { $0.isSupportedPackage }" in source
assert all(name not in source for name in (
    "laramgr", "EagleAccessManager", "LaraL10n", "URLSession", "FileManager", "Task",
)), "Core catalog acquired a transport, access, or UI dependency"


def compile_fixture(work: Path, catalog_source: Path, name: str) -> Path:
    binary = work / name
    result = subprocess.run(
        ["swiftc", *flags, "-parse-as-library", str(model), str(catalog_source),
         str(fixture), "-o", str(binary)], capture_output=True, text=True, timeout=90,
    )
    assert result.returncode == 0, f"Swift fixture did not compile: {result.stderr[-3000:]}"
    return binary


with tempfile.TemporaryDirectory(prefix="eagle-dock-catalog-") as directory:
    work = Path(directory)
    binary = compile_fixture(work, catalog, "verify")
    subprocess.run([str(binary)], check=True, timeout=45)

    # These changes must fail the independent fixture. Keep mutations to the
    # pure decoder so no application, filesystem or network access is involved.
    mutations = {
        "accept-new-schema": ("catalog.schemaVersion == 1", "catalog.schemaVersion >= 1"),
        "drop-filter": ("return catalog.themes.filter { $0.isSupportedPackage }",
                        "return catalog.themes"),
        "invert-filter": ("$0.isSupportedPackage", "!$0.isSupportedPackage"),
    }
    for name, (old, new) in mutations.items():
        assert source.count(old) == 1, f"Mutation boundary changed: {name}"
        mutated = work / f"{name}.swift"
        mutated.write_text(source.replace(old, new, 1))
        result = subprocess.run(
            [str(compile_fixture(work, mutated, name))],
            capture_output=True, text=True, timeout=45,
        )
        assert result.returncode != 0, f"Catalog fixture missed mutation: {name}"
    print(f"PASS: {len(mutations)} catalog mutations rejected without historical Lara source")
