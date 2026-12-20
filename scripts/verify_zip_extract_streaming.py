#!/usr/bin/env python3
"""Exercise the real ZIP reader with a 128 MiB deflated entry and failed CRC."""
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")
TENDIES = ROOT / app_source_path("EagleCore/Wallpapers/EagleTendiesPackage.swift")


def main() -> None:
    assert "try archive.extract(entry, to: output, parentFD: parent)" in TENDIES.read_text()
    with tempfile.TemporaryDirectory(prefix="eagle-zip-extract-") as directory:
        work = Path(directory)
        large = work / "large.zip"
        with zipfile.ZipFile(large, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            with archive.open("large.bin", "w") as stream:
                block = bytes(1024 * 1024)
                for _ in range(128):
                    stream.write(block)
        with zipfile.ZipFile(work / "stored.zip", "w", compression=zipfile.ZIP_STORED) as archive:
            archive.writestr("hello.txt", b"hello")
        broken = bytearray(large.read_bytes())
        assert struct.unpack_from("<I", broken)[0] == 0x04034B50
        name_length, extra_length = struct.unpack_from("<HH", broken, 26)
        data_offset = 30 + name_length + extra_length
        with zipfile.ZipFile(large) as archive:
            compressed_size = archive.getinfo("large.bin").compress_size
        broken[data_offset + compressed_size // 2] ^= 0x01
        (work / "broken.zip").write_bytes(broken)

        executable = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(CORE), str(ROOT / "scripts/verify_zip_extract_streaming.swift"),
            "-o", str(executable),
        ], check=True, timeout=60)
        result = subprocess.run([str(executable), str(work)], check=True,
                                text=True, capture_output=True, timeout=120)
        print(result.stdout, end="")
        match = re.search(r"AFTER_EXTRACT_RSS_BYTES (\d+)", result.stdout)
        assert match, "The fixture did not report extraction memory"
        assert int(match.group(1)) < 96 * 1024 * 1024, "Expanded data was retained in memory"


if __name__ == "__main__":
    main()
