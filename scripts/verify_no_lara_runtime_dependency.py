#!/usr/bin/env python3
"""Reject an executable Lara dependency while preserving old-user migration data.

This gate does not claim independent authorship of inherited native code.
Pass --app with a fresh device build to check its packaged files and load commands.
"""

import argparse
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
from eagle_bundle_identity import (
    BRIDGE_PROJECT, CURRENT_BUNDLE_ID, LEGACY_BUNDLE_ID,
    application_configurations, expected_executable,
)


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "EagleSources"
PROJECT = ROOT / "Eagle.xcodeproj/project.pbxproj"
SOURCE_SUFFIXES = {".swift", ".m", ".mm", ".h", ".c", ".cc", ".cpp", ".cxx"}
OLD_MANAGER = re.compile(r"\b(?:laramgr|LaraL10n|LaraApp)\b")
LARA_IMPORT = re.compile(r"(?:^\s*import\s+|^\s*@import\s+|#\s*(?:import|include)\s*[<\"])(?:lara|Lara)(?:[./>\";\s]|$)", re.M)
LARA_RUNTIME_LINK = re.compile(
    r"(?:^|[/@])(?:lib)?lara[^/\s]*(?:/|$)",
    re.I,
)
MACHO_MAGICS = {
    b"\xfe\xed\xfa\xce", b"\xce\xfa\xed\xfe",  # 32-bit Mach-O
    b"\xfe\xed\xfa\xcf", b"\xcf\xfa\xed\xfe",  # 64-bit Mach-O
    b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca",  # fat Mach-O
    b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca",  # fat64 Mach-O
}


def forbidden_file(path: Path) -> bool:
    name = path.name.lower()
    return (name in {"lara", "laramgr.swift"}
            or name.startswith("liblara")
            or name.startswith("lara") and name.endswith((".app", ".appex", ".framework", ".dylib")))


def bundled_macho_files(app: Path):
    """Inspect every regular bundle file by four magic bytes, without reading assets."""
    root = app.resolve(strict=True)

    def raise_walk_error(error):
        raise error

    for directory, subdirectories, filenames in os.walk(
        app, followlinks=False, onerror=raise_walk_error
    ):
        for name in [*subdirectories, *filenames]:
            path = Path(directory) / name
            assert not forbidden_file(path), f"Lara component in app: {path}"
            mode = path.lstat().st_mode
            if stat.S_ISLNK(mode):
                try:
                    target = path.resolve(strict=True)
                except (OSError, RuntimeError) as error:
                    raise AssertionError(f"Broken or cyclic bundle symlink: {path}") from error
                assert target.is_relative_to(root), f"Bundle symlink escapes app: {path} -> {target}"
                # The target has a physical path under root, which os.walk scans.
                continue
            if stat.S_ISDIR(mode):
                continue
            assert stat.S_ISREG(mode), f"Unexpected non-file in app: {path}"
            with path.open("rb") as stream:
                if stream.read(4) in MACHO_MAGICS:
                    yield path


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
    for relative, identifier, product in (
        ("Eagle.xcodeproj/project.pbxproj", CURRENT_BUNDLE_ID, "Eagle"),
        (BRIDGE_PROJECT, LEGACY_BUNDLE_ID, "EagleTransfer"),
    ):
        configurations = application_configurations(ROOT / relative)
        assert set(configurations) == {"Debug", "Release"}, "Unexpected identity configuration"
        for settings in configurations.values():
            assert settings["PRODUCT_BUNDLE_IDENTIFIER"] == identifier, \
                f"Identity does not match the main/transfer role: {relative}"
            assert settings["PRODUCT_NAME"] == product, "Unexpected application executable"
    for source in (ROOT / "source.json", ROOT / "source_nightly.json"):
        assert LEGACY_BUNDLE_ID in source.read_text(), f"Historical distribution identity drift: {source}"


def verify_app(app: Path) -> None:
    assert app.is_dir() and not app.is_symlink(), f"Built app missing or linked: {app}"
    binaries = list(bundled_macho_files(app))
    info = plistlib.loads((app / "Info.plist").read_bytes())
    main = app / expected_executable(info)
    assert main.is_file() and not main.is_symlink(), f"Missing expected binary: {main}"
    assert main in binaries, f"Expected Mach-O executable missing: {main}"
    for binary in binaries:
        loads = subprocess.check_output(["otool", "-L", str(binary)], text=True)
        for line in loads.splitlines():
            # Fat Mach-O files have one non-indented header per architecture.
            if not line[:1].isspace():
                continue
            install_name = line.strip().split(" (", 1)[0]
            assert not LARA_RUNTIME_LINK.search(install_name), \
                f"Lara dynamic load command in {binary}: {install_name}"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, help="freshly built Eagle.app to inspect")
    args = parser.parse_args()
    verify_sources()
    verify_project()
    if args.app:
        verify_app(args.app)
    print("PASS: no executable Lara component; main and local-transfer identities are explicit")


if __name__ == "__main__":
    main()
