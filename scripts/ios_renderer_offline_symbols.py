#!/usr/bin/env python3
"""Inventory renderer candidate symbols in supplied iOS system files.

This tool reads local framework binaries only. Symbol presence cannot establish
a live SpringBoard host, the correct view or effect compatibility on a device.
"""

import argparse
import hashlib
import json
import os
import plistlib
import re
import selectors
import subprocess
import time
from pathlib import Path


FRAMEWORKS = {
    "SpringBoard": Path("System/Library/PrivateFrameworks/SpringBoard.framework/SpringBoard"),
    "SpringBoardHome": Path("System/Library/PrivateFrameworks/SpringBoardHome.framework/SpringBoardHome"),
}
MAX_BINARY_BYTES = 128 * 1024 * 1024
MAX_NM_BYTES = 16 * 1024 * 1024
NM_TIMEOUT_SECONDS = 30
METHOD = re.compile(r"^([+-])\[([A-Za-z_][A-Za-z_0-9]*) ([^]]+)\]$")

DOCK_ROUTES = (
    ("SpringBoard", "SBIconController", "iconManager"),
    ("SpringBoard", "SBIconController", "dockView"),
    ("SpringBoard", "SBIconController", "dockListView"),
    ("SpringBoardHome", "SBHIconManager", "rootFolderController"),
    ("SpringBoardHome", "SBHIconManager", "dockView"),
    ("SpringBoardHome", "SBHIconManager", "dockListView"),
    ("SpringBoardHome", "SBRootFolderController", "dockView"),
    ("SpringBoardHome", "SBRootFolderController", "dockListView"),
    ("SpringBoardHome", "SBRootFolderView", "dockView"),
    ("SpringBoardHome", "SBRootFolderView", "dockListView"),
    ("SpringBoardHome", "SBDockView", "dockListView"),
)
ISLAND_CLASSES = (
    ("SpringBoard", "SBSystemApertureWindow"),
    ("SpringBoard", "SBSystemApertureViewController"),
    ("SpringBoard", "_SBSystemApertureViewController"),
)
ISLAND_PARENT_SELECTORS = ("containerBackgroundParent", "_containerBackgroundParent")


def system_version(root: Path) -> tuple[str, str]:
    path = root / "System/Library/CoreServices/SystemVersion.plist"
    if not path.is_file() or path.is_symlink() or path.stat().st_size > 64 * 1024:
        raise ValueError("SystemVersion.plist is missing or invalid")
    with path.open("rb") as stream:
        data = plistlib.load(stream)
    version, build = data.get("ProductVersion"), data.get("ProductBuildVersion")
    if not isinstance(version, str) or not isinstance(build, str) or not version or not build:
        raise ValueError("SystemVersion.plist lacks version or build")
    return version, build


def binary_digest(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_symbols(path: Path) -> set[str]:
    if not path.is_file() or path.is_symlink():
        raise ValueError(f"Framework binary is missing or linked: {path.name}")
    size = path.stat().st_size
    if size <= 0 or size > MAX_BINARY_BYTES:
        raise ValueError(f"Framework binary size exceeds probe bound: {path.name}")
    process = subprocess.Popen(
        ["/usr/bin/nm", "-aj", str(path)],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
    )
    output = bytearray()
    deadline = time.monotonic() + NM_TIMEOUT_SECONDS
    selector = selectors.DefaultSelector()
    try:
        assert process.stdout is not None
        selector.register(process.stdout, selectors.EVENT_READ)
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not selector.select(remaining):
                raise ValueError(f"nm exceeded time bound: {path.name}")
            chunk = os.read(process.stdout.fileno(), 64 * 1024)
            if not chunk:
                break
            output.extend(chunk)
            if len(output) > MAX_NM_BYTES:
                raise ValueError(f"Symbol output exceeds probe bound: {path.name}")
        try:
            status = process.wait(timeout=max(0, deadline - time.monotonic()))
        except subprocess.TimeoutExpired as error:
            raise ValueError(f"nm exceeded time bound: {path.name}") from error
        if status != 0:
            raise ValueError(f"nm could not inspect {path.name}")
    finally:
        selector.close()
        if process.poll() is None:
            process.kill()
        process.wait()
    return set(output.decode("utf-8", errors="replace").splitlines())


def method_present(symbols: set[str], owner: str, selector: str) -> bool:
    # Dock routes traverse live objects. A class method with the same selector
    # does not establish that an instance can answer that call.
    return f"-[{owner} {selector}]" in symbols


def build_report(root: Path, inspector=read_symbols) -> dict:
    version, build = system_version(root)
    symbols = {}
    binaries = []
    for name, relative in FRAMEWORKS.items():
        path = root / relative
        symbols[name] = inspector(path)
        binaries.append({
            "framework": name,
            "bytes": path.stat().st_size,
            "sha256": binary_digest(path),
        })

    parent_owners = []
    for framework, names in symbols.items():
        for symbol in names:
            match = METHOD.fullmatch(symbol)
            if match and match.group(1) == "-" and match.group(3) in ISLAND_PARENT_SELECTORS:
                parent_owners.append((framework, match.group(2), match.group(3)))
    parent_owners.sort()

    return {
        "evidence": "offline-framework-symbols-only",
        "ios_version": version,
        "ios_build": build,
        "binaries": binaries,
        "dock_method_symbols": [
            {"framework": framework, "owner": owner, "selector": selector,
             "present": method_present(symbols[framework], owner, selector)}
            for framework, owner, selector in DOCK_ROUTES
        ],
        "island_class_symbols": [
            {"framework": framework, "class": name,
             "present": f"_OBJC_CLASS_$_{name}" in symbols[framework]}
            for framework, name in ISLAND_CLASSES
        ],
        "island_parent_selector_symbols": [
            {"framework": framework, "owner": owner, "selector": selector}
            for framework, owner, selector in parent_owners[:32]
        ],
        "island_parent_selector_results_truncated": len(parent_owners) > 32,
        "live_host": "unverified",
        "surface_geometry_and_format": "unverified",
        "device_effect_and_restore": "unverified",
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime-root", required=True, type=Path,
                        help="Root of a locally supplied iOS runtime or extracted system image")
    arguments = parser.parse_args()
    try:
        report = build_report(arguments.runtime_root)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
