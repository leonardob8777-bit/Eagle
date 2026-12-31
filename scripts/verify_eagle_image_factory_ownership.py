#!/usr/bin/env python3
"""Exercise Cocoa object ownership across an autorelease pool per call.

This Foundation-only lifetime model never dereferences an expired pointer.
It validates the ownership assumption behind the iOS 27 image/array change;
it does not simulate the native transport or prove the on-device symptom.
"""
from pathlib import Path
import subprocess
import tempfile


def main():
    fixture = Path(__file__).resolve().parent / "fixtures" / "EagleImageFactoryOwnership.m"
    with tempfile.TemporaryDirectory(prefix="eagle-image-ownership-") as directory:
        binary = Path(directory) / "ownership"
        subprocess.run(
            [
                "xcrun", "clang", "-fno-objc-arc", "-fobjc-exceptions", "-fexceptions",
                "-Wall", "-Wextra", "-Werror", "-framework", "Foundation",
                str(fixture), "-o", str(binary),
            ],
            check=True,
            timeout=60,
        )
        subprocess.run([str(binary)], check=True, timeout=10)


if __name__ == "__main__":
    main()
