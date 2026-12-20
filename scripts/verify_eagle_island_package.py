#!/usr/bin/env python3
"""Full Island package extraction parity, real UIKit/ZIP/files and fake transport."""
from pathlib import Path
import hashlib
import io
import json
import platform
import struct
import subprocess
import tempfile
import uuid
import zipfile
import zlib
from eagle_project_paths import app_source_path
from eagle_simulator_fixture_device import shared_simulator
from verify_eagle_dock_apply_flow import declaration as declaration_from_source, replace_once

PUBLIC = "823ab22c60ac6289314577034085784b8fdc24a4"
PUBLIC_MEDIA = "lara/views/new/IslandLiveMedia.swift"
MEDIA = app_source_path("views/new/IslandLiveMedia.swift")
PACKAGE = app_source_path("EagleAdapters/IslandGallery/EagleIslandGalleryPackage.swift")
FD_BASE = "ac049e0a884357093e3ec53982c9ede1a2078c76"
MODEL = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryCatalog.swift")
ARCHIVE = app_source_path("EagleCore/Archives/EagleZIPArchive.swift")
HEADER = '''static func prepare(
        theme: EagleIslandGalleryTheme? = nil,
        fileManager: @escaping @Sendable () -> FileManager = { .default },
        fetch: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await EagleBoundedDownloadedData.fetch($0, maximumBytes: 32 * 1024)
        },
        downloadPackage: @escaping @Sendable (URLRequest, Int) async throws -> (URL, URLResponse) = {
            try await EagleBoundedDownloadedData.fetchFile($0, maximumBytes: $1)
        },
        log: @escaping @Sendable (String) -> Void
    ) async throws -> URL'''
PREFIX = '''import Foundation
import UIKit
import CryptoKit

/// Owns Island package preparation, verified frame caching and staged extraction.
/// Keeps the detached worker and forwards cancellation without changing native applying.
nonisolated enum EagleIslandGalleryPackage {
'''
BRIDGE = '''    static func prepare(theme: IslandLiveTheme? = nil) async throws -> URL {
        try await EagleIslandGalleryPackage.prepare(theme: theme, log: EagleAppDiagnostics.log)
    }'''


def original_block():
    repo = Path(__file__).resolve().parents[1]
    public = subprocess.check_output(["git", "show", f"{PUBLIC}:{PUBLIC_MEDIA}"], cwd=repo, text=True)
    return public[public.index("    static func prepare("):public.rindex("\n}")]


def inline_package(media):
    return replace_once(media, BRIDGE, original_block())


def injected_block():
    value = original_block()
    for old, new in (
        ("static func prepare(theme: IslandLiveTheme? = nil) async throws -> URL", HEADER),
        ("let fm = FileManager.default", "let fm = fileManager()"),
        ("URLSession.shared.data(for: request)", "fetch(request)"),
        ("URLSession.shared.download(for: request)", "downloadPackage(request, manifest.byteCount)"),
        ("manifestData = try Data(contentsOf: savedManifest)",
         "manifestData = try EagleIslandGalleryCatalogLoader.readCachedCatalog(\n                    at: savedManifest, maximumBytes: 32 * 1024\n                )"),
        ("ZipArchive(data: data)", "ZipArchive(data: data, log: log)"),
    ):
        value = replace_once(value, old, new)
    assert value.count("IslandLiveManifest") == 2
    return value.replace("IslandLiveManifest", "EagleIslandGalleryManifest")


