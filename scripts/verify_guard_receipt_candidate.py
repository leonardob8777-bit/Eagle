#!/usr/bin/env python3
"""Compile the isolated EXC_GUARD receipt and exercise injected native faults."""

from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = root / "scripts/verify_guard_receipt_candidate.c"
sdk = subprocess.check_output(
    ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
).strip()

with tempfile.TemporaryDirectory(prefix="eagle-guard-receipt-") as directory:
    binary = Path(directory) / "verify"
    sanitized = Path(directory) / "verify-sanitized"
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic",
         str(source), "-o", str(binary)],
        check=True, timeout=45,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic",
         "-fsanitize=address,undefined", "-fno-omit-frame-pointer", str(source),
         "-o", str(sanitized)],
        check=True, timeout=45,
    )
    subprocess.run([str(sanitized)], check=True, timeout=20)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic",
         "-target", "arm64e-apple-ios16.0", "-isysroot", sdk, "-fsyntax-only", str(source)],
        check=True, timeout=45,
    )

production = (root / "EagleSources/kexploit/TaskRop/thread.m").read_text()
assert "EagleGuardReceiptCandidate.h" not in production
assert "bool injectguardexc(uint64_t thread, uint64_t code)" in production
print("PASS: isolated EXC_GUARD receipt fixture and arm64e syntax; receipt not wired into active path")
