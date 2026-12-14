#!/usr/bin/env python3
"""Build the opt-in iOS probe and run its equivalent on a macOS APFS volume.

The iOS object is not linked into Eagle. macOS results do not claim iPhone
behavior, storage cost, XPF parsing, or restart durability.
"""

import json
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "scripts/fixtures/xpf_fd_snapshot_device_probe.c"


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-xpf-device-probe-build-") as build:
        build_path = Path(build)
        mac_binary = build_path / "probe-macos"
        ios_object = build_path / "probe-ios-arm64e.o"
        common = ["-Wall", "-Wextra", "-Werror", "-std=c11", "-D_DARWIN_C_SOURCE"]
        subprocess.run(
            ["xcrun", "clang", *common, "-DEAGLE_XPF_SNAPSHOT_PROBE_MAIN",
             str(SOURCE), "-o", str(mac_binary)], check=True
        )
        subprocess.run(
            ["xcrun", "--sdk", "iphoneos", "clang", *common,
             "-miphoneos-version-min=16.0", "-arch", "arm64e", "-c",
             str(SOURCE), "-o", str(ios_object)], check=True
        )
        kind = subprocess.check_output(["file", str(ios_object)], text=True)
        assert "arm64e" in kind, kind
        with tempfile.TemporaryDirectory(prefix="eagle-xpf-device-probe-run-") as library:
            run = subprocess.run([str(mac_binary), library], text=True,
                                 capture_output=True, check=False)
            result = json.loads(run.stdout)
            assert run.returncode == 0, result
            for key, value in result.items():
                if key.endswith("_errno"):
                    assert value == 0, f"{key}={value}"
                elif key.endswith("_ok"):
                    assert value is True, f"{key}={value}"
            assert not list(Path(library).iterdir()), "probe left a temporary directory"
        print("macOS APFS: FD, clone, A-B-A, in-place CoW, fsync and cleanup passed")
        print("iPhoneOS SDK: arm64e probe object compiled; iPhone execution unverified")


if __name__ == "__main__":
    main()
