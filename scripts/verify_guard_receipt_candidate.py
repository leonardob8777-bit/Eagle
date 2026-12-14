#!/usr/bin/env python3
"""Compile the isolated EXC_GUARD receipt and exercise injected native faults."""

from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
sdk = subprocess.check_output(
    ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
).strip()

with tempfile.TemporaryDirectory(prefix="eagle-guard-receipt-") as directory:
    for filename in ("verify_guard_receipt_candidate.c", "verify_guard_byte_memory.c"):
        source = root / "scripts" / filename
        binary = Path(directory) / filename.removesuffix(".c")
        sanitized = Path(directory) / (binary.name + "-sanitized")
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
print("PASS: isolated EXC_GUARD fixtures and arm64e syntax; receipt not wired into active path")
