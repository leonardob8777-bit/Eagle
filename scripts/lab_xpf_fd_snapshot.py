#!/usr/bin/env python3
"""Run a disposable macOS APFS fixture for a proposed XPF FD snapshot.

This does not link the iOS-only XPF library or change Eagle's runtime path.
"""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "scripts/fixtures/xpf_fd_snapshot_lab.c"


with tempfile.TemporaryDirectory(prefix="eagle-xpf-fd-snapshot-") as directory:
    output = Path(directory) / "lab"
    subprocess.run(
        ["xcrun", "--sdk", "macosx", "clang", "-std=c11", "-D_DARWIN_C_SOURCE",
         "-Wall", "-Wextra", "-Werror", str(SOURCE), "-o", str(output)],
        cwd=ROOT, check=True, timeout=60,
    )
    subprocess.run([str(output), directory], cwd=ROOT, check=True, timeout=20)
