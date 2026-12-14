#!/usr/bin/env python3
"""Compile the isolated EXC_GUARD receipt and exercise injected native faults."""

from pathlib import Path
import subprocess
import tempfile

import verify_guard_exception_offset_matrix as offset_matrix

root = Path(__file__).resolve().parents[1]
sdk = subprocess.check_output(
    ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
).strip()

with tempfile.TemporaryDirectory(prefix="eagle-guard-receipt-") as directory:
    byte_binary = None
    byte_sanitized = None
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
        if filename == "verify_guard_byte_memory.c":
            byte_binary = binary
            byte_sanitized = sanitized

    # Extract and compile the offset assignments from the active offsets.m.
    # Each row then drives the actual byte-memory receipt fixture; no copied
    # offset table can make this laboratory test pass after a source change.
    assert byte_binary is not None and byte_sanitized is not None
    harness, count = offset_matrix.build_harness(offset_matrix.OFFSETS.read_text())
    matrix_source = Path(directory) / "matrix.c"
    matrix_binary = Path(directory) / "matrix"
    matrix_source.write_text(harness)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
         "-Wno-unused-variable", str(matrix_source), "-o", str(matrix_binary)],
        check=True, timeout=45,
    )
    cpu_names = sorted(set(offset_matrix.CPU_RE.findall(harness)))
    cpu_ids = {name: str(index) for index, name in enumerate(cpu_names, 1)}
    mismatches = []
    tested = 0
    for version in offset_matrix.VERSIONS:
        major, minor, patch = map(int, version.split("."))
        modern = (major, minor, patch) >= (18, 4, 0)
        use_cpu = major == 16
        for family, cpu_name in offset_matrix.SAMPLES.items():
            cpu_id = cpu_ids[cpu_name] if cpu_name else "999"
            row = subprocess.run(
                [str(matrix_binary), version, cpu_id],
                check=True, capture_output=True, text=True, timeout=10,
            )
            values = [int(value) for value in row.stdout.split()]
            assert len(values) == 5
            legacy, code, reason, kind, ast = values
            if modern and (reason != code - 8 or kind != code - 4):
                mismatches.append((version, family))
            args = [str(int(modern)), *(str(value) for value in values), str(int(use_cpu))]
            subprocess.run([str(byte_binary), *args], check=True, timeout=10)
            if (version, family) in {
                ("16.0.0", "A15"), ("18.4.0", "A10"),
                ("18.6.2", "A15"), ("26.0.0", "A18")
            }:
                subprocess.run([str(byte_sanitized), *args], check=True, timeout=10)
            tested += 1
    expected_mismatches = {
        (version, "A10") for version in ("18.4.0", "18.4.1", "18.5.0", "18.5.1")
    }
    assert set(mismatches) == expected_mismatches, mismatches
    print(f"PASS: {tested} source-selected layouts ({count} assignments), "
          f"including {len(mismatches)} A10 clean rejections")

production = (root / "EagleSources/kexploit/TaskRop/thread.m").read_text()
assert "EagleGuardReceiptCandidate.h" not in production
assert "bool injectguardexc(uint64_t thread, uint64_t code)" in production
print("PASS: isolated EXC_GUARD fixtures and arm64e syntax; receipt not wired into active path")
