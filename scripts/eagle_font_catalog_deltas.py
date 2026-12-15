"""Counted source boundaries for the authorized, bundled font catalog."""


def once(source, old, new):
    assert source.count(old) == 1, "Font catalog boundary changed: " + old[:100]
    return source.replace(old, new, 1)


PREPARATION_MESSAGE = 'EagleNotifications.shared.result(false, title: EagleLocalization.text(en: "Fonts", es: "Fuentes"), message: EagleLocalization.text(en: "This upstream font needs iOS preparation before it can replace a system font. Your current font was kept.", es: "Esta fuente original necesita preparación para iOS antes de reemplazar una fuente del sistema. Se conservó tu fuente actual."))'


def project_bounded_import_view(source):
    """Account for security-scoped picker access and bounded row previews."""
    source = once(source, '    func importfont(_ url: URL) {\n        do {',
                  '    func importfont(_ url: URL) {\n'
                  '        let hasAccess = url.startAccessingSecurityScopedResource()\n'
                  '        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }\n'
                  '        do {')
    return once(source, 'if let data = try? Data(contentsOf: fileurl) as CFData,',
                'if let data = try? EagleFontRepositoryTransport.readBoundedData(\n'
                '        at: fileurl, maximumBytes: EagleFontRepositoryTransport.maximumFontBytes\n'
                '    ) as CFData,')


def project_catalog_view(source):
    old = '                    Text("Make a repo by forking the [template repo](https://github.com/rooootdev/larafonts/) on GitHub and adding your custom fonts there.")'
    source = once(source, old, '''                    if let guideURL = Bundle.main.url(forResource: "EagleFontRepositoryGuide", withExtension: "txt") {
                        ShareLink(item: guideURL) {
                            Text(EagleLocalization.text(en: "Font repository guide", es: "Guía de repositorios de fuentes"))
                        }
                    }''')
    for condition, asset in (("iddownloaded", "font"), ("isdownloaded", "emoji")):
        action = '            if ' + condition + ', let localurl {\n'
        guard = ('                guard !repostore.requiresIOSPreparation(' + asset + ') else {\n'
                 '                    ' + PREPARATION_MESSAGE + '\n'
                 '                    return\n                }\n')
        source = once(source, action, action + guard)
        old_validation = ('                guard EagleFontRepositoryTransport.isFont(at: localurl) else {\n'
                          '                    Task { await repostore.dl' + asset + '(' + asset + ', repo: repo) }')
        new_validation = ('                guard repostore.isValidFont(at: localurl, for: ' + asset + ') else {\n'
                          '                    Task { await repostore.dl' + asset + '(' + asset + ', repo: repo) }')
        source = once(source, old_validation, new_validation)
    preview = '''                Text(font.name)
                    .font(iddownloaded && localurl != nil
                        ? viewfontfile(path: localurl!.path, size: 17)
                        : .system(size: 17))'''
    return once(source, preview, preview + '''
                if repostore.requiresIOSPreparation(font) {
                    Text(EagleLocalization.text(en: "Requires iOS preparation", es: "Requiere preparación para iOS"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }''')


def project_catalog_downloads(source):
    source = once(source, '''            if FileManager.default.fileExists(atPath: localurl.path) {
                continue
            }''', '            if isValidFont(at: localurl, for: font) { continue }')
    cached = '        if EagleFontRepositoryTransport.isFont(at: localurl) { return }'
    assert source.count(cached) == 2
    for asset in ("font", "emoji"):
        source = source.replace(cached, '        if isValidFont(at: localurl, for: ' + asset + ') { return }', 1)
    old = '            try EagleFontRepositoryTransport.validateFont(at: tempurl)'
    assert source.count(old) == 2
    return source.replace(old, '            try transport.validateFile(tempurl, remoteurl)')


def project_catalog_store(source):
    source = once(source, '    let format: String?\n}', '''    let format: String?
    let requiresIOSPreparation: Bool?

    enum CodingKeys: String, CodingKey {
        case name, url, format
        case requiresIOSPreparation = "requires_ios_preparation"
    }
}''')
    anchor = '    func isDefaultRepo(_ url: String) -> Bool { settings.isDefault(url) }\n'
    source = once(source, anchor, anchor + '''
    func requiresIOSPreparation(_ asset: EagleFontRepoAsset) -> Bool {
        guard let source = URL(string: asset.url) else { return true }
        return asset.requiresIOSPreparation == true || transport.requiresIOSPreparation(source)
    }

    func isValidFont(at file: URL, for asset: EagleFontRepoAsset) -> Bool {
        guard let source = URL(string: asset.url) else { return false }
        return (try? transport.validateFile(file, source)) != nil
    }
''')
    return project_catalog_downloads(source)