def verify_texts(media, package):
    # This package check predates the catalog's typed source result. Project only
    # that facade return type back to its reviewed package-era spelling.
    package_era_media = replace_once(
        media,
        "async throws -> EagleIslandGalleryCatalogResult<IslandLiveTheme>",
        "async throws -> [IslandLiveTheme]",
    )
    assert hashlib.sha256(inline_package(package_era_media).encode()).hexdigest() == "d2cb9a8b5defb58465e8bb0e4d397f108a861ea2e7196a6db6612e39bc1ee680", "Unrelated media/catalog edit"
    recovery_call = '''            if let backup = try verifiedBackup(in: root, for: destination, manifest: manifest) {
                return EagleIslandLiveFrameReceipt(directory: backup,
                                                   frameSHA256: manifest.frameSHA256)
            }
'''
    assert package.count(recovery_call) == 1, "Backup recovery must follow the canonical cache check"
    recovery_start = package.index("    /// After a failed rollback")
    recovery = package[recovery_start:package.rindex("\n}")]
    assert hashlib.sha256(recovery.encode()).hexdigest() == (
        "e7d4395b932c85d94655be273e09f061181cded9653a4893000353b0c63a65b3"
    ), "Selective backup recovery changed outside its reviewed boundary"
    assert all(value not in recovery for value in ("removeItem", "Darwin.unlink", "renameatx_np", "moveItem"))
    package = package[:recovery_start].rstrip() + "\n}\n"
    package = package.replace(recovery_call, "", 1)
    # Keep the whole public package pipeline identical except for the
    # deliberately recoverable cache swap. Its failure paths run below.
    declaration = '''    enum CacheCommitError: Error {
        case recoveryFailed(backup: URL, original: Error, recovery: Error)
        case preservationLimitReached
        case cacheEnumerationLimitReached
        case occupiedPathChanged(preserved: URL)
    }

    private static let cacheCommitLock = NSLock()

'''
    try:
        start = package.index("            return try cacheCommitLock.withLock {")
        end_marker = "            }\n        }\n        return try await withTaskCancellationHandler"
        end = package.index(end_marker, start) + len("            }\n")
    except ValueError as error:
        raise AssertionError("Package publication boundary changed") from error
    swap = package[start:end]
    assert hashlib.sha256(swap.encode()).hexdigest() == (
        "0a28c86f5df4676ea53260c7c6ae5b9f11ff6005a8b95e0012cfb7413b525901"
    ), "Occupied cache preservation changed outside its reviewed boundary"
    for required in [
        "if validFrames(in: destination, manifest: manifest)",
        "Darwin.lstat($0, &occupant)",
        "Darwin.fstat(rootFD, &openedRoot)",
        "scanned <= 4096",
        "retained < 8",
        ".preserved-\\(themeID)-v\\(manifest.version)-",
        "backupStillMatches(previous)",
        "CacheCommitError.occupiedPathChanged(preserved: previous)",
        "try fm.moveItem(at: destination, to: previous)",
        "try fm.moveItem(at: staging, to: destination)",
        "try fm.moveItem(at: previous, to: destination)",
        "try manifestData.write(to: savedManifest, options: .atomic)",
        "CacheCommitError.recoveryFailed(",
    ]:
        assert required in swap, f"Cache recovery lost: {required}"
    assert "removeItem(at: backup)" not in swap
    baseline_swap = '''            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: staging, to: destination)
            try manifestData.write(to: savedManifest, options: .atomic)
            return EagleIslandLiveFrameReceipt(directory: destination,
                                               frameSHA256: manifest.frameSHA256)
'''
    package = package[:start] + baseline_swap + package[end:]
    # The production preparer now returns the manifest's verified frame
    # receipt to Apply. Normalize only that additional return value when
    # comparing the preexisting package/cache behavior to the public source.
    # The package now reads frames from a pinned directory FD. Freeze this
    # small reader and restore the prior body only for public-source parity.
    assert package.startswith("import Foundation\nimport UIKit\nimport CryptoKit\nimport Darwin\n")
    package = package.replace("import CryptoKit\nimport Darwin\n", "import CryptoKit\n", 1)
    reader_start = package.index("/// Read the exact bounded file")
    reader_end = package.index("nonisolated struct EagleIslandLiveFrameReceipt", reader_start)
    reader = package[reader_start:reader_end]
    assert hashlib.sha256(reader.encode()).hexdigest() == (
        "6c00421f2c094fdba50ab8784c7b153f22e87cc398c69d515ff4d8f6f379e1d3"
    ), "Island FD reader changed outside its reviewed boundary"
    package = package[:reader_start] + package[reader_end:]
    gate_start = package.index("/// Reject unexpected PNG dimensions")
    receipt_start = package.index("nonisolated struct EagleIslandLiveFrameReceipt", gate_start)
    gate = package[gate_start:receipt_start]
    assert hashlib.sha256(gate.encode()).hexdigest() == (
        "d86a5def5fffce1ec5e23506393f3f5428942c1445b388cfe88da6ff4e6bda4f"
    ), "Island PNG preflight changed outside its focused gate"
    package = package[:gate_start] + package[receipt_start:]
    receipt_start = package.index("nonisolated struct EagleIslandLiveFrameReceipt")
    receipt_end = package.index("/// Owns Island package preparation", receipt_start)
    canonical = package[:receipt_start] + package[receipt_end:]
    wrapper_start = canonical.index("    static func prepare(")
    verified_start = canonical.index("    static func prepareVerified(", wrapper_start)
    wrapper = canonical[wrapper_start:verified_start]
    assert "try await prepareVerified(" in wrapper and ").directory" in wrapper
    canonical = canonical[:wrapper_start] + canonical[verified_start:]
    canonical = canonical.replace("    static func prepareVerified(", "    static func prepare(", 1)
    canonical = canonical.replace(") async throws -> EagleIslandLiveFrameReceipt {",
                                  ") async throws -> URL {", 1)
    canonical = canonical.replace(
        "return EagleIslandLiveFrameReceipt(directory: destination,\n"
        "                                                   frameSHA256: manifest.frameSHA256)",
        "return destination", 1
    ).replace(
        "return EagleIslandLiveFrameReceipt(directory: destination,\n"
        "                                               frameSHA256: manifest.frameSHA256)",
        "return destination", 1
    )
    canonical = canonical.replace(
        "if validFrames(in: destination, manifest: manifest) {\n"
        "                return destination\n"
        "            }",
        "if validFrames(in: destination, manifest: manifest) { return destination }", 1
    )
    canonical = canonical.replace(declaration, "", 1)
    owned_frames = declaration_from_source(canonical, "    private static func validFrames(")
    assert hashlib.sha256(owned_frames.encode()).hexdigest() == (
        "f81dc105326c41cbb749087d3943624b0a489f736b63361d8241d99f802ae0d6"
    ), "Island frame validation changed outside the bounded FD read"
    base = subprocess.check_output(["git", "show", f"{FD_BASE}:{PACKAGE}"],
                                   cwd=Path(__file__).resolve().parents[1], text=True)
    previous_frames = declaration_from_source(base, "    private static func validFrames(")
    canonical = canonical.replace(owned_frames, previous_frames, 1)
    canonical = canonical.replace(
        "                  EagleIslandPNGHeader.isExpectedFrame(data),\n", "", 1
    )
    assert canonical == PREFIX + injected_block() + "\n}\n", "Package differs beyond intentional cache swap"


