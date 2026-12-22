#!/usr/bin/env python3
"""Exercise the production migration codec, corruption gates and streamed payloads."""
from pathlib import Path
import copy
import json
import os
import re
import shutil
import struct
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    ROOT / "EagleSources/EagleCore/Archives/EagleZIPArchive.swift",
    ROOT / "EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift",
    ROOT / "EagleSources/EagleCore/Migration/EagleMigrationArchive.swift",
    ROOT / "scripts/verify_eagle_migration_archive.swift",
]

with tempfile.TemporaryDirectory(prefix="eagle-migration-archive-") as temporary:
    folder = Path(temporary)
    binary = folder / "check"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library", "-O",
        *map(str, SOURCES), "-o", str(binary),
    ], cwd=ROOT, check=True, timeout=120)
    size = 1024 * 1024 * 1024 + 123 if os.environ.get("EAGLE_MIGRATION_LARGE_TEST") == "1" else 64 * 1024 * 1024 + 123
    run = subprocess.run([str(binary), str(folder), str(size)], text=True,
                         capture_output=True, check=True, timeout=240)
    print(run.stdout, end="")
    rss = int(re.search(r"PEAK_RSS_BYTES (\d+)", run.stdout).group(1))
    assert rss < 190 * 1024 * 1024, f"Migration retained too much payload in memory: {rss}"
    if size > 1024 * 1024 * 1024:
        print("PASS: migration roundtrip exceeds 1 GiB while retaining bounded resident memory")
        raise SystemExit(0)
    package = folder / "Transfer.eaglemigration"

    def rejects(path, label):
        destination = folder / ("Rejected-" + label)
        result = subprocess.run([str(binary), "extract", str(path), str(destination)],
                                text=True, capture_output=True, timeout=60)
        assert result.returncode == 23 and "REJECTED:" in result.stdout, (label, result)
        assert not destination.exists(), f"{label} published a partial destination"

    # Malformed manifest cases retain our exact STORED envelope, so these
    # exercise manifest policy rather than an unrelated ZIP-header rejection.
    unpacked = folder / "Unpacked"
    with zipfile.ZipFile(package) as archive:
        archive.extractall(unpacked)
        original_manifest = json.loads(archive.read("Manifest.json"))
        payload = next(entry for entry in archive.infolist() if entry.filename.endswith(".bin"))
        damaged = folder / "crc.eaglemigration"
        shutil.copyfile(package, damaged)
        with damaged.open("r+b") as stream:
            stream.seek(payload.header_offset + 26)
            name_len, extra_len = struct.unpack("<HH", stream.read(4))
            stream.seek(payload.header_offset + 30 + name_len + extra_len)
            byte = stream.read(1)
            stream.seek(-1, 1)
            stream.write(bytes([byte[0] ^ 1]))
        rejects(damaged, "crc")

    def manifest_case(label, mutate):
        manifest = copy.deepcopy(original_manifest)
        mutate(manifest)
        (unpacked / "Manifest.json").write_text(json.dumps(manifest))
        path = folder / (label + ".eaglemigration")
        subprocess.run([str(binary), "repack", str(unpacked), str(path)], check=True, timeout=60)
        rejects(path, label)
        path.unlink()

    manifest_case("traversal", lambda m: m["files"][0].update(path="Documents/../outside"))
    manifest_case("absolute", lambda m: m["files"][0].update(path="/outside"))
    manifest_case("invalid-home", lambda m: m.update(sourceHome="/"))
    manifest_case("wrong-hash", lambda m: m["files"][0].update(sha256="0" * 64))
    manifest_case("duplicate", lambda m: m["files"].append(copy.deepcopy(m["files"][0])))
    manifest_case("limit", lambda m: m["files"][0].update(size=3 * 1024**3 + 1))
    def collision(m):
        base = next(f for f in m["files"] if f["path"].startswith("Documents/"))
        m["files"].append({"path": base["path"].upper().replace("DOCUMENTS/", "Documents/"),
                           "size": 0, "sha256": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "chunks": []})
    manifest_case("case-collision", collision)
    (unpacked / "Manifest.json").write_text(json.dumps(original_manifest))
    (unpacked / "unexpected").write_bytes(b"extra")
    extra = folder / "extra.eaglemigration"
    subprocess.run([str(binary), "repack", str(unpacked), str(extra)], check=True, timeout=60)
    rejects(extra, "extra")
    truncated = folder / "truncated.eaglemigration"
    shutil.copyfile(package, truncated)
    with truncated.open("r+b") as stream:
        stream.truncate(package.stat().st_size - 5)
    rejects(truncated, "truncated")
    # A hostile central Unix type must be rejected before extraction.
    symlink = folder / "symlink-attribute.eaglemigration"
    shutil.copyfile(package, symlink)
    with symlink.open("r+b") as stream:
        stream.seek(-22 + 16, 2)
        central = struct.unpack("<I", stream.read(4))[0]
        stream.seek(central + 38)
        stream.write(struct.pack("<I", 0xA1FF0000))
    rejects(symlink, "symlink-attribute")
    # Change an already copied source at the final inventory seam. This
    # deterministic filesystem event exercises the real publication guard.
    source = SOURCES[2].read_text()
    marker = "        guard try inventory(snapshot) == before else { throw Failure.sourceChanged }"
    assert source.count(marker) == 2
    source = source.replace(marker, '''        try Data("changed after copy".utf8).write(
            to: snapshot.appendingPathComponent("Documents/.DO-NOT-DELETE-eagle/.original")
        )
''' + marker, 1)
    injected = folder / "ChangedSource.swift"
    injected.write_text(source)
    changed_binary = folder / "changed-check"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library", "-O",
        str(SOURCES[0]), str(SOURCES[1]), str(injected), str(SOURCES[3]), "-o", str(changed_binary),
    ], check=True, timeout=120)
    changed_package = folder / "changed-source.eaglemigration"
    changed = subprocess.run([
        str(changed_binary), "write", str(folder / "Snapshot"), str(changed_package)
    ], capture_output=True, text=True, timeout=60)
    assert changed.returncode == 23 and "REJECTED:" in changed.stdout, changed
    assert not changed_package.exists(), "An unstable source was published"
    print("PASS: corrupt bytes, traversal, absolute paths, metadata, duplicate/case paths, extra entries, limits and symlink attributes rejected before publication")
    print("PASS: source changed after copy is rejected without publishing an archive")
