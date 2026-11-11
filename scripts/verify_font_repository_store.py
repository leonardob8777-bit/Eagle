#!/usr/bin/env python3
"""Verify the font repository extraction without making a network request."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
reference = 'e0a867d'
path = 'lara/views/tweaks/FontPicker.swift'
before = subprocess.check_output(['git', 'show', f'{reference}:{path}'], cwd=root, text=True)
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
assert expected_view == (root / path).read_text(), 'Font screen, repository actions or apply flow changed'

service_path = root / 'lara/EagleServices/Fonts/EagleFontRepositoryStore.swift'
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
assert service == 'import Combine\nimport Foundation\n\n' + expected_service, \
    'Repository preferences, decoding, cache or download behavior changed'
assert all(name not in service for name in ('laramgr', 'DarkSword', 'RemoteCall', 'SwiftUI'))
print('PASS: repository screen and service match the reference outside relocation and naming', flush=True)

swift = r'''
import Foundation

@main struct Checks {
    static func main() throws {
        precondition(EagleFontRepositoryStore.defaultRepoURL ==
            "https://raw.githubusercontent.com/rooootdev/larafonts/main/fonts.json")
        precondition(EagleFontRepositoryStore.isDefaultRepo(EagleFontRepositoryStore.defaultRepoURL))
        precondition(!EagleFontRepositoryStore.isDefaultRepo("https://example.com/fonts.json"))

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
        str(service_path), str(test), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
