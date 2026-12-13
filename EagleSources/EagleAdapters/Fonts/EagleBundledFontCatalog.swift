import CryptoKit
import Foundation

nonisolated enum EagleBundledFontCatalog {
    private static let resourceName = "EagleFontCatalog"

    static func data(
        bundle: Bundle = .main,
        documentsDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> Data {
        var catalog = try manifest(bundle: bundle)
        let documents = documentsDirectory ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let roots = legacyRoots(in: documents)
        for (key, root) in zip(["fonts", "emojis"], roots) {
            let existing = catalog[key] as? [[String: Any]] ?? []
            catalog[key] = existing + savedEntries(in: root, kind: key, fileManager: fileManager)
        }
        return try JSONSerialization.data(withJSONObject: catalog, options: [.sortedKeys])
    }

    static func copySavedFont(
        at source: URL,
        documentsDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let documents = documentsDirectory ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let components = URLComponents(url: source, resolvingAgainstBaseURL: false),
              components.scheme == "eagle-font-cache", let kind = components.host,
              ["fonts", "emojis"].contains(kind), components.user == nil,
              components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil,
              components.path.hasPrefix("/") else { throw URLError(.unsupportedURL) }
        let encodedFilename = String(components.path.dropFirst())
        guard encodedFilename.hasPrefix("saved-") else { throw URLError(.unsupportedURL) }
        let filename = String(encodedFilename.dropFirst("saved-".count))
        guard !filename.isEmpty, filename != ".", filename != "..",
              !filename.contains("/"), !filename.contains("\0") else { throw URLError(.unsupportedURL) }
        let directory = legacyRoots(in: documents)[kind == "fonts" ? 0 : 1]
        let file = directory.appendingPathComponent(filename)
        guard validDirectory(directory, fileManager: fileManager),
              try fileManager.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular else {
            throw URLError(.unsupportedURL)
        }
        try EagleFontRepositoryTransport.validateFont(at: file)
        let destination = fileManager.temporaryDirectory.appendingPathComponent(
            "EagleSavedFont-" + UUID().uuidString + "." + file.pathExtension
        )
        do {
            try fileManager.copyItem(at: file, to: destination)
            try EagleFontRepositoryTransport.validateFont(at: destination)
            return destination
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    static func validateOfficialDownload(_ file: URL, source: URL, bundle: Bundle = .main) throws {
        let catalog = try manifest(bundle: bundle)
        guard let entries = catalog["fonts"] as? [[String: Any]],
              let entry = entries.first(where: { $0["url"] as? String == source.absoluteString }) else { return }
        guard let expected = entry["sha256"] as? String, expected.count == 64 else {
            throw URLError(.cannotDecodeContentData)
        }
        let bytes = try EagleFontRepositoryTransport.readBoundedData(
            at: file, maximumBytes: EagleFontRepositoryTransport.maximumFontBytes
        )
        let actual = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { throw URLError(.cannotDecodeContentData) }
    }

    static func requiresIOSPreparation(source: URL, bundle: Bundle = .main) throws -> Bool {
        let catalog = try manifest(bundle: bundle)
        let entries = catalog["fonts"] as? [[String: Any]] ?? []
        return entries.contains { $0["url"] as? String == source.absoluteString }
    }

    private static func manifest(bundle: Bundle) throws -> [String: Any] {
        guard let url = bundle.url(forResource: resourceName, withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let bytes = try EagleFontRepositoryTransport.readBoundedData(
            at: url, maximumBytes: EagleFontRepositoryTransport.maximumCatalogBytes
        )
        guard let catalog = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              catalog["repo_name"] as? String == "Eagle Fonts",
              let author = catalog["repo_author"] as? String, !author.isEmpty,
              let entries = catalog["fonts"] as? [[String: Any]], !entries.isEmpty,
              entries.allSatisfy({ entry in
                  guard let name = entry["name"] as? String, !name.isEmpty,
                        let raw = entry["url"] as? String,
                        let url = URLComponents(string: raw), url.scheme == "https",
                        let host = url.host, !host.isEmpty, url.user == nil,
                        url.password == nil, url.fragment == nil,
                        let digest = entry["sha256"] as? String, digest.count == 64,
                        digest.allSatisfy({ "0123456789abcdef".contains($0) }),
                        entry["requires_ios_preparation"] as? Bool == true else { return false }
                  return true
              }),
              Set(entries.compactMap { $0["url"] as? String }).count == entries.count else {
            throw URLError(.cannotDecodeContentData)
        }
        return catalog
    }

    private static func legacyRoots(in documents: URL) -> [URL] {
        ["FontRepos", "EmojiRepos"].map {
            documents.appendingPathComponent($0, isDirectory: true)
                .appendingPathComponent("larafonts", isDirectory: true)
        }
    }

    private static func validDirectory(_ directory: URL, fileManager: FileManager) -> Bool {
        let parent = directory.deletingLastPathComponent()
        return [directory, parent, parent.deletingLastPathComponent()].allSatisfy {
            (try? fileManager.attributesOfItem(atPath: $0.path)[.type] as? FileAttributeType) == .typeDirectory
        }
    }

    private static func savedEntries(in directory: URL, kind: String, fileManager: FileManager) -> [[String: Any]] {
        guard validDirectory(directory, fileManager: fileManager),
              let entries = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return entries.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard ["ttf", "ttc", "otf"].contains(url.pathExtension.lowercased()),
                  (try? fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular,
                  EagleFontRepositoryTransport.isFont(at: url) else { return nil }
            var components = URLComponents()
            components.scheme = "eagle-font-cache"
            components.host = kind
            components.path = "/saved-" + url.lastPathComponent
            guard let identifier = components.url?.absoluteString else { return nil }
            return ["name": url.deletingPathExtension().lastPathComponent + " (saved)",
                    "url": identifier, "format": url.pathExtension.lowercased()]
        }
    }
}
