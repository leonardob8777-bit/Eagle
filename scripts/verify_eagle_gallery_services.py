#!/usr/bin/env python3
"""Check the bounded shared-Store move and run its real composition in isolation."""
from pathlib import Path
import argparse
import hashlib
import platform
import re
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path


SERVICES_PATH = app_source_path("config/EagleGalleryServices.swift")
VIEW_PATH = app_source_path("views/new/DockGalleryView.swift")
STORE_PATH = app_source_path("EagleAdapters/DockGallery/EagleDockGalleryStore.swift")
STORE_SHA = "00c8dd2da2ec0d79d37f6e9ff515094f67ff5d104b499ac9803555736e324f13"
VIEW_BINDING = "    @StateObject private var remoteGallery = EagleGalleryServices.dock"
OLD_VIEW_BINDING = "    @StateObject private var remoteGallery = RemoteDockGalleryStore.shared"
FACTORY = '''    static let dock = EagleDockGalleryStore(
        catalogLoader: EagleDockGalleryCatalogLoader(fetch: { try await EagleSavedDockCatalog.fetch($0) }),
        catalogFailureMessage: {
            EagleLocalization.text(
                en: "The online collection could not be loaded.",
                es: "No se pudo cargar la colección en línea."
            )
        },
        diagnostics: { EagleAppDiagnostics.log }
    )'''
# The collection of the last time opens the gallery while the server answers. Same loader, same checks.
SAVED_CATALOG = '''

    /// The gallery opens with the collection of the last time, and this brings the one the server has now.
    static func refreshDock() async {
        await dock.load()
        if EagleSavedDockCatalog.isFromLastTime { await dock.load(force: true) }
    }
}

/// The answer of the server, kept in the phone. It goes through the same checks as one that has just arrived.
@MainActor
enum EagleSavedDockCatalog {
    private(set) static var isFromLastTime = false
    private static let limit = 512 * 1024
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("EagleGallery/dock-v1.json")

    static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let file = file, limit = limit
        if request.cachePolicy == .returnCacheDataElseLoad, let file, let url = request.url,
           let saved = await Task.detached(priority: .userInitiated, operation: { read(file, limit: limit) }).value,
           let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
            isFromLastTime = true
            return (saved, response)
        }
        let (data, response) = try await EagleBoundedDownloadedData.fetch(request, maximumBytes: limit)
        if (response as? HTTPURLResponse)?.statusCode == 200 {
            isFromLastTime = false
            if let file {
                await Task.detached(priority: .utility) {
                    try? FileManager.default.createDirectory(
                        at: file.deletingLastPathComponent(), withIntermediateDirectories: true
                    )
                    try? data.write(to: file, options: .atomic)
                }.value
            }
        }
        return (data, response)
    }

    nonisolated private static func read(_ file: URL, limit: Int) -> Data? {
        guard let data = try? Data(contentsOf: file), data.count <= limit,
              let themes = try? EagleDockGalleryCatalog.decodeSupportedThemes(from: data), !themes.isEmpty
        else { return nil }
        return data
    }
}
'''
EXPECTED_SERVICES = '''import Foundation

/// App-owned composition. The screen observes this one lazily created Store.
@MainActor
enum EagleGalleryServices {
''' + FACTORY + SAVED_CATALOG
FIXTURE_ACCESSORS = '''
// Fixture-only typed reads: appended after the complete unchanged Store source.
extension EagleDockGalleryStore {
    func fixtureFailureMessage() -> String { catalogFailureMessage() }
    func fixtureDiagnosticSink() -> (@Sendable (String) -> Void) { diagnostics() }
}
'''


def verify_texts(view, services, store):
    assert services == EXPECTED_SERVICES, "Shared construction, defaults or lazy callbacks changed"
    assert view.count(VIEW_BINDING) == 1, "Screen must observe exactly the same shared Store"
    assert not re.search(r"\b(?:RemoteDockGalleryStore|EagleDockGalleryStore)\b", view), \
        "Screen regained Store ownership, alias or construction"
    for use in (
        "await remoteGallery.load()",
        "await remoteGallery.load(force: true)",
        "remoteGallery.themes",
        "remoteGallery.downloadingID",
        "prepare: { try await remoteGallery.prepare($0) }",
    ):
        assert use in view, "Screen lost its shared Store use: " + use
    assert hashlib.sha256(store.encode()).hexdigest() == STORE_SHA, "Store implementation changed"


def verify_sources(repo):
    sources = [(repo / path).read_text() for path in (VIEW_PATH, SERVICES_PATH, STORE_PATH)]
    verify_texts(*sources)
    return sources[1]


