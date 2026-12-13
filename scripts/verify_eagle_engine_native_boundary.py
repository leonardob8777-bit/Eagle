#!/usr/bin/env python3
"""Keep direct DarkSword calls outside its adapter from growing unnoticed.

The baseline was taken from d98adf11. This is a dependency inventory, not a
native engine or device test. Decreasing the recorded counts is allowed. Any
new call site needs a deliberate review of the backend boundary before its
baseline is changed.
"""

import json
import re
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE_ROOT = ROOT / "EagleSources"
BASELINE = ROOT / "scripts/fixtures/engine_direct_calls_20261213.json"
CALL = re.compile(r"\bds_[A-Za-z_][A-Za-z_0-9]*\s*\(")
SOURCE_SUFFIXES = {".swift", ".m", ".mm", ".c", ".h"}
ENGINE_FILES = {
    "EagleSources/kexploit/darksword.h",
    "EagleSources/kexploit/darksword.m",
    "EagleSources/EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift",
}


def inventory():
    counts = {}
    for path in SOURCE_ROOT.rglob("*"):
        if not path.is_file() or path.suffix not in SOURCE_SUFFIXES:
            continue
        relative = path.relative_to(ROOT).as_posix()
        if relative in ENGINE_FILES:
            continue
        count = len(CALL.findall(path.read_text(errors="replace")))
        if count:
            counts[relative] = count
    return counts


def main():
    baseline = json.loads(BASELINE.read_text())
    current = inventory()
    increases = {
        path: (baseline.get(path, 0), count)
        for path, count in sorted(current.items())
        if count > baseline.get(path, 0)
    }
    if increases:
        for path, (old, new) in increases.items():
            print(f"FAIL: {path}: direct ds_* calls increased {old} -> {new}")
        raise SystemExit(1)
    old_total = sum(baseline.values())
    new_total = sum(current.values())
    print(
        f"PASS: direct native DarkSword calls outside its adapter "
        f"{old_total} -> {new_total} across {len(current)} files; "
        "dependency count only, no device proof"
    )


if __name__ == "__main__":
    main()
