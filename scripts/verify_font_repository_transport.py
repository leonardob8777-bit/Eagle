#!/usr/bin/env python3
"""Check font catalog/download forwarding with a recording transport and no network."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner
from feature_safety_deltas import font_view
from eagle_font_catalog_deltas import project_bounded_import_view

root = Path(__file__).resolve().parents[1]
historic_view_path = 'lara/views/tweaks/FontPicker.swift'
view_path = app_source_path('views/tweaks/FontPicker.swift')
assert project_previous_project_banner((root / view_path).read_text()) == project_bounded_import_view(font_view(subprocess.check_output(
    ['git', 'show', f'6ff7296:{historic_view_path}'], cwd=root, text=True
))), 'Font screen or apply flow changed'
store = (root / app_source_path('EagleServices/Fonts/EagleFontRepositoryStore.swift')).read_text()
transport = (root / app_source_path('EagleAdapters/Fonts/EagleFontRepositoryTransport.swift')).read_text()
assert 'URLSession.shared' not in store
assert 'URLSession.shared.data(from: url)' not in transport
assert 'URLSession.shared.download(from: url)' not in transport
assert 'EagleBoundedDownloadedData.fetch(' in transport
assert 'maximumBytes: maximumCatalogBytes' in transport
assert 'EagleBoundedDownloadedData.fetchFile(' in transport
assert 'maximumBytes: maximumFontBytes' in transport
assert store.count('transport.download(remoteurl)') == 2
assert store.count('transport.fetch(repourl)') == 1

swift = r'''
import Foundation

actor Recorder {
    private let catalog: Data
    private var fetched: [String] = []
    private var downloaded: [String] = []

    init(catalog: Data) { self.catalog = catalog }
    func fetch(_ url: URL) -> Data {
        fetched.append(url.absoluteString)
        return catalog
    }
    func download(_ url: URL) throws -> URL {
        downloaded.append(url.absoluteString)
        throw URLError(.cannotConnectToHost)
    }
    func snapshot() -> ([String], [String]) { (fetched, downloaded) }
}

@main struct Checks {
    @MainActor static func main() async throws {
        let domain = "eagle.font.transport.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let catalogURL = "https://example.test/catalog.json"
        let settings = EagleFontRepositorySettings(preferencesKey: "catalogs", defaultURL: catalogURL)
        let emptyCatalog = #"{"repo_name":"Empty","repo_author":"Test","fonts":[],"emojis":[]}"#
        let recorder = Recorder(catalog: Data(emptyCatalog.utf8))
        let transport = EagleFontRepositoryTransport(
            catalogData: { url in await recorder.fetch(url) },
            downloadedFile: { url in try await recorder.download(url) }
        )
        let store = EagleFontRepositoryStore(settings: settings, defaults: defaults, transport: transport)
        await store.refreshrepos()
        precondition(store.repos.count == 1)
        precondition(store.repos[0].data?.name == "Empty" && store.repos[0].error == nil)

        let nonce = UUID().uuidString
        let assetCatalog = """
        {"repo_name":"\(nonce)","repo_author":"Test",
         "fonts":[{"name":"Font","url":"https://example.test/\(nonce).ttf"}],
         "emojis":[{"name":"Emoji","url":"https://example.test/\(nonce).ttc"}]}
        """
        let repo = try JSONDecoder().decode(EagleFontRepoData.self, from: Data(assetCatalog.utf8))
        await store.dlfont(repo.fonts[0], repo: repo)
        await store.dlemoji(repo.emojis[0], repo: repo)
        let calls = await recorder.snapshot()
        precondition(calls.0 == [catalogURL])
        precondition(calls.1 == ["https://example.test/\(nonce).ttf", "https://example.test/\(nonce).ttc"])
        print("PASS: injected catalog fetch, font and emoji downloads forward exact URLs without network or disk writes")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-font-transport-check-') as directory:
    folder = Path(directory)
    test = folder / 'Checks.swift'
    test.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleCore/Fonts/EagleFontRepositorySettings.swift')),
        str(root / app_source_path('EagleCore/Networking/EagleBoundedDownloadedData.swift')),
        str(root / app_source_path('EagleAdapters/Fonts/EagleFontRepositoryTransport.swift')),
        str(root / app_source_path('EagleAdapters/Fonts/EagleBundledFontCatalog.swift')),
        str(root / app_source_path('EagleServices/Fonts/EagleFontRepositoryStore.swift')),
        str(test), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
