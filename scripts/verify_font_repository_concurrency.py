#!/usr/bin/env python3
"""Exercise stale catalog responses and duplicate font/emoji requests offline."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
swift = r'''
import Foundation

actor ControlledCatalog {
    private var urls: [URL] = []
    private var waiting: [CheckedContinuation<Data, Never>] = []

    func fetch(_ url: URL) async -> Data {
        await withCheckedContinuation { continuation in
            urls.append(url)
            waiting.append(continuation)
        }
    }

    func count() -> Int { waiting.count }
    func requestedURL(_ index: Int) -> URL { urls[index] }
    func finish(_ index: Int, with data: Data) { waiting[index].resume(returning: data) }
}

actor ControlledDownloads {
    private var urls: [URL] = []
    private var waiting: [CheckedContinuation<URL, Error>] = []

    func download(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            urls.append(url)
            waiting.append(continuation)
        }
    }

    func count() -> Int { waiting.count }
    func requestedURL(_ index: Int) -> URL { urls[index] }
    func fail(_ index: Int) { waiting[index].resume(throwing: URLError(.cannotConnectToHost)) }
    func finish(_ index: Int, with file: URL) { waiting[index].resume(returning: file) }
}

func waitForCatalog(_ catalog: ControlledCatalog, _ count: Int) async throws {
    for _ in 0..<1_000 {
        if await catalog.count() >= count { return }
        try await Task.sleep(nanoseconds: 1_000_000)
    }
    preconditionFailure("Catalog request never started")
}

func waitForDownloads(_ downloads: ControlledDownloads, _ count: Int) async throws {
    for _ in 0..<1_000 {
        if await downloads.count() >= count { return }
        try await Task.sleep(nanoseconds: 1_000_000)
    }
    preconditionFailure("Download request never started")
}

@main struct Checks {
    @MainActor static func main() async throws {
        let domain = "eagle.font.concurrency.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let catalog = ControlledCatalog()
        let downloads = ControlledDownloads()
        let settings = EagleFontRepositorySettings(
            preferencesKey: "catalogs", defaultURL: "https://example.test/catalog.json"
        )
        let transport = EagleFontRepositoryTransport(
            catalogData: { url in await catalog.fetch(url) },
            downloadedFile: { url in try await downloads.download(url) },
            validateFile: { _, _ in throw URLError(.cannotDecodeContentData) }
        )
        let store = EagleFontRepositoryStore(settings: settings, defaults: defaults, transport: transport)
        let first = Task { await store.refreshrepos() }
        try await waitForCatalog(catalog, 1)
        let second = Task { await store.refreshrepos() }
        try await waitForCatalog(catalog, 2)
        let old = Data(#"{"repo_name":"Old","repo_author":"Test","fonts":[],"emojis":[]}"#.utf8)
        let new = Data(#"{"repo_name":"New","repo_author":"Test","fonts":[],"emojis":[]}"#.utf8)
        await catalog.finish(1, with: new)
        await second.value
        precondition(store.repos.first?.data?.name == "New")
        precondition(store.repos.first?.data?.repositoryURL == settings.defaultURL)
        await catalog.finish(0, with: old)
        await first.value
        precondition(store.repos.first?.data?.name == "New", "An obsolete response replaced the latest catalog")

        let nonce = UUID().uuidString
        let repoData = Data("""
        {"repo_name":"Concurrency","repo_author":"Test",
         "fonts":[
           {"name":"Font","url":"https://example.test/\(nonce).ttf"},
           {"name":"Mirror Font","url":"https://mirror.example.test/\(nonce).ttf"},
           {"name":"Shared Font","url":"https://example.test/shared-\(nonce).ttc"}],
         "emojis":[
           {"name":"Emoji","url":"https://example.test/\(nonce).ttc"},
           {"name":"Mirror Emoji","url":"https://mirror.example.test/\(nonce).ttc"},
           {"name":"Shared Emoji","url":"https://example.test/shared-\(nonce).ttc"}]}
        """.utf8)
        let repo = try JSONDecoder().decode(EagleFontRepoData.self, from: repoData)
        let font = repo.fonts[0]
        let firstFont = Task { await store.dlfont(font, repo: repo) }
        try await waitForDownloads(downloads, 1)
        let secondFont = Task { await store.dlfont(font, repo: repo) }
        await secondFont.value
        let collidingFont = Task { await store.dlfont(repo.fonts[1], repo: repo) }
        await collidingFont.value
        let fontRequests = await downloads.count()
        precondition(fontRequests == 1, "Two font URLs wrote the same destination")
        precondition(store.downloading.contains(font.url))
        await downloads.fail(0)
        await firstFont.value
        precondition(!store.downloading.contains(font.url), "Font spinner was left active")

        let emoji = repo.emojis[0]
        let firstEmoji = Task { await store.dlemoji(emoji, repo: repo) }
        try await waitForDownloads(downloads, 2)
        let secondEmoji = Task { await store.dlemoji(emoji, repo: repo) }
        await secondEmoji.value
        let collidingEmoji = Task { await store.dlemoji(repo.emojis[1], repo: repo) }
        await collidingEmoji.value
        let emojiRequests = await downloads.count()
        precondition(emojiRequests == 2, "Two emoji URLs wrote the same destination")
        precondition(store.downloading.contains(emoji.url))
        await downloads.fail(1)
        await firstEmoji.value
        precondition(!store.downloading.contains(emoji.url), "Emoji spinner was left active")
        let requestedFont = await downloads.requestedURL(0)
        let requestedEmoji = await downloads.requestedURL(1)
        precondition(requestedFont.absoluteString == font.url)
        precondition(requestedEmoji.absoluteString == emoji.url)

        // One source URL may legitimately be listed as both a font and emoji:
        // their absolute cache paths differ, and the URL spinner must stay
        // active until both destinations finish.
        let sharedFont = repo.fonts[2]
        let sharedEmoji = repo.emojis[2]
        precondition(sharedFont.url == sharedEmoji.url)
        let fontAndEmoji = Task { await store.dlfont(sharedFont, repo: repo) }
        try await waitForDownloads(downloads, 3)
        let emojiAndFont = Task { await store.dlemoji(sharedEmoji, repo: repo) }
        try await waitForDownloads(downloads, 4)
        precondition(store.downloading.contains(sharedFont.url))
        await downloads.fail(2)
        await fontAndEmoji.value
        precondition(store.downloading.contains(sharedFont.url), "The second destination lost its spinner")
        await downloads.fail(3)
        await emojiAndFont.value
        precondition(!store.downloading.contains(sharedFont.url))

        // Identical display names do not identify a repository. A failed B
        // asset must never mark A, and a late B failure after B is removed
        // must not attach to A's refreshed state.
        let urlA = "https://example.test/twin-a-\(nonce).json"
        let urlB = "https://example.test/twin-b-\(nonce).json"
        let twinSettings = EagleFontRepositorySettings(preferencesKey: "twins", defaultURL: urlA)
        twinSettings.save([urlA, urlB], to: defaults)
        let twins = EagleFontRepositoryStore(settings: twinSettings, defaults: defaults, transport: transport)
        let aData = Data("""
        {"repo_name":"Twin","repo_author":"A","fonts":[],
         "emojis":[{"name":"A","url":"https://example.test/twin-a-\(nonce).ttc"}]}
        """.utf8)
        let bData = Data("""
        {"repo_name":"Twin","repo_author":"B","fonts":[],
         "emojis":[{"name":"B","url":"https://example.test/twin-b-\(nonce).ttc"}]}
        """.utf8)
        let twinsRefresh = Task { await twins.refreshrepos() }
        try await waitForCatalog(catalog, 4)
        for index in 2..<4 {
            let requested = await catalog.requestedURL(index)
            await catalog.finish(index, with: requested.absoluteString == urlA ? aData : bData)
        }
        await twinsRefresh.value
        precondition(twins.repos.map(\.data?.name) == ["Twin", "Twin"])
        let bRepo = try JSONDecoder().decode(EagleFontRepoData.self, from: bData)
        let bEmoji = bRepo.emojis[0]
        let failedB = Task { await twins.dlemoji(bEmoji, repo: bRepo) }
        try await waitForDownloads(downloads, 5)
        await downloads.fail(4)
        await failedB.value
        precondition(twins.repos[0].error == nil, "B's failure was shown on A")
        precondition(twins.repos[1].error != nil, "B's failure was not shown on B")

        let clearErrors = Task { await twins.refreshrepos() }
        try await waitForCatalog(catalog, 6)
        for index in 4..<6 {
            let requested = await catalog.requestedURL(index)
            await catalog.finish(index, with: requested.absoluteString == urlA ? aData : bData)
        }
        await clearErrors.value
        precondition(twins.repos.allSatisfy { $0.error == nil })
        let delayedB = Task { await twins.dlemoji(bEmoji, repo: bRepo) }
        try await waitForDownloads(downloads, 6)
        twins.removerepo(urlB)
        try await waitForCatalog(catalog, 7)
        await catalog.finish(6, with: aData)
        for _ in 0..<1_000 {
            if twins.repos.count == 1 && twins.repos[0].data?.author == "A" { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(twins.repos.count == 1 && twins.repos[0].data?.author == "A")
        await downloads.fail(5)
        await delayedB.value
        precondition(twins.repos[0].error == nil, "Removed B's late failure marked A")

        // A successful download may also finish after its repository was
        // removed. It must not publish a stale file into the shared cache.
        let removableURL = "https://example.test/removable-\(nonce).json"
        let removableSettings = EagleFontRepositorySettings(
            preferencesKey: "removable", defaultURL: urlA
        )
        removableSettings.save([urlA, removableURL], to: defaults)
        let downloadedFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("eagle-font-stale-\(nonce).ttc")
        let staleTransport = EagleFontRepositoryTransport(
            catalogData: { _ in Data() },
            downloadedFile: { url in try await downloads.download(url) },
            validateFile: { file, _ in
                guard file == downloadedFile else { throw URLError(.cannotDecodeContentData) }
            }
        )
        var published: [String] = []
        let removable = EagleFontRepositoryStore(
            settings: removableSettings, defaults: defaults, transport: staleTransport,
            publishDownloadedFile: { source, destination, _ in
                precondition(FileManager.default.fileExists(atPath: source.path))
                published.append(destination.lastPathComponent)
            }
        )
        var removableRepo = bRepo
        removableRepo.repositoryURL = removableURL
        let valid = Task { await removable.dlemoji(bEmoji, repo: removableRepo) }
        try await waitForDownloads(downloads, 7)
        try Data("valid".utf8).write(to: downloadedFile)
        await downloads.finish(6, with: downloadedFile)
        await valid.value
        precondition(published == [URL(string: bEmoji.url)!.lastPathComponent],
                     "A current repository download was not published")
        precondition(!FileManager.default.fileExists(atPath: downloadedFile.path),
                     "Validated temporary file was retained")

        let stale = Task { await removable.dlemoji(bEmoji, repo: removableRepo) }
        try await waitForDownloads(downloads, 8)
        removable.removerepo(removableURL)
        try Data("stale".utf8).write(to: downloadedFile)
        await downloads.finish(7, with: downloadedFile)
        await stale.value
        precondition(published.count == 1,
                     "A removed repository published its completed download")
        precondition(!FileManager.default.fileExists(atPath: downloadedFile.path),
                     "Stale temporary file was retained")
        // Removing and immediately restoring the default URL still changes
        // its epoch. A font from before that removal must be discarded.
        let fontSettings = EagleFontRepositorySettings(
            preferencesKey: "removable-font", defaultURL: removableURL
        )
        let fontStore = EagleFontRepositoryStore(
            settings: fontSettings, defaults: defaults, transport: staleTransport,
            publishDownloadedFile: { source, destination, _ in
                precondition(FileManager.default.fileExists(atPath: source.path))
                published.append(destination.lastPathComponent)
            }
        )
        var oldFontRepo = repo
        oldFontRepo.repositoryURL = removableURL
        let staleFont = Task { await fontStore.dlfont(font, repo: oldFontRepo) }
        try await waitForDownloads(downloads, 9)
        fontStore.removerepo(removableURL)
        try Data("stale font".utf8).write(to: downloadedFile)
        await downloads.finish(8, with: downloadedFile)
        await staleFont.value
        precondition(published.count == 1 &&
                     !FileManager.default.fileExists(atPath: downloadedFile.path),
                     "A removed and re-added URL published its old font download")
        print("PASS: latest catalog, destination gate, shared-URL busy state and exact repository errors")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-font-concurrency-") as directory:
    work = Path(directory)
    fixture = work / "Checks.swift"
    fixture.write_text(swift)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Fonts/EagleFontRepositorySettings.swift")),
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleAdapters/Fonts/EagleFontRepositoryTransport.swift")),
        str(root / app_source_path("EagleAdapters/Fonts/EagleBundledFontCatalog.swift")),
        str(root / app_source_path("EagleServices/Fonts/EagleFontRepositoryStore.swift")),
        str(fixture), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
