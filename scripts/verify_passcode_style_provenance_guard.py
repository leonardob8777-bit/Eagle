#!/usr/bin/env python3
"""Verify safe new Passcode admission without claiming historical recovery."""

from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1]
subprocess.run([
    "python3", str(ROOT / "scripts/verify_passcode_style_presence_lab.py"),
    "--guard-only",
], check=True)
