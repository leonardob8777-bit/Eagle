#!/usr/bin/env python3
"""Run the production KAMUI journal against temporary host directories."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "scripts/verify_kamui_receipt_journal.m"

with tempfile.TemporaryDirectory(prefix="eagle-kamui-journal-") as directory:
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "clang", "-x", "objective-c", "-fobjc-arc", "-fmodules",
        "-framework", "Foundation", str(SOURCE), "-o", str(binary),
    ], check=True, timeout=45)
    for mode in (
        "publish", "verify-after-restart", "missing-location", "fail-parent-fsync", "fail-file-fsync", "fail-rename",
        "fail-directory-fsync", "partial-file", "symlink-root", "symlink-file",
        "public-file", "public-root", "conflicting-mirror", "malformed-legacy",
        "anchor-errors", "direct-descriptor-path", "native-mutations-paused",
        "legacy", "retry-after-mirror-failure", "stale-identical-mirror", "truncated-target",
        "orphan-budget",
        "manifest-budget",
    ):
        root = Path(directory) / mode / "journal"
        if mode == "verify-after-restart":
            root = Path(directory) / "publish" / "journal"
        subprocess.run([str(binary), mode, str(root)], check=True, timeout=15)
