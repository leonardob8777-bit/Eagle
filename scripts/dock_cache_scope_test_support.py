"""Project only the intentional Dock cache safety delta for legacy parity gates."""
from verify_eagle_core_module_build import declaration


def once(source, old, new=""):
    assert source.count(old) == 1, "Expected exactly one cache-scope safety change: " + old[:70]
    return source.replace(old, new, 1)


def project_support(source):
    return once(source, "hasSafeCacheIdentifier && ")


def project_cache_directory(source):
    source = once(source, '''        guard theme.hasSafeCacheIdentifier else { throw URLError(.badURL) }
        let root = try Self.cacheRoot(fileManager: fileManager())''', '''        let root = try fileManager().url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("EagleGallery/Dock", isDirectory: true)''')
    source = once(source, '''        let destination = root.appendingPathComponent("\\(theme.id)-v\\(theme.version)", isDirectory: true)
        guard EagleDockGalleryCachePath.isDirectChild(destination, of: root) else { throw URLError(.badURL) }
        return destination''', '''        return root.appendingPathComponent("\\(theme.id)-v\\(theme.version)", isDirectory: true)''')
    return once(source, "\n" + declaration(source, "    static func cacheRoot(") + "\n")


def project_staging(source):
    source = once(source, "        cacheRoot: URL,\n")
    source = once(source, '''        guard EagleDockGalleryCachePath.isSafeIdentifier(themeID),
              EagleDockGalleryCachePath.isDirectChild(destination, of: cacheRoot) else {
            throw URLError(.badURL)
        }
''')
    return once(source, '''        guard EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot),
              staging.standardizedFileURL.path != destination.standardizedFileURL.path else { throw URLError(.badURL) }
''')


def project_commit(source):
    source = once(source, "        cacheRoot: URL,\n")
    source = once(source, '''        let resolvedRoot = cacheRoot.resolvingSymlinksInPath().path
        guard EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot),
              EagleDockGalleryCachePath.isDirectChild(destination, of: cacheRoot),
              staging.standardizedFileURL.path != destination.standardizedFileURL.path else { throw URLError(.badURL) }
''')
    source = once(source, '''            guard cacheRoot.resolvingSymlinksInPath().path == resolvedRoot,
                  EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot),
                  EagleDockGalleryCachePath.isDirectChild(destination, of: cacheRoot) else { throw URLError(.badURL) }
''')
    return once(source, '''            if cacheRoot.resolvingSymlinksInPath().path == resolvedRoot,
               EagleDockGalleryCachePath.isDirectChild(staging, of: cacheRoot) {
                try? fileManager.removeItem(at: staging)
            }''', "            try? fileManager.removeItem(at: staging)")


def project_preparer(source):
    source = once(source, "        let cacheRoot = try EagleDockGalleryCacheDirectory.cacheRoot(fileManager: fm)\n")
    source = once(source, "            fileManager: fm,\n            cacheRoot: cacheRoot", "            fileManager: fm")
    return once(source, "fileManager: fm, cacheRoot: cacheRoot) {", "fileManager: fm) {")