def negative_cases(repo):
    view, services, store = [(repo / path).read_text() for path in (VIEW_PATH, SERVICES_PATH, STORE_PATH)]
    mutations = (
        (view.replace("@StateObject private var remoteGallery", "@ObservedObject private var remoteGallery"), services, store),
        (view.replace("EagleGalleryServices.dock", "EagleGalleryServices.other"), services, store),
        (view + "\nprivate let extra = EagleDockGalleryStore()\n", services, store),
        (view.replace("remoteGallery.prepare($0)", "remoteGallery.load()"), services, store),
        (view, services.replace("static let dock", "static var dock"), store),
        (view, services.replace("EagleLocalization.text", "LaraL10n.text"), store),
        (view, services.replace("EagleAppDiagnostics.log", "CurrentArchiveDiagnostics.log"), store),
        (view, services.replace("EagleDockGalleryStore(", "EagleDockGalleryStore(catalogLoader: replacement,"), store),
        (view, services.replace("@MainActor\n", ""), store),
        (view, services, store.replace("var loading = false", "var loading = true")),
    )
    for mutation in mutations:
        try:
            verify_texts(*mutation)
        except AssertionError:
            continue
        raise AssertionError("A composition regression was accepted")
    return len(mutations)


def main():
    from dock_store_test_sources import store_sources
    from verify_eagle_dock_store_pipeline import run, select_runtime
    from verify_eagle_log_history import BINDING_PATH, DELIVERY_PATH, HISTORY_PATH, verify_manager_sources

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime-version", default="26.5")
    parser.add_argument("--source-only", action="store_true")
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[1]
    verify_sources(repo)
    verify_manager_sources(repo)
    print(f"PASS: screen composition moves, unchanged Store/defaults and {negative_cases(repo)} rejected regressions", flush=True)
    if args.source_only:
        return
    architecture = platform.machine()
    assert architecture in ("arm64", "x86_64")
    sdk = run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"]).stdout.strip()
    core_sources, adapter_sources = store_sources(repo, localized=True)
    sources = core_sources + adapter_sources + [
        repo / path for path in (SERVICES_PATH, BINDING_PATH, DELIVERY_PATH, HISTORY_PATH)
    ]
    assert len(sources) == len(set(sources)), "Compile each production source once"
    with tempfile.TemporaryDirectory(prefix="eagle-gallery-services-") as directory:
        work = Path(directory).resolve()
        binary = work / "verify-gallery-services"
        fixture_store = work / "ExactStoreWithReadOnlyAccessors.swift"
        fixture_store.write_text((repo / STORE_PATH).read_text() + FIXTURE_ACCESSORS)
        sources = [fixture_store if path == repo / STORE_PATH else path for path in sources]
        assert sources.count(fixture_store) == 1
        run([
            "xcrun", "--sdk", "iphonesimulator", "swiftc", "-swift-version", "5",
            "-default-isolation", "MainActor", "-strict-concurrency=complete",
            "-warnings-as-errors", "-parse-as-library",
            "-target", f"{architecture}-apple-ios16.0-simulator", "-sdk", sdk,
            *map(str, sources), str(repo / "scripts/verify_eagle_gallery_services.swift"),
            "-o", str(binary),
        ])
        print("PASS: unchanged Store body with fixture-only typed reads, real services/localization/delivery; no screen/manager/native engine", flush=True)
        runtime, device_type = select_runtime(args.runtime_version, architecture)
        device = None
        try:
            created = run(["xcrun", "simctl", "create", f"Eagle-Gallery-Services-QA-{uuid.uuid4().hex[:8]}",
                           device_type, runtime["identifier"]]).stdout.strip()
            device = str(uuid.UUID(created)).upper()
            print(f"Temporary iOS {runtime['version']} Simulator: {device}", flush=True)
            run(["xcrun", "simctl", "boot", device])
            # This fixture runs a headless CLI binary. BackBoard can remain
            # pending after simctl spawn is usable; the real binary's exit and
            # assertions below are still the pass/fail gate.
            try:
                subprocess.run(["xcrun", "simctl", "bootstatus", device, "-b"],
                               check=True, timeout=30, capture_output=True, text=True)
            except subprocess.TimeoutExpired:
                print("Simulator boot status still pending after 30s; "
                      "attempting headless fixture with simctl spawn", flush=True)
            result = run(["xcrun", "simctl", "spawn", device, str(binary)])
            print(result.stdout.strip(), flush=True)
        finally:
            if device is not None:
                try:
                    subprocess.run(["xcrun", "simctl", "shutdown", device], check=False,
                                   timeout=55, capture_output=True, text=True)
                finally:
                    run(["xcrun", "simctl", "delete", device])
                    print(f"Removed temporary Simulator: {device}", flush=True)


if __name__ == "__main__":
    main()
