#!/usr/bin/env python3
"""Reject an executable Lara dependency while preserving old-user migration data.

This gate does not claim independent authorship of inherited native code.
Pass --app with a fresh device build to check its packaged files and load commands.
"""

import argparse
from pathlib import Path
import plistlib
import re
import subprocess


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "EagleSources"
PROJECT = ROOT / "Eagle.xcodeproj/project.pbxproj"
EXISTING_BUNDLE_ID = "com.leonardobaptiste.laracustom"
SOURCE_SUFFIXES = {".swift", ".m", ".mm", ".h", ".c"}
OLD_MANAGER = re.compile(r"\b(?:laramgr|LaraL10n|LaraApp)\b")
LARA_IMPORT = re.compile(r"(?:^\s*import\s+|^\s*@import\s+|#\s*(?:import|include)\s*[<\"])(?:lara|Lara)(?:[./>\";\s]|$)", re.M)


def forbidden_file(path: Path) -> bool:
    name = path.name.lower()
    return name in {"lara", "lara.app", "laramgr.swift"} or name.startswith("liblara.")


def verify_sources() -> None:
    assert not (ROOT / "lara").exists(), "A Lara source tree is present"
    for path in SOURCES.rglob("*"):
        assert not forbidden_file(path), f"Packaged Lara component: {path}"
        if not path.is_file() or path.suffix not in SOURCE_SUFFIXES:
            continue
        source = path.read_text(errors="replace")
        assert not OLD_MANAGER.search(source), f"Executable Lara manager reference: {path}"
        assert not LARA_IMPORT.search(source), f"Lara module import: {path}"
        assert "liblara" not in source.lower(), f"Lara library reference: {path}"


def verify_project() -> None:
    project = PROJECT.read_text()
    assert "liblara" not in project.lower(), "Xcode links or embeds a Lara library"
    assert "lara/" not in project.lower(), "Xcode references the Lara source tree"
    assert project.count(f"PRODUCT_BUNDLE_IDENTIFIER = {EXISTING_BUNDLE_ID};") == 2, \
        "Bundle identity changed; existing users would lose the normal upgrade path"
    for source in (ROOT / "source.json", ROOT / "source_nightly.json"):
        assert EXISTING_BUNDLE_ID in source.read_text(), f"Distribution identity drift: {source}"


def verify_app(app: Path) -> None:
    assert app.is_dir(), f"Built app missing: {app}"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    assert info.get("CFBundleIdentifier") == EXISTING_BUNDLE_ID, \
        "Built app has a different bundle identity"
    for path in app.rglob("*"):
        assert not forbidden_file(path), f"Lara component in app: {path}"
    binaries = [app / "Eagle", *app.glob("Frameworks/*.dylib")]
    for binary in binaries:
        assert binary.is_file(), f"Missing expected binary: {binary}"
        loads = subprocess.check_output(["otool", "-L", str(binary)], text=True)
        assert "liblara" not in loads.lower(), f"Lara dynamic load command: {binary}"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, help="freshly built Eagle.app to inspect")
    args = parser.parse_args()
    verify_sources()
    verify_project()
    if args.app:
        verify_app(args.app)
    print("PASS: no executable Lara component; legacy data paths and upgrade identity retained")


if __name__ == "__main__":
    main()
