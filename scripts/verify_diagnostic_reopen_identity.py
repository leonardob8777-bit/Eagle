#!/usr/bin/env python3
"""Run the actual Eagle logger through capture/stop and an inode replacement."""

from pathlib import Path
import os
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
LOGGER = ROOT / "EagleSources/EagleServices/Diagnostics/EagleDiagnosticLogger.swift"
FILES = ROOT / "EagleSources/EagleAdapters/Diagnostics/EagleLogFiles.swift"
FIXTURE = ROOT / "scripts/verify_diagnostic_reopen_identity.swift"
NATIVE = ROOT / "scripts/fixtures/DiagnosticNativeLateOpen.c"
NATIVE_HEADERS = ROOT / "EagleSources/EagleServices/Diagnostics"
SINK = NATIVE_HEADERS / "EagleDiagnosticSink.c"
SINK_HEADER = NATIVE_HEADERS / "EagleDiagnosticSink.h"


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-diagnostic-reopen-") as temp:
        binary = Path(temp) / "reopen-check"
        sink_object = Path(temp) / "sink.o"
        subprocess.run([
            "xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
            "-c", str(SINK), "-o", str(sink_object),
        ], cwd=ROOT, check=True, timeout=30)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-parse-as-library", "-import-objc-header", str(SINK_HEADER),
            str(FILES), str(LOGGER), str(FIXTURE), str(sink_object),
            "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=90)
        # The production sink has one process owner. Exercise each pathname
        # lifecycle in a fresh process, preserving every identity assertion.
        for mode in ("normal", "rotated", "replaced", "recovered"):
            subprocess.run([str(binary), temp, mode], cwd=ROOT,
                           check=True, timeout=20)
        native_binary = Path(temp) / "native-late-open"
        subprocess.run([
            "xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
            "-I", str(NATIVE_HEADERS), str(NATIVE), "-o", str(native_binary),
        ], cwd=ROOT, check=True, timeout=30)
        native_dir = Path(temp) / "native"
        native_dir.mkdir()
        current = native_dir / "eagle.log"
        old = native_dir / "old.log"
        current.write_text("original\n")
        os.replace(current, old)
        current.write_text("replacement\n")
        subprocess.run([str(native_binary), str(current), str(old)],
                       cwd=ROOT, check=True, timeout=10)
        assert old.read_text() == "original\n"
        assert current.read_text() == "replacement\nnative-late-open\n"


if __name__ == "__main__":
    main()