SAFE_CACHE_LOCATION = '''private func localfonturl(repo: EagleFontRepoData, font: EagleFontRepoAsset) -> URL? {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    return EagleFontCacheLocation.destination(
        repo: repo, assetURL: font.url, folder: "FontRepos", documents: docs
    )
}

private func localemojiurl(repo: EagleFontRepoData, emoji: EagleFontRepoAsset) -> URL? {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    return EagleFontCacheLocation.destination(
        repo: repo, assetURL: emoji.url, folder: "EmojiRepos", documents: docs
    )
}

enum EagleFontCacheLocation {
    static func destination(
        repo: EagleFontRepoData, assetURL: String, folder: String, documents: URL
    ) -> URL? {
        guard let remoteURL = URL(string: assetURL) else { return nil }
        let filename = remoteURL.lastPathComponent
        let repositoryName = sanitizefilename(repo.name)
        guard !filename.isEmpty, filename != ".", filename != "..",
              !filename.contains("/"), !filename.contains("\\\\"),
              filename.rangeOfCharacter(from: .controlCharacters) == nil,
              !repositoryName.isEmpty, repositoryName != ".", repositoryName != ".." else {
            return nil
        }
        let root = documents.appendingPathComponent(folder, isDirectory: true)
        let repoDir = root.appendingPathComponent(repositoryName, isDirectory: true)
        let destination = repoDir.appendingPathComponent(filename)
        guard repoDir.standardizedFileURL.deletingLastPathComponent() == root.standardizedFileURL,
              destination.standardizedFileURL.deletingLastPathComponent() == repoDir.standardizedFileURL else {
            return nil
        }
        return destination
    }
}

'''


def project_safe_cache_location(current, projected):
    """Pin both confined cache routes, then compare untouched model/Store code."""
    start = 'private func localfonturl('
    end = 'private func sanitizefilename('
    assert current.count(start) == projected.count(start) == 1
    assert current.count(end) == projected.count(end) == 1
    actual = current[current.index(start):current.index(end)]
    assert actual == SAFE_CACHE_LOCATION, 'Font and emoji cache path guard changed'
    original = projected[projected.index(start):projected.index(end)]
    return current.replace(actual, original, 1)


def assert_catalog_store_boundary(current, projected):
    """Keep catalog/model/cache policy exact around the async stability changes."""
    current = once(current, 'import Darwin\n', '')
    publisher_start = 'nonisolated enum EagleFontCachePublisher {'
    model_start = 'struct EagleFontRepoState: Identifiable {'
    assert current.count(publisher_start) == current.count(model_start) == 1
    current = current[:current.index(publisher_start)] + current[current.index(model_start):]
    current = project_safe_cache_location(current, projected)
    # The Store stamps its own source URL after decoding. A catalog cannot
    # supply this provenance through JSON; compare the remaining model exactly.
    current = once(current,
        '\t\t// Set by the Store after fetching; never accepted from catalog JSON.\n'
        '\t\tvar repositoryURL: String?\n', '')
    current = once(current, '\t\trepositoryURL = nil\n', '')
    current = once(current,
        '    private let publishDownloadedFile: (URL, URL, (URL) throws -> Void) throws -> Void\n', '')
    property_anchor = '    private var pendingdownload: Set<String> = []\n'
    decode_anchor = '    private func fetchrepo('
    assert current.count(property_anchor) == projected.count(property_anchor) == 1
    assert current[:current.index(property_anchor) + len(property_anchor)] == \
        projected[:projected.index(property_anchor) + len(property_anchor)], \
        'Font catalog model, cache paths or validation policy changed'
    assert current.count(decode_anchor) == projected.count(decode_anchor) == 1
    expected_decode = projected[projected.index(decode_anchor):]
    actual_decode = current[current.index(decode_anchor):]
    actual_decode = once(actual_decode,
        '        var repo = try JSONDecoder().decode(EagleFontRepoData.self, from: repodata)\n'
        '        repo.repositoryURL = urlString\n        return repo',
        '        return try JSONDecoder().decode(EagleFontRepoData.self, from: repodata)')
    assert actual_decode == expected_decode, \
        'Font repository decoder or fetch changed'
    assert 'guard generation == refreshGeneration else { continue }' in current
    assert 'activeDownloadPaths.insert(destination)' in current
    assert 'downloadURLCounts[url, default: 0] += 1' in current
