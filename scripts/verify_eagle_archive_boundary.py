#!/usr/bin/env python3
"""Prove this extraction preserves the public ZIP algorithms and Lara-free Core."""
from pathlib import Path
from manager_name_test_support import require_no_manager_dependency
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_log_history import (
    HISTORY_PATH, DELIVERY_PATH, BINDING_PATH, verify_manager_sources,
)

repo = Path(__file__).resolve().parents[1]
core = repo / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")
adapter = repo / app_source_path("classes/zipmgr.swift")
verify_manager_sources(repo)
baseline = subprocess.check_output(
    ["git", "show", "823ab22c60ac6289314577034085784b8fdc24a4:lara/classes/zipmgr.swift"],
    cwd=repo, text=True,
)
marker = "nonisolated private let crcTable:"
body = core.read_text().split(marker, 1)[1]
# Reverse ONLY the logging and optional import-count gate. Every other
# implementation line must remain byte-for-byte equal to the public baseline.
for bounded, original in (
    ('''    public init(
        data: Data, log: @escaping @Sendable (String) -> Void,
        maximumEntries: Int? = nil
    ) throws {''',
     "    public init(data: Data, log: @escaping @Sendable (String) -> Void) throws {"),
    ("        try scanEntries(maximumEntries: maximumEntries)", "        try scanEntries()"),
    ("    private func scanEntries(maximumEntries: Int?) throws {", "    private func scanEntries() throws {"),
    ('''        if let maximumEntries {
            guard maximumEntries >= 0, totalEntries <= UInt64(maximumEntries) else {
                throw ZipError.corruptArchive("ZIP entry count exceeds the import limit")
            }
        }

''', ""),
):
    assert body.count(bounded) == 1, "Optional ZIP import gate changed unexpectedly"
    body = body.replace(bounded, original, 1)
# A source read failure is now propagated before creating a ZIP entry.
for safe, public in (
    ("private func crc32OfFile(at url: URL) throws -> (crc: UInt32, data: Data) {",
     "private func crc32OfFile(at url: URL) -> (crc: UInt32, data: Data) {"),
    ("    let data = try Data(contentsOf: url)\n    return (data.zipCRC32, data)",
     "    let data = (try? Data(contentsOf: url)) ?? Data()\n    return (data.zipCRC32, data)"),
    ("let (crc, data) = try crc32OfFile(at: fileURL)",
     "let (crc, data) = crc32OfFile(at: fileURL)"),
):
    assert body.count(safe) == 1, "ZIP source-read failure gate changed unexpectedly"
    body = body.replace(safe, public, 1)
body = body.replace("    private let log: @Sendable (String) -> Void\n", "")
body = body.replace("    public init(data: Data, log: @escaping @Sendable (String) -> Void) throws {",
                    "    public init(data: Data) throws {")
body = body.replace("        self.log = log\n", "")
body = body.replace("log(error)", "zipLog(error)")
body = body.replace("compressionMethod: UInt16 = 0, log: @Sendable (String) -> Void) throws {",
                    "compressionMethod: UInt16 = 0) throws {")
assert body == baseline.split(marker, 1)[1], "Archive algorithm changed beyond logging and failed-read propagation"
imports = [line for line in core.read_text().splitlines() if line.startswith("import ")]
assert imports == ["import Foundation", "import zlib"]
require_no_manager_dependency(core.read_text())
print("PASS: archive algorithms match public 1.0.5 after reversing sink injection and failed-read propagation", flush=True)

flags = ["-swift-version", "5", "-default-isolation", "MainActor",
         "-strict-concurrency=complete", "-warnings-as-errors"]
# No stub, adapter, bridging header, UI or app target is included in this check.
subprocess.run(["swiftc", *flags, "-typecheck", str(core)], check=True)
print("PASS: exact complete production Core compiles without Lara", flush=True)
with tempfile.TemporaryDirectory(prefix="eagle-archive-boundary-") as directory:
    binary = Path(directory) / "verify"
    subprocess.run([
        "swiftc", *flags, "-parse-as-library", str(core), str(adapter),
        str(repo / HISTORY_PATH), str(repo / DELIVERY_PATH), str(repo / BINDING_PATH),
        str(repo / "scripts/verify_eagle_archive_boundary.swift"), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
