#!/usr/bin/env python3
"""Verify Island transport and optional cache with temporary files and injected transport."""
from pathlib import Path
import hashlib
import json
import subprocess
import tempfile
from eagle_project_paths import app_source_path
from verify_eagle_dock_apply_flow import declaration, replace_once

PUBLIC = "823ab22c60ac6289314577034085784b8fdc24a4"
PUBLIC_MEDIA = "lara/views/new/IslandLiveMedia.swift"
MEDIA = app_source_path("views/new/IslandLiveMedia.swift")
LOADER = app_source_path("EagleAdapters/IslandGallery/EagleIslandGalleryCatalogLoader.swift")
MODEL = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryCatalog.swift")
MARKER = "static func loadCatalog("
BRIDGE = '''static func loadCatalog(force: Bool = false) async throws -> EagleIslandGalleryCatalogResult<IslandLiveTheme> {
        try await EagleIslandGalleryCatalogLoader.loadCatalog(force: force)
    }'''
LOAD_CONTRACT = '''static func loadCatalog(
        force: Bool = false,
        fileManager: FileManager = .default,
        fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await EagleBoundedDownloadedData.fetch($0, maximumBytes: 2 * 1024 * 1024)
        }
    ) async throws -> EagleIslandGalleryCatalogResult<EagleIslandGalleryTheme> {
        let fm = fileManager
        let saved: URL?
        do {
            let root = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("EagleGallery/Island", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            saved = root.appendingPathComponent("island-gallery-v1.json")
        } catch {
            // A cache failure must not prevent a valid network catalog from loading.
            saved = nil
        }
        var request = URLRequest(url: URL(string: "https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/catalogs/island-gallery-v1.json")!)
        request.timeoutInterval = 25
        request.cachePolicy = force ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
        do {
            let (data, response) = try await fetch(request)
            guard let response = response as? HTTPURLResponse,
                  response.statusCode == 200, data.count <= 2 * 1024 * 1024 else { throw URLError(.badServerResponse) }
            let catalog = try JSONDecoder().decode(EagleIslandGalleryCatalog.self, from: data)
            guard catalog.isSupported else { throw URLError(.cannotParseResponse) }
            if let saved {
                // The validated response remains usable if persistence fails.
                try? data.write(to: saved, options: .atomic)
            }
            return EagleIslandGalleryCatalogResult(themes: catalog.themes, source: .network)
        } catch {
            if Task.isCancelled { throw error }
            guard let saved else { throw error }
            let data = try readCachedCatalog(at: saved, maximumBytes: 2 * 1024 * 1024)
            guard data.count <= 2 * 1024 * 1024 else { throw URLError(.cannotParseResponse) }
            let catalog = try JSONDecoder().decode(EagleIslandGalleryCatalog.self, from: data)
            guard catalog.isSupported else { throw URLError(.cannotParseResponse) }
            return EagleIslandGalleryCatalogResult(themes: catalog.themes, source: .cache)
        }
    }'''
PREFIX = '''import Darwin
import Foundation

/// Owns Island catalog transport, validation and disk fallback outside the media facade.
/// Default ports retain the public cache location and shared network session.
nonisolated enum EagleIslandGalleryCatalogLoader {
    '''


def original():
    repo = Path(__file__).resolve().parents[1]
    public = subprocess.check_output(["git", "show", f"{PUBLIC}:{PUBLIC_MEDIA}"], cwd=repo, text=True)
    return declaration(public, MARKER)


def inline_catalog_loader(media):
    from verify_eagle_island_package import inline_package
    media = inline_package(media)
    return replace_once(media, BRIDGE, original())


def verify_texts(media, loader):
    assert hashlib.sha256(inline_catalog_loader(media).encode()).hexdigest() == "7687fe79e838d8a5515dfc041594fc704517d00cab6b38cc76eef36637e1d9ee", "Unrelated media/package change"
    reader = declaration(loader, "static func readCachedCatalog(")
    assert loader == PREFIX + LOAD_CONTRACT + "\n\n    " + reader + "\n}\n", \
        "Loader differs from the reviewed network, optional-cache or bounded fallback contract"


def verify_sources(repo):
    media, loader = [(repo / p).read_text() for p in (MEDIA, LOADER)]
    verify_texts(media, loader)
    cases = [
        (0, "loadCatalog(force: force)", "loadCatalog(force: false)"),
        (0, "import UIKit", "import UIKit\n// unrelated"),
        (1, "fileManager: FileManager = .default", "fileManager: FileManager = FileManager()"),
        (1, "EagleBoundedDownloadedData.fetch", "URLSession.shared.data"),
        (1, "create: true", "create: false"),
        (1, '"EagleGallery/Island"', '"EagleGallery/Dock"'),
        (1, 'root.appendingPathComponent("island-gallery-v1.json")', 'root.appendingPathComponent("new.json")'),
        (1, "request.timeoutInterval = 25", "request.timeoutInterval = 90"),
        (1, ".useProtocolCachePolicy", ".returnCacheDataElseLoad"),
        (1, "force ? .reloadIgnoringLocalCacheData", "!force ? .reloadIgnoringLocalCacheData"),
        (1, "response.statusCode == 200", "response.statusCode < 400"),
        (1, "data.count <= 2 * 1024 * 1024 else { throw URLError(.badServerResponse)", "data.count < 2 * 1024 * 1024 else { throw URLError(.badServerResponse)"),
        (1, "try? data.write(to: saved, options: .atomic)", "try data.write(to: saved, options: .atomic)"),
        (1, "saved = nil", "throw error"),
        (1, "guard let saved else { throw error }", "throw error"),
        (1, "if Task.isCancelled { throw error }", "// cancelled tasks still read disk"),
        (1, "source: .cache", "source: .network"),
        (1, "let data = try readCachedCatalog(at: saved, maximumBytes: 2 * 1024 * 1024)",
         "throw error\n            let data = try readCachedCatalog(at: saved, maximumBytes: 2 * 1024 * 1024)"),
        (1, "guard data.count <= 2 * 1024 * 1024", "guard data.count <= 3 * 1024 * 1024"),
        (1, "import Foundation", "import Foundation\nimport UIKit"),
    ]
    for index, before, after in cases:
        values = [media, loader]; values[index] = replace_once(values[index], before, after)
        try:
            verify_texts(*values)
        except AssertionError:
            continue
        raise AssertionError(f"Accepted regression: {before}")
    print(f"PASS: reviewed network/cache contract and exact default ports/bridge; {len(cases)} rejected mutations", flush=True)


def main():
    repo = Path(__file__).resolve().parents[1]
    verify_sources(repo)
    fixture = (repo / "scripts/verify_eagle_island_catalog_loader.swift").read_text()
    from verify_eagle_island_catalog import theme
    with tempfile.TemporaryDirectory(prefix="eagle-island-catalog-loader-") as directory:
        work = Path(directory)
        for label, identifier in (("a", "singularity-live"), ("b", "blue-flame")):
            (work / f"{label}.json").write_text(json.dumps({"schemaVersion": 1, "themes": [theme(identifier)]}))
        source = work / "Checks.swift"; binary = work / "verify"
        source.write_text(fixture)
        subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
                        str(repo / MODEL),
                        str(repo / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
                        str(repo / app_source_path("EagleCore/IslandGallery/EagleIslandGalleryLoadFlow.swift")),
                        str(repo / LOADER), str(source), "-o", str(binary)], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=55)


if __name__ == "__main__":
    main()
