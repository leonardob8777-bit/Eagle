#!/usr/bin/env python3
"""Check the current UI ivar helper against local Objective-C runtime metadata.

Requires macOS and Xcode command-line tools. Only the extracted helper is
compiled with Foundation and local adapters; no engine, device or remote
transport is linked. A byte reader that always returns false is an injected
test condition, not an explanation of a physical diagnostic.
"""
from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/kexploit/pe/rc.m"
FIXTURE = Path(__file__).resolve().parent / "fixtures/island_cutout_ivar_encoding.m"


def function(source: str, marker: str) -> str:
    start = source.index(marker)
    cursor, depth = source.index("{", start) + 1, 1
    while depth:
        assert cursor < len(source), f"unterminated function: {marker}"
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def main() -> None:
    if sys.platform != "darwin":
        raise SystemExit("This local Foundation fixture requires macOS and Xcode command-line tools.")

    helper = function(SOURCE.read_text(), "static uint64_t eagle_cutout_probe_ivar(")
    assert "remoteRead:" not in helper, "type checking must not depend on copying metadata bytes"
    assert helper.count("probe->proc, memchr, encoding, '@', 1") == 1, "check exactly the first byte"
    assert "objectType = encodingChecked && match == encoding;" in helper
    assert "encodingChecked = probe->proc.healthy && !probe->proc.lastCallTimedOut;" in helper

    fixture = FIXTURE.read_text()
    assert fixture.count("/* EXTRACTED_PRODUCTION */") == 1
    fixture = fixture.replace("/* EXTRACTED_PRODUCTION */", helper)
    with tempfile.TemporaryDirectory(prefix="eagle-cutout-ivar-") as temporary:
        directory = Path(temporary)
        source = directory / "Fixture.m"
        binary = directory / "verify"
        source.write_text(fixture)
        subprocess.run([
            "xcrun", "clang", "-fno-objc-arc", "-fblocks", "-fobjc-exceptions", "-fexceptions",
            str(source), "-framework", "Foundation", "-lobjc", "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=15)


if __name__ == "__main__":
    main()
