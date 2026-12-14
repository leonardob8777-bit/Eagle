#!/usr/bin/env python3
"""Exercise the real Composer draft pruner and both import entry points."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
MOVIE = (ROOT / app_source_path("EagleAdapters/Styles/EagleComposerVideo.swift")).read_text()
PHOTO = (ROOT / app_source_path("EagleAdapters/Styles/EagleComposerMediaImport.swift")).read_text()


def declaration(source: str, marker: str) -> str:
    assert source.count(marker) == 1, marker
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(source), marker
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def main() -> None:
    production = "\n\n".join([
        declaration(MOVIE, "nonisolated enum EagleComposerDrafts"),
        declaration(MOVIE, "nonisolated final class EagleComposerImportLease"),
        declaration(MOVIE, "nonisolated struct EagleComposerMovie: Transferable, Sendable"),
        declaration(PHOTO, "nonisolated struct EagleComposerPhoto: Transferable, Sendable"),
    ])
    source = """import CoreTransferable
import Darwin
import Foundation
import UniformTypeIdentifiers

enum EagleComposerError: Error { case photoTooLarge, videoTooLarge }

""" + production + "\n"
    with tempfile.TemporaryDirectory(prefix="eagle-composer-drafts-") as temporary:
        fixture = Path(temporary) / "ProductionDrafts.swift"
        fixture.write_text(source)
        binary = Path(temporary) / "check"
        subprocess.run([
            "swiftc", "-parse-as-library", "-swift-version", "6",
            str(ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(fixture), str(ROOT / "scripts/verify_eagle_composer_draft_pruning.swift"),
            "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)


if __name__ == "__main__":
    main()
