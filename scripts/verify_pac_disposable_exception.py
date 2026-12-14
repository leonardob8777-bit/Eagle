#!/usr/bin/env python3
"""Compile real exc.m and exercise one lab-only Mach recovery in disposable processes."""

import pathlib
import subprocess
import sys
import tempfile


ROOT = pathlib.Path(__file__).resolve().parents[1]
EXC_DIR = ROOT / "EagleSources/kexploit/TaskRop"
FIXTURE = ROOT / "scripts/fixtures/pac_disposable_exception.m"


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="eagle-pac-exc-") as temp:
        binary = pathlib.Path(temp) / "pac_disposable_exception"
        command = [
            "xcrun", "clang", "-fobjc-arc", "-fmodules", "-Wall", "-Wextra",
            "-I", str(ROOT / "EagleSources/kexploit"), "-I", str(EXC_DIR),
            str(FIXTURE), str(EXC_DIR / "exc.m"),
            "-framework", "Foundation", "-o", str(binary),
        ]
        subprocess.run(command, check=True, timeout=60)
        for failure in ("pc", "lr"):
            run = subprocess.run(
                [str(binary), failure], capture_output=True, text=True, timeout=10
            )
            print(run.stdout, end="")
            print(run.stderr, file=sys.stderr, end="")
            if run.returncode != 0:
                return run.returncode or 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