def verify_sources(repo):
    media, package = [(repo / p).read_text() for p in (MEDIA, PACKAGE)]
    verify_texts(media, package)
    cases = [
        (0, "theme: theme, log:", "theme: nil, log:"),
        (0, "log: EagleAppDiagnostics.log", "log: { _ in }"),
        (1, "Task.detached(priority: .userInitiated)", "Task(priority: .background)"),
        (1, "worker.cancel()", "// no cancellation"),
        (1, "request.timeoutInterval = 20", "request.timeoutInterval = 25"),
        (1, "request.timeoutInterval = 90", "request.timeoutInterval = 20"),
        (1, "data.count <= 32 * 1024", "data.count < 32 * 1024"),
        (1, "EagleBoundedDownloadedData.fetch($0, maximumBytes: 32 * 1024)", "URLSession.shared.data(for: $0)"),
        (1, "EagleBoundedDownloadedData.fetchFile($0, maximumBytes: $1)", "URLSession.shared.download(for: $0)"),
        (1, "downloadPackage(request, manifest.byteCount)", "downloadPackage(request, 34 * 1024 * 1024)"),
        (1, "EagleIslandGalleryCatalogLoader.readCachedCatalog", "Data(contentsOf: savedManifest)"),
        (1, "manifest.id == themeID", "true"),
        (1, "size == manifest.byteCount", "size != nil"),
        (1, "digest(data) == manifest.sha256", "true"),
        (1, "entries.count == 17", "entries.count > 0"),
        (1, "Set(entries.map(\\.path)) == expected", "true"),
        (1, "!$0.isDirectory", "true"),
        (1, "$0.uncompressedSize > 0", "$0.uncompressedSize >= 0"),
        (1, "guard validFrames(in: staging, manifest: manifest)", "guard true"),
        (1, "digest(data) == manifest.frameSHA256[index - 1]", "true"),
        (1, "image.width == 1200 && image.height == 500", "image.width > 0"),
        (1, "log: log)", "log: { _ in })"),
        (1, "defer { try? fm.removeItem(at: download) }", "// no cleanup"),
        (1, "defer { try? fm.removeItem(at: staging) }", "// no cleanup"),
        (1, "try manifestData.write(to: savedManifest, options: .atomic)", "// not saved"),
    ]
    for index, old, new in cases:
        values = [media, package]
        if index == 1 and old in (
            "digest(data) == manifest.frameSHA256[index - 1]",
            "image.width == 1200 && image.height == 500",
        ):
            assert values[index].count(old) == 2, "Frame guard was not mirrored in recovery"
            values[index] = values[index].replace(old, new, 1)
        elif index == 1 and values[index].count(old) > 1:
            verified = values[index].index("    static func prepareVerified(")
            values[index] = values[index][:verified] + replace_once(
                values[index][verified:], old, new
            )
        else:
            values[index] = replace_once(values[index], old, new)
        try:
            verify_texts(*values)
        except AssertionError:
            continue
        raise AssertionError(f"Accepted regression: {old}")
    print(f"PASS: full public worker/hash/frame bodies, default ports and diagnostic bridge; {len(cases)} rejected mutations", flush=True)


def png(width, height):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress((b"\0" + b"\x20\x80\xff\xff" * width) * height)) + chunk(b"IEND", b"")


