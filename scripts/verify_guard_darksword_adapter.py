#!/usr/bin/env python3
"""Compile the isolated DarkSword guard adapter with faultable native ops."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
source = root / "scripts/verify_guard_darksword_adapter.c"
thread = (root / app_source_path("kexploit/TaskRop/thread.m")).read_text()
remote = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
assert "EagleGuardDarkSwordAdapterCandidate.h" not in thread
assert "EagleGuardDarkSwordAdapterCandidate.h" not in remote
sdk = subprocess.check_output(
    ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
).strip()

with tempfile.TemporaryDirectory(prefix="eagle-guard-adapter-") as directory:
    binary = Path(directory) / "verify"
    sanitized = Path(directory) / "verify-sanitized"
    common = ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic"]
    subprocess.run(common + [str(source), "-o", str(binary)], check=True, timeout=45)
    subprocess.run([str(binary)], check=True, timeout=20)
    subprocess.run(
        common + ["-fsanitize=address,undefined", "-fno-omit-frame-pointer",
                  str(source), "-o", str(sanitized)],
        check=True, timeout=45,
    )
    subprocess.run([str(sanitized)], check=True, timeout=20)
    subprocess.run(
        common + ["-target", "arm64e-apple-ios16.0", "-isysroot", sdk,
                  "-fsyntax-only", str(source)],
        check=True, timeout=45,
    )

print("PASS: isolated checked DarkSword adapter, sanitizers and arm64e syntax")
