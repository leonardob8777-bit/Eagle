#!/usr/bin/env python3
"""Build and run the isolated single file-owner prototype; never link it to Eagle."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SINK = ROOT / "scripts/fixtures/EagleDiagnosticSingleSinkCandidate.swift"
CHECK = ROOT / "scripts/verify_diagnostic_single_sink_candidate.swift"


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-single-sink-") as temporary:
        binary = Path(temporary) / "sink-check"
        concurrency = ["-swift-version", "5", "-default-isolation", "MainActor",
                       "-strict-concurrency=complete", "-warnings-as-errors"]
        subprocess.run(["xcrun", "swiftc", *concurrency, str(SINK), str(CHECK),
                        "-o", str(binary)], check=True, timeout=60)
        subprocess.run([str(binary), temporary], check=True, timeout=60)
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
        ).strip()
        subprocess.run(["xcrun", "--sdk", "iphoneos", "swiftc", *concurrency,
                        "-target", "arm64e-apple-ios16.0", "-sdk", sdk,
                        "-parse-as-library", "-typecheck", str(SINK)],
                       check=True, timeout=60)
    print("PASS: lab sink typed for iPhoneOS arm64e; not linked into Eagle")


if __name__ == "__main__":
    main()
