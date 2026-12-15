#!/usr/bin/env python3
"""Verify the font repository extraction without making a network request."""
from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner
from feature_safety_deltas import font_view, font_store
from eagle_font_catalog_deltas import project_bounded_import_view, project_safe_cache_location

root = Path(__file__).resolve().parents[1]
reference = 'e0a867d'
historic_view_path = 'lara/views/tweaks/FontPicker.swift'
path = app_source_path('views/tweaks/FontPicker.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:{historic_view_path}'], cwd=root, text=True)
a = before.index('private let fontrepokey = "fontrepos"')
b = before.index('struct repofontrow: View {')
c = before.index('private func localfonturl(')
renames = {
    'fontrepostore': 'EagleFontRepositoryStore',
    'fontrepostate': 'EagleFontRepoState',
    'fontrepodata': 'EagleFontRepoData',
    'fontrepofont': 'EagleFontRepoAsset',
}


def rename(value):
    for old, new in renames.items():
        value = re.sub(r'\b' + old + r'\b', new, value)
    return value


expected_view = rename(before[:a] + before[b:c])
expected_view = expected_view.replace('localfonturl(repo: repo, font: font)',
                                      'EagleFontRepositoryStore.localFontURL(repo: repo, font: font)')
expected_view = expected_view.replace('localemojiurl(repo: repo, emoji: emoji)',
                                      'EagleFontRepositoryStore.localEmojiURL(repo: repo, emoji: emoji)')
expected_view = expected_view.replace('isdefaultrepo(repo.url)',
                                      'EagleFontRepositoryStore.isDefaultRepo(repo.url)')
expected_view = expected_view.replace('\\(defaultrepo)',
                                      '\\(EagleFontRepositoryStore.defaultRepoURL)').rstrip() + '\n'
previous_view = subprocess.check_output(['git', 'show', f'b229eae:{historic_view_path}'], cwd=root, text=True)
assert expected_view == previous_view, 'Repository extraction changed the screen or apply flow'
expected_current_view = previous_view.replace('EagleFontRepositoryStore.isDefaultRepo(repo.url)',
                                              'repostore.isDefaultRepo(repo.url)')
expected_current_view = expected_current_view.replace('EagleFontRepositoryStore.defaultRepoURL',
                                                      'repostore.defaultRepoURL')
assert project_bounded_import_view(font_view(expected_current_view)) == \
    project_previous_project_banner((root / path).read_text()), 'Repository screen changed outside settings binding'

service_path = root / app_source_path('EagleServices/Fonts/EagleFontRepositoryStore.swift')
service = service_path.read_text()
wrappers = '''final class EagleFontRepositoryStore: ObservableObject {
    static let defaultRepoURL = defaultrepo

    static func isDefaultRepo(_ url: String) -> Bool { isdefaultrepo(url) }

    static func localFontURL(repo: EagleFontRepoData, font: EagleFontRepoAsset) -> URL? {
        localfonturl(repo: repo, font: font)
    }

    static func localEmojiURL(repo: EagleFontRepoData, emoji: EagleFontRepoAsset) -> URL? {
        localemojiurl(repo: repo, emoji: emoji)
    }
'''
expected_service = rename(before[a:b] + before[c:])
assert expected_service.count('final class EagleFontRepositoryStore: ObservableObject {') == 1
expected_service = expected_service.replace('final class EagleFontRepositoryStore: ObservableObject {',
                                            wrappers, 1)
previous_service = subprocess.check_output(
    ['git', 'show', 'b229eae:lara/EagleServices/Fonts/EagleFontRepositoryStore.swift'],
    cwd=root, text=True,
)
assert previous_service == 'import Combine\nimport Foundation\n\n' + expected_service, \
    'Repository extraction changed preferences, decoding, cache or downloads'
cache_start = 'private func localfonturl('
store_start = 'final class EagleFontRepositoryStore: ObservableObject {'
projected_service = project_safe_cache_location(service, previous_service)
assert previous_service[previous_service.index(cache_start):previous_service.index(store_start)] == \
    projected_service[projected_service.index(cache_start):projected_service.index(store_start)], \
    'Cache path behavior changed outside the confined font and emoji paths'
