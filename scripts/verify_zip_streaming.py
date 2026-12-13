#!/usr/bin/env python3
"""Verify bounded ZIP writing and standard ZIP_STORED interoperability."""
from pathlib import Path
import re
import subprocess
import tempfile
import unicodedata
import zipfile

from eagle_project_paths import app_source_path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")

with tempfile.TemporaryDirectory(prefix="eagle-zip-streaming-") as folder:
    work = Path(folder)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(CORE), str(ROOT / "scripts/verify_zip_streaming.swift"),
        "-o", str(binary),
    ], check=True, timeout=60)
    run = subprocess.run([str(binary), str(work)], check=True, text=True,
                         capture_output=True, timeout=120)
    print(run.stdout, end="")
    match = re.search(r"PEAK_RSS_BYTES (\d+)", run.stdout)
    assert match, "Writer did not report peak resident memory"
    assert int(match.group(1)) < 100 * 1024 * 1024, "Writer retained too much source data"

    with zipfile.ZipFile(work / "streamed.zip") as archive:
        names = archive.namelist()
        assert {unicodedata.normalize("NFC", name) for name in names} == {"big.bin", "café.txt"}
        assert all(item.compress_type == zipfile.ZIP_STORED for item in archive.infolist())
        accented = next(name for name in names if name != "big.bin")
        assert archive.read(accented) == "café payload".encode()
        with archive.open("big.bin") as stream:
            size = 0
            while data := stream.read(1024 * 1024):
                assert not any(data)
                size += len(data)
            assert size == 128 * 1024 * 1024
    print("PASS: Python zipfile reads complete 128 MiB stored payload and UTF-8 name")
