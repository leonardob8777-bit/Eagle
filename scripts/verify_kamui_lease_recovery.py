#!/usr/bin/env python3
"""Exercise the production KAMUI cache-lease recovery on temporary folders."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
bridge = (repo / app_source_path("EagleCore/PosterBoard/EagleKamuiBridge.m")).read_text()
app = (repo / app_source_path("EagleApp.swift")).read_text()
method = bridge.split("+ (BOOL)recoverInterruptedLeaseWithError:(NSError **)error {", 1)[1].split(
    "+ (NSDictionary<NSString *,id> *)diagnosticSnapshot", 1
)[0]
assert "EKRestoreCaches(caches, backup, error)" in method
assert "container_query" not in method and "sandbox_extension" not in method
assert "EagleKamuiBridge.recoverInterruptedLease()" in app
assert "EagleKamuiLeaseRecovery.h" in bridge
assert "if (!EKLeaseIsPosterBoardContainer(target.fileSystemRepresentation))" in bridge
assert "if (saved.length && !EKLeaseIsPosterBoardContainer(saved.fileSystemRepresentation))" in bridge

header_dir = repo / app_source_path("EagleCore/PosterBoard")
fixture = repo / "scripts/verify_kamui_lease_recovery.c"
sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
subprocess.run([
    "xcrun", "--sdk", "iphoneos", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
    "-target", "arm64e-apple-ios16.0", "-isysroot", sdk, "-I", str(header_dir),
    "-fsyntax-only", str(fixture),
], check=True, timeout=30)

with tempfile.TemporaryDirectory(prefix="eagle-kamui-recovery-") as directory:
    for variant, flags in (("normal", []), ("sanitized", ["-fsanitize=address,undefined"])):
        case_root = Path(directory) / variant
        case_root.mkdir()
        binary = Path(directory) / ("fixture-" + variant)
        subprocess.run([
            "xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
            *flags, "-I", str(header_dir), str(fixture), "-o", str(binary),
        ], check=True, timeout=30)
        subprocess.run([str(binary), str(case_root)], check=True, timeout=15)

print("PASS: KAMUI startup recovery is group-local, token-free and conflict-preserving")
