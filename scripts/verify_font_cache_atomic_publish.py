#!/usr/bin/env python3
"""Run the actual font Store through a failing and successful cache publication."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
swift = r'''
import Darwin
import Foundation

@main struct Checks {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let cache = scratch.appendingPathComponent("cache", isDirectory: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let repositoryURL = "https://example.test/fixture.json"
        let settings = EagleFontRepositorySettings(preferencesKey: "atomic", defaultURL: repositoryURL)
        let defaultsName = "eagle.font.atomic.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let json = Data(#"{"repo_name":"Atomic","repo_author":"Fixture","fonts":[{"name":"Font","url":"https://example.test/font.ttf"}],"emojis":[{"name":"Emoji","url":"https://example.test/emoji.ttc"}]}"#.utf8)
        var repository = try JSONDecoder().decode(EagleFontRepoData.self, from: json)
        repository.repositoryURL = repositoryURL
        let transport = EagleFontRepositoryTransport(
            catalogData: { _ in json },
            downloadedFile: { url in scratch.appendingPathComponent(url.lastPathComponent) },
            validateFile: { file, _ in
                guard file.path.hasPrefix(scratch.path + "/"),
                      let bytes = try? Data(contentsOf: file), !bytes.isEmpty else {
                    throw URLError(.cannotDecodeContentData)
                }
            }
        )
        func cached(_ name: String) -> URL { cache.appendingPathComponent(name) }
        func source(_ name: String) -> URL { scratch.appendingPathComponent(name) }
        func bytes(_ file: URL) -> Data { try! Data(contentsOf: file) }
        func oldBytes(_ name: String) throws {
            let actual = try Data(contentsOf: cached(name))
            precondition(actual == Data("old".utf8),
                         "Failed publication removed the previous cached file")
        }
        func noStageFiles() throws {
            let names = try fm.contentsOfDirectory(atPath: cache.path)
            precondition(!names.contains(where: { $0.hasPrefix(".eagle-font-stage-") }),
                         "Staging file was not cleaned")
        }
        let failing = EagleFontRepositoryStore(
            settings: settings, defaults: defaults, transport: transport,
            publishDownloadedFile: { from, requested, validate in
                let destination = cached(requested.lastPathComponent)
                try EagleFontCachePublisher.publish(
                    source: from, destination: destination, validateStaged: validate,
                    replace: { _, _ in throw URLError(.cannotMoveFile) }
                )
            }
        )
        let succeeding = EagleFontRepositoryStore(
            settings: settings, defaults: defaults, transport: transport,
            publishDownloadedFile: { from, requested, validate in
                try EagleFontCachePublisher.publish(
                    source: from, destination: cached(requested.lastPathComponent),
                    validateStaged: validate
                )
            }
        )

        for (name, isEmoji) in [("font.ttf", false), ("emoji.ttc", true)] {
            try Data("old".utf8).write(to: cached(name))
            try Data("new".utf8).write(to: source(name))
            if isEmoji { await failing.dlemoji(repository.emojis[0], repo: repository) }
            else { await failing.dlfont(repository.fonts[0], repo: repository) }
            try oldBytes(name)
            precondition(!fm.fileExists(atPath: source(name).path), "Downloaded temp was retained")
            try noStageFiles()

            try Data("new".utf8).write(to: source(name))
            if isEmoji { await succeeding.dlemoji(repository.emojis[0], repo: repository) }
            else { await succeeding.dlfont(repository.fonts[0], repo: repository) }
            let updated = try Data(contentsOf: cached(name))
            precondition(updated == Data("new".utf8),
                         "Valid update was not published")
            precondition(!fm.fileExists(atPath: source(name).path), "Successful temp was retained")
            try noStageFiles()
        }
        let outside = scratch.appendingPathComponent("outside")
        try Data("outside".utf8).write(to: outside)
        let link = cached("link.ttf")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        let linkSource = source("link-source")
        try Data("new".utf8).write(to: linkSource)
        try EagleFontCachePublisher.publish(
            source: linkSource, destination: link,
            validateStaged: { staged in precondition(bytes(staged) == Data("new".utf8)) }
        )
        precondition(bytes(outside) == Data("outside".utf8),
                     "Cache symlink target was changed")
        precondition(bytes(link) == Data("new".utf8),
                     "Cache symlink entry was not replaced")
        try noStageFiles()

        let directory = cached("directory.ttf")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let marker = directory.appendingPathComponent("marker")
        try Data("keep".utf8).write(to: marker)
        let directorySource = source("directory-source")
        try Data("new".utf8).write(to: directorySource)
        do {
            try EagleFontCachePublisher.publish(
                source: directorySource, destination: directory, validateStaged: { _ in }
            )
            preconditionFailure("Directory cache destination was accepted")
        } catch {}
        precondition(bytes(marker) == Data("keep".utf8))
        try noStageFiles()

        let invalidSource = source("invalid-source")
        try Data("invalid".utf8).write(to: invalidSource)
        do {
            try EagleFontCachePublisher.publish(
                source: invalidSource, destination: cached("font.ttf"),
                validateStaged: { _ in throw URLError(.cannotDecodeContentData) }
            )
            preconditionFailure("Invalid staged file was published")
        } catch {}
        precondition(bytes(cached("font.ttf")) == Data("new".utf8))
        try noStageFiles()

        do {
            try EagleFontCachePublisher.publish(
                source: source("missing-source"), destination: cached("font.ttf"),
                validateStaged: { _ in }
            )
            preconditionFailure("Missing source was published")
        } catch {}
        precondition(bytes(cached("font.ttf")) == Data("new".utf8))
        try noStageFiles()

        let redirected = scratch.appendingPathComponent("redirected", isDirectory: true)
        try fm.createDirectory(at: redirected, withIntermediateDirectories: false)
        let redirectMarker = redirected.appendingPathComponent("marker")
        try Data("outside".utf8).write(to: redirectMarker)
        let parentLink = scratch.appendingPathComponent("linked-cache")
        try fm.createSymbolicLink(at: parentLink, withDestinationURL: redirected)
        do {
            try EagleFontCachePublisher.publish(
                source: invalidSource, destination: parentLink.appendingPathComponent("font.ttf"),
                validateStaged: { _ in }
            )
            preconditionFailure("Symlink cache parent was accepted")
        } catch {}
        precondition(bytes(redirectMarker) == Data("outside".utf8) &&
                     !fm.fileExists(atPath: redirected.appendingPathComponent("font.ttf").path))

        let rootLink = scratch.appendingPathComponent("linked-root")
        try fm.createSymbolicLink(at: rootLink, withDestinationURL: redirected)
        do {
            try EagleFontCachePublisher.publish(
                source: invalidSource,
                destination: rootLink.appendingPathComponent("Repo/font.ttf"),
                validateStaged: { _ in }
            )
            preconditionFailure("Symlink cache root was accepted")
        } catch {}
        precondition(bytes(redirectMarker) == Data("outside".utf8) &&
                     !fm.fileExists(atPath: redirected.appendingPathComponent("Repo").path))

        let sourceLink = source("source-link")
        try fm.createSymbolicLink(at: sourceLink, withDestinationURL: outside)
        do {
            try EagleFontCachePublisher.publish(
                source: sourceLink, destination: cached("font.ttf"),
                validateStaged: { _ in }
            )
            preconditionFailure("Symlink source was published as a cache file")
        } catch {}
        precondition(bytes(cached("font.ttf")) == Data("new".utf8) &&
                     bytes(outside) == Data("outside".utf8))
        try noStageFiles()
        let sourceDirectory = source("source-directory")
        try fm.createDirectory(at: sourceDirectory, withIntermediateDirectories: false)
        try Data("keep".utf8).write(to: sourceDirectory.appendingPathComponent("marker"))
        do {
            try EagleFontCachePublisher.publish(
                source: sourceDirectory, destination: cached("font.ttf"),
                validateStaged: { _ in }
            )
            preconditionFailure("Directory source was staged")
        } catch {}
        precondition(bytes(cached("font.ttf")) == Data("new".utf8) &&
                     bytes(sourceDirectory.appendingPathComponent("marker")) == Data("keep".utf8))
        try noStageFiles()

        // URL.lastPathComponent decodes %2F before appending it to a path.
        // Both cache families must refuse the decoded traversal component.
        let outsideCache = scratch.appendingPathComponent("secret.ttf")
        try Data("marker".utf8).write(to: outsideCache)
        let encodedTraversal = "https://example.test/..%2F..%2Fsecret.ttf"
        precondition(EagleFontCacheLocation.destination(
            repo: repository, assetURL: encodedTraversal,
            folder: "FontRepos", documents: scratch
        ) == nil)
        precondition(EagleFontCacheLocation.destination(
            repo: repository, assetURL: encodedTraversal,
            folder: "EmojiRepos", documents: scratch
        ) == nil)
        precondition(EagleFontCacheLocation.destination(
            repo: repository, assetURL: "https://example.test/a%5Cb.ttf",
            folder: "FontRepos", documents: scratch
        ) == nil)
        let unsafeName = Data(#"{"repo_name":"..","repo_author":"Fixture","fonts":[],"emojis":[]}"#.utf8)
        let emptyName = Data(#"{"repo_name":"","repo_author":"Fixture","fonts":[],"emojis":[]}"#.utf8)
        for candidate in [unsafeName, emptyName] {
            let unsafeRepo = try JSONDecoder().decode(EagleFontRepoData.self, from: candidate)
            precondition(EagleFontCacheLocation.destination(
                repo: unsafeRepo, assetURL: "https://example.test/font.ttf",
                folder: "FontRepos", documents: scratch
            ) == nil)
        }
        precondition(EagleFontCacheLocation.destination(
            repo: repository, assetURL: "https://example.test/font.ttf",
            folder: "FontRepos", documents: scratch
        )?.standardizedFileURL.path == scratch.appendingPathComponent(
            "FontRepos/Atomic/font.ttf"
        ).standardizedFileURL.path)
        let maliciousJSON = Data("""
        {"repo_name":"Atomic","repo_author":"Fixture",
         "fonts":[{"name":"Escape","url":"\(encodedTraversal)"}],
         "emojis":[{"name":"Escape","url":"\(encodedTraversal)"}]}
        """.utf8)
        var malicious = try JSONDecoder().decode(EagleFontRepoData.self, from: maliciousJSON)
        malicious.repositoryURL = repositoryURL
        let rejecting = EagleFontRepositoryStore(
            settings: settings, defaults: defaults,
            transport: EagleFontRepositoryTransport(
                catalogData: { _ in Data() },
                downloadedFile: { _ in preconditionFailure("Malformed URL reached download") },
                validateFile: { _, _ in throw URLError(.cannotDecodeContentData) }
            ),
            publishDownloadedFile: { _, _, _ in
                preconditionFailure("Malformed URL reached cache publication")
            }
        )
        await rejecting.dlfont(malicious.fonts[0], repo: malicious)
        await rejecting.dlemoji(malicious.emojis[0], repo: malicious)
        precondition(bytes(outsideCache) == Data("marker".utf8))
        print("PASS: failed font/emoji publication preserves old cache; valid update publishes and cleans staging")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-font-cache-atomic-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(swift)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Fonts/EagleFontRepositorySettings.swift")),
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleAdapters/Fonts/EagleFontRepositoryTransport.swift")),
        str(root / app_source_path("EagleAdapters/Fonts/EagleBundledFontCatalog.swift")),
        str(root / app_source_path("EagleServices/Fonts/EagleFontRepositoryStore.swift")),
        str(source), "-o", str(binary),
    ], check=True, timeout=120)
    subprocess.run([str(binary), str(work)], check=True, timeout=30)
