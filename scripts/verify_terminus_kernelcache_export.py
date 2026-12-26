#!/usr/bin/env python3
"""Verify exact cache selection and safe user-triggered export without KRW."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Darwin
import Foundation

let manager = FileManager.default
let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? manager.removeItem(at: root) }
let caches = root.appendingPathComponent("Caches")
let kernelcaches = caches.appendingPathComponent("Kernelcaches")
let exports = root.appendingPathComponent("Exports")
try manager.createDirectory(at: kernelcaches, withIntermediateDirectories: true)
try manager.createDirectory(at: exports, withIntermediateDirectories: true)
let profile = EagleTerminusProfile.iPhone12_8_24B156
let cache = kernelcaches.appendingPathComponent("kernelcache.iphone12,8-24B156.im4p")
let bytes = Data(repeating: 0x5a, count: 1 << 20)
try bytes.write(to: cache)

precondition(EagleTerminusKernelcacheExport.hasCachedImage(
    for: profile, cachesDirectory: caches))
precondition(!EagleTerminusKernelcacheExport.hasCachedImage(
    for: .iPhone12_8_24A446, cachesDirectory: caches))
let copy = try EagleTerminusKernelcacheExport.makeShareCopy(
    for: profile, cachesDirectory: caches, exportDirectory: exports)
precondition(copy.lastPathComponent == cache.lastPathComponent)
precondition(copy.deletingLastPathComponent().lastPathComponent.hasPrefix("EagleTerminusExport-"))
let copied = try Data(contentsOf: copy)
precondition(copied == bytes)

try manager.removeItem(at: cache)
try manager.createSymbolicLink(at: cache, withDestinationURL: copy)
precondition(!EagleTerminusKernelcacheExport.hasCachedImage(
    for: profile, cachesDirectory: caches))
do {
    _ = try EagleTerminusKernelcacheExport.makeShareCopy(
        for: profile, cachesDirectory: caches, exportDirectory: exports)
    preconditionFailure("symlink must not export")
} catch {}
try manager.removeItem(at: cache)

try Data(repeating: 0x11, count: 1024).write(to: cache)
precondition(!EagleTerminusKernelcacheExport.hasCachedImage(
    for: profile, cachesDirectory: caches))
try manager.removeItem(at: cache)

let descriptor = cache.path.withCString {
    Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, 0o600)
}
precondition(descriptor >= 0)
precondition(ftruncate(descriptor, 512 * 1024 * 1024 + 1) == 0)
Darwin.close(descriptor)
precondition(!EagleTerminusKernelcacheExport.hasCachedImage(
    for: profile, cachesDirectory: caches))
print("PASS: exact profile, regular file, size limits and stable share copy")
'''


def main() -> None:
    repo = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="eagle-terminus-cache-export-") as directory:
        source = Path(directory) / "main.swift"
        binary = Path(directory) / "check"
        source.write_text(FIXTURE)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5",
            "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors",
            str(repo / app_source_path("EagleCore/Access/EagleAccessRoute.swift")),
            str(repo / app_source_path("EagleCore/Access/EagleTerminusProfile.swift")),
            str(repo / app_source_path("EagleAdapters/Access/EagleTerminusKernelcacheExport.swift")),
            str(source), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
