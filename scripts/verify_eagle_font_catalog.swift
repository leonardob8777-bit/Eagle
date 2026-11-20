import CoreText
import CryptoKit
import Foundation

@MainActor final class EagleFontAccess {
    var writes = 0
    func write(target: String, source: String) -> Bool { writes += 1; return true }
    func record(_ message: String) {}
}
@MainActor enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
@MainActor final class EagleNotifications {
    static let shared = EagleNotifications()
    var failures = 0
    func result(_ success: Bool, title: String, message: String) { if !success { failures += 1 } }
}
@MainActor enum EagleFontTargets { static let standard = "fixture-standard-target" }

@MainActor enum FontCatalogFixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let documents = root.appendingPathComponent("Documents", isDirectory: true)
    static let bundleURL = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    static var cases = 0
    static let fm = FileManager.default

    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) {
        do { let result = try value(); precondition(result, "FAIL: " + message) }
        catch { preconditionFailure("FAIL: \(message): \(error)") }
    }
    static func mustThrow(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("FAIL: expected rejection") } catch {}
    }
    static func digest(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    static func asset(name: String, url: String, prepared: Bool? = nil) throws -> EagleFontRepoAsset {
        var object: [String: Any] = ["name": name, "url": url]
        if let prepared { object["requires_ios_preparation"] = prepared }
        return try JSONDecoder().decode(EagleFontRepoAsset.self, from: JSONSerialization.data(withJSONObject: object))
    }
    static func repo(_ fonts: [EagleFontRepoAsset], emojis: [EagleFontRepoAsset] = []) throws -> EagleFontRepoData {
        func object(_ asset: EagleFontRepoAsset) -> [String: Any] {
            var item: [String: Any] = ["name": asset.name, "url": asset.url]
            if let flag = asset.requiresIOSPreparation { item["requires_ios_preparation"] = flag }
            return item
        }
        let bytes = try JSONSerialization.data(withJSONObject: ["repo_name": "Eagle Fonts", "repo_author": "Fixture", "fonts": fonts.map(object), "emojis": emojis.map(object)])
        return try JSONDecoder().decode(EagleFontRepoData.self, from: bytes)
    }

    static func run() async throws {
        try fm.createDirectory(at: documents, withIntermediateDirectories: false)
        guard let bundle = Bundle(url: bundleURL) else { preconditionFailure("No fixture bundle") }
        let manifestURL = bundleURL.appendingPathComponent("EagleFontCatalog.json")
        let manifestBytes = try Data(contentsOf: manifestURL)
        var manifest = try JSONSerialization.jsonObject(with: manifestBytes) as! [String: Any]
        let originalCatalog = try JSONDecoder().decode(EagleFontRepoData.self, from: manifestBytes)
        require(originalCatalog.fonts.count == 3 && originalCatalog.fonts.allSatisfy { $0.requiresIOSPreparation == true }, "catalog candidates lost preparation flags")
        cases += 1

        let host = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        guard let hostURL = CTFontCopyAttribute(host, kCTFontURLAttribute) as? URL else { preconditionFailure("No host font fixture") }
        let validBytes = try Data(contentsOf: hostURL)
        let officialFile = root.appendingPathComponent("official.ttf")
        try validBytes.write(to: officialFile)
        try EagleFontRepositoryTransport.validateFont(at: officialFile)
        var entries = manifest["fonts"] as! [[String: Any]]
        entries[0]["sha256"] = digest(validBytes)
        manifest["fonts"] = entries
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        let official = originalCatalog.fonts[0]
        let officialURL = URL(string: official.url)!
        try EagleBundledFontCatalog.validateOfficialDownload(officialFile, source: officialURL, bundle: bundle)
        let changed = root.appendingPathComponent("changed.ttf")
        try (validBytes + Data([1])).write(to: changed)
        try EagleFontRepositoryTransport.validateFont(at: changed)
        mustThrow { try EagleBundledFontCatalog.validateOfficialDownload(changed, source: officialURL, bundle: bundle) }
        cases += 1

        let legacyRoot = documents.appendingPathComponent("FontRepos/larafonts", isDirectory: true)
        let emojiRoot = documents.appendingPathComponent("EmojiRepos/larafonts", isDirectory: true)
        try fm.createDirectory(at: legacyRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: emojiRoot, withIntermediateDirectories: true)
        let legacy = legacyRoot.appendingPathComponent(officialURL.lastPathComponent)
        let legacyBytes = validBytes + Data([2, 3])
        try legacyBytes.write(to: legacy)
        try validBytes.write(to: emojiRoot.appendingPathComponent("Kept.ttc"))
        try Data("invalid".utf8).write(to: legacyRoot.appendingPathComponent("bad.ttf"))
        try fm.createSymbolicLink(at: legacyRoot.appendingPathComponent("link.ttf"), withDestinationURL: officialFile)
        let live = EagleFontRepositoryTransport.makeLive(bundle: bundle, documentsDirectory: documents)
        // The exact bundled URL resolves synchronously from local resources;
        // no injected HTTP call or candidate download is needed to fetch it.
        let catalogBytes = try await live.fetch(URL(string: EagleFontRepositorySettings.bundledURL)!)
        let catalog = try JSONDecoder().decode(EagleFontRepoData.self, from: catalogBytes)
        require(catalog.fonts.count == 4 && catalog.emojis.count == 1, "invalid or symbolic legacy entries imported")
        let saved = catalog.fonts.last!
        require(saved.url.hasPrefix("eagle-font-cache://fonts/saved-"), "saved cache URI is not scoped/distinct")
        let copy = try await live.download(URL(string: saved.url)!)
        let copiedBytes = try Data(contentsOf: copy)
        require(copy != legacy && copiedBytes == legacyBytes, "copying changed or moved the original")
        try fm.removeItem(at: copy)
        require(try Data(contentsOf: legacy) == legacyBytes, "temp cleanup deleted user's original")
        cases += 1

        let rejected = [
            legacy.absoluteString, "eagle-font-cache://other/saved-a.ttf",
            "eagle-font-cache://fonts/../outside.ttf", "eagle-font-cache://fonts/saved-..",
            "eagle-font-cache://fonts/saved-a%2Fb.ttf", "eagle-font-cache://fonts/saved-a%00.ttf",
            "eagle-font-cache://fonts/saved-link.ttf", "eagle-font-cache://user@fonts/saved-a.ttf",
            "eagle-font-cache://fonts:1/saved-a.ttf", saved.url + "?query", saved.url + "#fragment",
        ]
        for value in rejected {
            mustThrow { _ = try EagleBundledFontCatalog.copySavedFont(at: URL(string: value)!, documentsDirectory: documents) }
        }
        // Direct file URLs remain unsupported by the live download path.
        do { _ = try await live.download(legacy); preconditionFailure("file URL accepted") } catch {}
        cases += 1

        let domain = "test.eagle.catalog." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let custom = ["https://example.test/custom.json", "https://raw.githubusercontent.com/rooootdev/larafonts/main/fonts.json"]
        EagleFontRepositorySettings.current.save(custom, to: defaults)
        require(EagleFontRepositorySettings.current.load(from: defaults) == custom, "saved repositories changed")
        let transport = EagleFontRepositoryTransport(
            catalogData: live.catalogData,
            downloadedFile: { source in
                if source.scheme == "eagle-font-cache" { return try await live.download(source) }
                let temporary = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
                try FileManager.default.copyItem(at: officialFile, to: temporary)
                return temporary
            }, validateFile: live.validateFile, requiresIOSPreparation: live.requiresIOSPreparation
        )
        let store = EagleFontRepositoryStore(defaults: defaults, transport: transport)
        let officialLocal = EagleFontRepositoryStore.localFontURL(repo: catalog, font: official)!
        let savedLocal = EagleFontRepositoryStore.localFontURL(repo: catalog, font: saved)!
        require(officialLocal != savedLocal, "official and saved bytes share cache destination")
        await store.dlfont(official, repo: catalog)
        await store.dlfont(saved, repo: catalog)
        require(try Data(contentsOf: officialLocal) == validBytes, "official cache wrong")
        require(try Data(contentsOf: savedLocal) == legacyBytes, "saved row obtained unprepared official bytes")
        require(try Data(contentsOf: legacy) == legacyBytes, "store move deleted legacy original")
        cases += 1

        try (validBytes + Data([8])).write(to: officialLocal)
        require(!store.isValidFont(at: officialLocal, for: official), "altered official cache passed hash validation")
        await store.ensurerepofontsdownloaded(catalog)
        require(try Data(contentsOf: officialLocal) == validBytes, "ensure skipped valid-looking wrong-hash cache")
        require(store.isValidFont(at: savedLocal, for: saved), "compatible legacy cache rejected")
        cases += 1

        let omittedFlag = try asset(name: "Same URL", url: official.url)
        let falseFlag = try asset(name: "Same URL false", url: official.url, prepared: false)
        require(store.requiresIOSPreparation(omittedFlag) && store.requiresIOSPreparation(falseFlag), "custom metadata bypassed known upstream policy")
        let access = EagleFontAccess()
        perform_font(access: access, repo: catalog, font: official, repostore: store)
        perform_font(access: access, repo: catalog, font: omittedFlag, repostore: store)
        perform_font(access: access, repo: catalog, font: falseFlag, repostore: store)
        require(access.writes == 0, "official candidate wrote before iOS preparation")
        perform_font(access: access, repo: catalog, font: saved, repostore: store)
        require(access.writes == 1, "compatible saved row no longer applies")
        cases += 1

        let flaggedEmoji = try asset(name: "Blocked Emoji", url: "https://example.test/flagged.ttc", prepared: true)
        let emojiLocal = EagleFontRepositoryStore.localEmojiURL(repo: catalog, emoji: flaggedEmoji)!
        try fm.createDirectory(at: emojiLocal.deletingLastPathComponent(), withIntermediateDirectories: true)
        try validBytes.write(to: emojiLocal)
        perform_emoji(access: access, repo: catalog, emoji: flaggedEmoji, repostore: store)
        require(access.writes == 1, "flagged emoji ignored preparation policy")
        let priorEmoji = try asset(name: "Compatible", url: "https://example.test/flagged.ttc")
        perform_emoji(access: access, repo: catalog, emoji: priorEmoji, repostore: store)
        require(access.writes == 2, "legacy custom emoji without flag changed behavior")
        let officialEmoji = try asset(name: "Official as emoji", url: official.url, prepared: false)
        let path = EagleFontRepositoryStore.localEmojiURL(repo: catalog, emoji: officialEmoji)!
        try validBytes.write(to: path)
        perform_emoji(access: access, repo: catalog, emoji: officialEmoji, repostore: store)
        require(access.writes == 2, "official candidate bypassed preparation through emoji row")
        cases += 1

        for malformed in [
            ["repo_name": "Eagle Fonts", "repo_author": "Fixture", "fonts": [[:]]] as [String: Any],
            ["repo_name": "Eagle Fonts", "repo_author": "Fixture", "fonts": [entries[0], entries[0]]] as [String: Any],
            ["repo_name": "Eagle Fonts", "repo_author": "Fixture", "fonts": [["name": "Invalid", "url": official.url, "sha256": String(repeating: "z", count: 64), "requires_ios_preparation": true]]] as [String: Any],
        ] {
            try JSONSerialization.data(withJSONObject: malformed).write(to: manifestURL)
            mustThrow { try live.validateFile(officialFile, officialURL) }
            require(live.requiresIOSPreparation(officialURL), "incomplete policy enabled upstream applying")
        }
        try Data("broken manifest".utf8).write(to: manifestURL)
        mustThrow { try live.validateFile(officialFile, officialURL) }
        require(live.requiresIOSPreparation(officialURL), "invalid manifest enabled applying candidate")
        do { _ = try await live.fetch(URL(string: EagleFontRepositorySettings.bundledURL)!); preconditionFailure("invalid bundled catalog fetched") } catch {}
        try fm.removeItem(at: manifestURL)
        mustThrow { try live.validateFile(officialFile, officialURL) }
        cases += 1

        let moved = documents.appendingPathComponent("OriginalFontRepos", isDirectory: true)
        let fontParent = legacyRoot.deletingLastPathComponent()
        try fm.moveItem(at: fontParent, to: moved)
        try fm.createSymbolicLink(at: fontParent, withDestinationURL: moved)
        mustThrow { _ = try EagleBundledFontCatalog.copySavedFont(at: URL(string: saved.url)!, documentsDirectory: documents) }
        require(try Data(contentsOf: moved.appendingPathComponent("larafonts").appendingPathComponent(legacy.lastPathComponent)) == legacyBytes, "symlink check changed original")
        cases += 1
        print("PASS: \(cases) bundled catalog groups; offline fetch, scoped copies, exact cache bytes, SHA, policy, both actual row actions and saved defaults")
    }
}

@main struct CatalogChecks {
    @MainActor static func main() async throws { try await FontCatalogFixture.run() }
}
