#!/usr/bin/env python3
"""Check that Eagle no longer links or packages the unused downloader library.

Pass --app after a device build to inspect that specific product as well.
"""

import argparse
import json
from pathlib import Path
import re
import subprocess


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "Eagle.xcodeproj/project.pbxproj"
LIBRARY = "libgrabkernel2.dylib"
XPF = "libxpf.dylib"


def linked_libraries(binary: Path) -> str:
    return subprocess.check_output(["otool", "-L", str(binary)], text=True)


def verify_project() -> None:
    source = PROJECT.read_text()
    assert LIBRARY not in source, "Xcode still links, copies, or signs the old library"
    project = json.loads(subprocess.check_output(
        ["plutil", "-convert", "json", "-o", "-", str(PROJECT)], text=True))
    objects = project["objects"]
    xpf_files = {key for key, value in objects.items()
                 if value.get("isa") == "PBXFileReference"
                 and value.get("path") == f"EagleSources/lib/{XPF}"}
    assert len(xpf_files) == 1, "XPF project reference missing or ambiguous"
    xpf_builds = {key for key, value in objects.items()
                  if value.get("isa") == "PBXBuildFile"
                  and value.get("fileRef") in xpf_files}
    assert len(xpf_builds) == 1, "XPF build reference missing or ambiguous"
    assert any(value.get("isa") == "PBXCopyFilesBuildPhase"
               and xpf_builds <= set(value.get("files", []))
               for value in objects.values()), "XPF is no longer embedded"
    signing = [value for value in objects.values()
               if value.get("isa") == "PBXShellScriptBuildPhase"
               and value.get("name") == "Prepare Bundle for Signing"]
    assert len(signing) == 1 and XPF in signing[0].get("shellScript", ""), \
        "XPF signing phase missing"


def verify_sources() -> None:
    assert not (ROOT / f"EagleSources/lib/{LIBRARY}").exists()
    assert not (ROOT / "EagleSources/headers/libgrabkernel2.h").exists()
    for path in (ROOT / "EagleSources").rglob("*"):
        if path.suffix not in {".c", ".h", ".m", ".mm", ".swift"}:
            continue
        source = path.read_text()
        assert LIBRARY not in source, f"Runtime library name remains: {path}"
        assert not re.search(r"\bgrab(?:_kernelcache|kernel)\s*\(", source), \
            f"Executable downloader call remains: {path}"
    xpf_path = ROOT / f"EagleSources/lib/{XPF}"
    assert xpf_path.is_file(), "XPF binary was removed"
    assert LIBRARY not in linked_libraries(xpf_path), "XPF still depends on downloader"


def verify_packager() -> None:
    script = (ROOT / "scripts/build_ipa.sh").read_text()
    embedded = re.search(r"EMBEDDED_BINARIES=\((.*?)\n\)", script, re.S)
    assert embedded, "Embedded binary list missing"
    assert XPF in embedded.group(1) and LIBRARY not in embedded.group(1), \
        "IPA signer must contain XPF but not downloader"
    assert "otool -L" in script and "stale libgrabkernel2.dylib" in script, \
        "IPA packager must reject stale copies and link commands"


def verify_app(app: Path) -> None:
    assert app.is_dir(), f"Built app missing: {app}"
    obsolete = app / f"Frameworks/{LIBRARY}"
    assert not obsolete.exists() and not obsolete.is_symlink(), \
        "Old library still embedded in built app"
    assert (app / f"Frameworks/{XPF}").is_file(), "XPF missing from built app"
    loads = linked_libraries(app / "Eagle")
    assert LIBRARY not in loads, "Eagle still has LC_LOAD_DYLIB for downloader"
    assert XPF in loads, "Eagle lost its XPF link"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, help="optional freshly built Eagle.app")
    args = parser.parse_args()
    verify_project()
    verify_sources()
    verify_packager()
    if args.app:
        verify_app(args.app)
    print("Unused kernelcache downloader removed; XPF link and embed preserved")


if __name__ == "__main__":
    main()
