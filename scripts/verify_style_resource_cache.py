#!/usr/bin/env python3
"""Verify lazy Styles cache migration on scratch files without network access."""
from pathlib import Path
import subprocess
import tempfile
import time
import uuid

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    previous = subprocess.check_output([
        "git", "show", "c13546b:EagleSources/views/styles/CompleteStylesView.swift",
    ], cwd=root, text=True)
    reference = """import Foundation
import CryptoKit
enum CompleteStyleEngineError: Error { case cacheWriteFailed }
@MainActor final class ReferenceCache {
    let directory: URL
    let fm = FileManager.default
    init(directory: URL) throws {
        self.directory = directory
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    func paths(_ url: URL) -> (data: URL, digest: URL) { cachePaths(for: url) }
    func read(_ url: URL) -> Data? {
        let paths = cachePaths(for: url)
        return verifiedCachedData(dataURL: paths.data, digestURL: paths.digest)
    }
    func save(_ data: Data, for url: URL) throws {
        let paths = cachePaths(for: url)
        try store(data, dataURL: paths.data, digestURL: paths.digest)
    }
"""
    cache = declaration(previous, "private final class CompleteStyleResourceCache")
    for marker in (
        "    private func cachePaths(", "    private func verifiedCachedData(",
        "    private func store(", "    private func digest(",
    ):
        reference += declaration(cache, marker) + "\n"
    reference += "}\n"
    adapter = root / app_source_path("EagleAdapters/Styles/EagleStyleResourceCache.swift")
    assert "URLSession" not in adapter.read_text(), "Disk cache acquired live transport"
    downloader = declaration((root / app_source_path("views/styles/CompleteStylesView.swift")).read_text(),
                             "private final class CompleteStyleResourceCache")
    resource = declaration(downloader, "    func resource(")
    assert "remove(url)" not in resource, "Refresh discards a verified cache entry before download succeeds"
    with tempfile.TemporaryDirectory(prefix="eagle-style-cache-fixture-") as directory:
        work = Path(directory)
        frozen = work / "Reference.swift"
        frozen.write_text(reference)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(adapter), str(root / "scripts/verify_style_resource_cache.swift"),
            str(frozen), "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary), "all", str(work / "cases")], check=True, timeout=60)
        suite = "eagle.style-resource-cache.fixture.process." + uuid.uuid4().hex
        process_root = work / "process"
        try:
            for stage in ("import", "remove-clear", "reload"):
                subprocess.run([str(binary), stage, str(process_root), suite], check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", str(process_root), suite], check=True, timeout=30)
        dropped_suite = "eagle.style-resource-cache.fixture.process." + uuid.uuid4().hex
        dropped_root = work / "process-dropped-defaults"
        try:
            for stage in ("clear-drop", "reload-drop"):
                subprocess.run([str(binary), stage, str(dropped_root), dropped_suite],
                               check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", str(dropped_root), dropped_suite],
                           check=True, timeout=30)
        removed_suite = "eagle.style-resource-cache.fixture.process." + uuid.uuid4().hex
        removed_root = work / "process-removed-dropped-defaults"
        try:
            for stage in ("remove-drop", "reload-removed"):
                subprocess.run([str(binary), stage, str(removed_root), removed_suite],
                               check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", str(removed_root), removed_suite],
                           check=True, timeout=30)
        lock_suite = "eagle.style-resource-cache.fixture.process." + uuid.uuid4().hex
        lock_root = work / "process-item-lock"
        try:
            subprocess.run([str(binary), "lock-seed", str(lock_root), lock_suite],
                           check=True, timeout=30)
            holder = subprocess.Popen([str(binary), "hold-item-lock", str(lock_root), lock_suite],
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                deadline = time.monotonic() + 8
                while not (lock_root / "lock-ready").exists():
                    assert holder.poll() is None, "item lock holder exited before ready"
                    assert time.monotonic() < deadline, "item lock holder did not become ready"
                    time.sleep(0.01)
                subprocess.run([str(binary), "remove-while-locked", str(lock_root), lock_suite],
                               check=True, timeout=30)
            finally:
                (lock_root / "lock-release").touch()
                output, errors = holder.communicate(timeout=15)
                assert holder.returncode == 0, (holder.returncode, output, errors)
                print(output, end="")
            subprocess.run([str(binary), "remove-after-lock", str(lock_root), lock_suite],
                           check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", str(lock_root), lock_suite],
                           check=True, timeout=30)


if __name__ == "__main__":
    main()