download_start = '    func dlallfonts('
expected_downloads = previous_service[previous_service.index(download_start):]
expected_downloads = expected_downloads.replace(
    'let (tempurl, _) = try await URLSession.shared.download(from: remoteurl)',
    'let tempurl = try await transport.download(remoteurl)'
).replace(
    'let (repodata, _) = try await URLSession.shared.data(from: repourl)',
    'let repodata = try await transport.fetch(repourl)'
)
expected_downloads = font_store(expected_downloads)
actual_downloads = service[service.index(download_start):]
ensure_start = '    func ensurerepofontsdownloaded('
decode_start = '    private func fetchrepo('
# The source-URL provenance and publication gate are covered by the actor
# fixture. Preserve the independent bulk enumeration and decoder boundaries.
assert 'for font in repoData.fonts {\n            await dlfont(font, repo: repoData)' in actual_downloads
assert 'repoData.repositoryURL = repoURL' in actual_downloads
expected_fetch = expected_downloads[expected_downloads.index(decode_start):]
actual_fetch = actual_downloads[actual_downloads.index(decode_start):]
assert actual_fetch == expected_fetch.replace(
    '        return try JSONDecoder().decode(EagleFontRepoData.self, from: repodata)',
    '        var repo = try JSONDecoder().decode(EagleFontRepoData.self, from: repodata)\n'
    '        repo.repositoryURL = urlString\n        return repo',
), 'Repository decoding changed beyond source provenance'
# Download admission and stale-response handling intentionally changed. Keep
# the source boundary focused on their contracts; the controlled concurrency
# fixture exercises the actual order of competing requests.
assert service.count('transport.download(remoteurl)') == 2
assert service.count('try transport.validateFile(tempurl, remoteurl)') == 2
assert service.count('beginDownload(') == 3  # Two callers and the shared gate.
assert service.count('defer { endDownload(') == 2
assert '!activeDownloadPaths.contains(destination)' in service
assert 'activeDownloadPaths.insert(destination)' in service
assert 'activeDownloadPaths.remove(destination)' in service
assert 'guard generation == refreshGeneration else { continue }' in service
assert 'refreshGeneration &+= 1' in service
assert 'if let generation, generation != refreshGeneration { return }' in service
assert 'await dlfont(font, repo: repo)' in service
for helper in ('downloadFont', 'downloadEmoji'):
    body = service.split(f'private func {helper}(', 1)[1].split('\n    }', 1)[0]
    assert body.index('try transport.validateFile(tempurl, remoteurl)') < \
        body.index('try publishDownloadedFile(tempurl, localurl)')
    assert body.index('guard mayPublishDownload(epoch) else { return }') < \
        body.index('try publishDownloadedFile(tempurl, localurl)')
assert all(name not in service for name in ('laramgr', 'EagleAccessManager', 'DarkSword', 'RemoteCall', 'SwiftUI'))
print('PASS: repository screen, enumeration and decoding parity; guarded download contract', flush=True)

swift = r'''
import Foundation

@main struct Checks {
    static func main() throws {
        let domain = "eagle.font.repository.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = EagleFontRepositoryStore(defaults: defaults)
        precondition(store.defaultRepoURL == EagleFontRepositorySettings.bundledURL)
        precondition(store.isDefaultRepo(store.defaultRepoURL))
        precondition(!store.isDefaultRepo("https://example.com/fonts.json"))

        let legacy = #"{"repo_name":"My/Repo","repo_author":"A","fonts":[{"name":"Font","url":"https://example.com/a.ttf"}],"emoji":[{"name":"Emoji","url":"https://example.com/e.ttc"}]}"#
        let decoded = try JSONDecoder().decode(EagleFontRepoData.self, from: Data(legacy.utf8))
        precondition(decoded.name == "My/Repo" && decoded.fonts.count == 1 && decoded.emojis.count == 1)
        precondition(decoded.icon == nil && decoded.fonts[0].format == nil)
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let font = EagleFontRepositoryStore.localFontURL(repo: decoded, font: decoded.fonts[0])
        let emoji = EagleFontRepositoryStore.localEmojiURL(repo: decoded, emoji: decoded.emojis[0])
        precondition(font == docs.appendingPathComponent("FontRepos/My_Repo/a.ttf"))
        precondition(emoji == docs.appendingPathComponent("EmojiRepos/My_Repo/e.ttc"))

        let modern = #"{"repo_name":"Modern","repo_author":"B","fonts":[],"emojis":[{"name":"Emoji","url":"https://example.com/m.ttc","format":"ttc"}]}"#
        let other = try JSONDecoder().decode(EagleFontRepoData.self, from: Data(modern.utf8))
        precondition(other.emojis.count == 1 && other.emojis[0].format == "ttc")
        print("PASS: legacy/default catalog contract, cache locations and emoji decoding")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-font-repository-check-') as directory:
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
        str(service_path), str(test), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