def fixtures(root):
    from verify_eagle_island_catalog import theme
    good = png(1200, 500)
    variants = ["valid", "deflated", "missing", "extra", "path", "directory", "empty", "huge", "badpng", "dimensions", "framehash", "badzip"]
    for variant in variants:
        directory = root / variant; directory.mkdir()
        frames = [good] * 17
        if variant == "badpng": frames[8] = b"not a PNG"
        if variant == "dimensions": frames[8] = png(1199, 500)
        entries = [(f"frame{i+1:02d}.png", frame) for i, frame in enumerate(frames)]
        if variant == "missing": entries.pop()
        if variant == "extra": entries.append(("extra.png", good))
        if variant == "path": entries[0] = ("../frame01.png", good)
        if variant == "directory": entries[0] = ("frame01.png/", b"")
        if variant == "empty": entries[0] = ("frame01.png", b"")
        if variant == "huge": entries[0] = ("frame01.png", b"x" * (2 * 1024 * 1024 + 1))
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", compression=zipfile.ZIP_DEFLATED if variant in ("deflated", "huge") else zipfile.ZIP_STORED) as archive:
            for name, data in entries: archive.writestr(name, data)
        package = b"not a zip archive" if variant == "badzip" else buffer.getvalue()
        value = theme()
        value.update(byteCount=len(package), sha256=hashlib.sha256(package).hexdigest(),
                     frameSHA256=[hashlib.sha256(frame).hexdigest() for frame in frames])
        if variant == "framehash": value["frameSHA256"][8] = "b" * 64
        (directory / "theme.json").write_text(json.dumps(value))
        (directory / "manifest.json").write_text(json.dumps({k: v for k, v in value.items() if k not in ["title", "titleES", "accent", "previewURL", "posterURL"]}))
        (directory / "package.zip").write_bytes(package)
        cached = directory / "frames"; cached.mkdir()
        for index, frame in enumerate(frames): (cached / f"frame{index+1:02d}.png").write_bytes(frame)
    return variants


def main():
    repo = Path(__file__).resolve().parents[1]
    verify_sources(repo)
    runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "-j"], text=True))["runtimes"]
    runtime = next(r for r in runtimes if r["isAvailable"] and r["name"].startswith("iOS ") and platform.machine() in r["supportedArchitectures"])
    device_type = next(d["identifier"] for d in runtime["supportedDeviceTypes"] if d["productFamily"] == "iPhone")
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    with tempfile.TemporaryDirectory(prefix="eagle-island-package-") as directory:
        work = Path(directory)
        fixtures(work)
        source = work / "Reference.swift"
        source.write_text("import Foundation\nimport UIKit\nimport CryptoKit\nnonisolated enum PublicPackage {\n" + injected_block() + "\n}\n")
        binary = work / "verify"
        subprocess.run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
                        "-target", f"{platform.machine()}-apple-ios16.0-simulator", "-sdk", sdk,
                        str(repo / MODEL), str(repo / ARCHIVE),
                        str(repo / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
                        str(repo / app_source_path("EagleCore/IslandGallery/EagleIslandGalleryLoadFlow.swift")),
                        str(repo / app_source_path("EagleAdapters/IslandGallery/EagleIslandGalleryCatalogLoader.swift")),
                        str(repo / PACKAGE), str(source),
                        str(repo / "scripts/verify_eagle_island_package.swift"), "-o", str(binary)], check=True, timeout=55)
        print("PASS: actual owned/public package pipeline compiles with UIKit, CryptoKit and owned ZIP implementation", flush=True)
        device = shared_simulator(runtime["identifier"])
        owned_device = device is None
        try:
            if owned_device:
                device = str(uuid.UUID(subprocess.check_output(["xcrun", "simctl", "create", f"Eagle-Island-Package-QA-{uuid.uuid4().hex[:8]}", device_type, runtime["identifier"]], text=True, timeout=30).strip())).upper()
                print(f"Temporary iOS {runtime['version']} Simulator: {device}", flush=True)
                subprocess.run(["xcrun", "simctl", "boot", device], check=True, timeout=45)
                for attempt in range(3):
                    try:
                        subprocess.run(["xcrun", "simctl", "bootstatus", device, "-b"], check=True, timeout=55)
                        break
                    except subprocess.TimeoutExpired:
                        if attempt == 2: raise
            else:
                print(f"Shared iOS {runtime['version']} Simulator: {device}", flush=True)
            subprocess.run(["xcrun", "simctl", "spawn", device, str(binary), str(work)], check=True, timeout=55)
        finally:
            if owned_device and device:
                subprocess.run(["xcrun", "simctl", "shutdown", device], check=False, capture_output=True, timeout=30)
                subprocess.run(["xcrun", "simctl", "delete", device], check=True, timeout=30)
                print(f"Removed temporary simulator: {device}", flush=True)


if __name__ == "__main__":
    main()
