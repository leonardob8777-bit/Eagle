#!/usr/bin/env python3
"""Verify the current Eagle Dock loader against a self-contained contract.

The Swift fixture owns the expected request/response sequence. Catalog model
semantics are tested separately by verify_eagle_dock_catalog.py.
"""
from pathlib import Path
import subprocess
import tempfile
import textwrap

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
core = repo / app_source_path("EagleCore/DockGallery")
reference = repo / "scripts/fixtures/EagleDockCatalogLoaderContract.swift"
url_line = ('private let catalogURL = URL(string: '
            '"https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/'
            'main/catalogs/dock-v1.json?catalog=21")!')


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


loader = core / "EagleDockGalleryCatalogLoader.swift"
production = loader.read_text()
assert [line for line in production.splitlines() if line.startswith("import ")] == ["import Foundation"]
assert all(name not in production for name in ["laramgr", "EagleAccessManager", "LaraL10n", "SwiftUI", "UIKit", "FileManager", "DispatchQueue"])
assert "EagleBoundedDownloadedData.fetch(request, maximumBytes: 512 * 1024)" in production
assert "URLSession.shared.data(for: request)" not in production
assert url_line in production, "Catalog endpoint changed"
assert reference.is_file(), "Dock loader contract fixture is missing"
method = declaration(production, "func load(force: Bool = false)")
body = textwrap.dedent(method[method.index("{") + 1:-1]).strip()
expected = """var request = URLRequest(url: catalogURL)
request.timeoutInterval = 25
request.cachePolicy = force ? .reloadIgnoringLocalCacheData : .returnCacheDataElseLoad
let (data, response) = try await fetch(request)
try EagleDockGalleryCatalogResponse.validate(
    data: data,
    httpStatusCode: (response as? HTTPURLResponse)?.statusCode
)
return try EagleDockGalleryCatalog.decodeSupportedThemes(from: data)"""
assert body == expected, "Loader sequence differs from the Eagle contract"
flags = ["-swift-version", "5", "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors"]
print("PASS: Eagle endpoint/request/async validation order; Foundation-only injected loader", flush=True)
with tempfile.TemporaryDirectory(prefix="eagle-dock-catalog-loader-") as directory:
    work = Path(directory)
    binary = work / "verify"
    subprocess.run([
        "swiftc", *flags, "-parse-as-library",
        str(repo / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        *[str(core / name) for name in ["EagleDockGalleryTheme.swift", "EagleDockGalleryCatalog.swift", "EagleDockGalleryCatalogResponse.swift", "EagleDockGalleryCatalogLoader.swift"]],
        str(reference), str(repo / "scripts/verify_eagle_dock_catalog_loader.swift"), "-o", str(binary)
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
