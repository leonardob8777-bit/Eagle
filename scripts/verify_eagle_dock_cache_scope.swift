import Foundation

nonisolated final class ScratchCacheManager: FileManager, @unchecked Sendable {
    let cache: URL
    init(cache: URL) { self.cache = cache; super.init() }
    override func url(for directory: FileManager.SearchPathDirectory,
                      in domain: FileManager.SearchPathDomainMask,
                      appropriateFor url: URL?, create shouldCreate: Bool) throws -> URL {
        precondition(directory == .cachesDirectory && domain == .userDomainMask)
        return cache
    }
}

@main struct Checks {
    @MainActor static func main() throws {
        let work = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        precondition(work.lastPathComponent.hasPrefix("eagle-dock-cache-scope-"))
        let fs = FileManager.default
        let base = work.appendingPathComponent("Caches", isDirectory: true)
        let manager = ScratchCacheManager(cache: base)
        func theme(_ id: String) throws -> EagleDockGalleryTheme {
            let entry: [String: Any] = [
                "id": id, "version": 1, "title": "Fixture", "titleES": "Fixture",
                "subtitle": "Fixture", "subtitleES": "Fixture", "accent": "#000000",
                "previewURL": "https://example.invalid/preview.png", "packageURL": "https://example.invalid/package.zip",
                "sha256": String(repeating: "0", count: 64), "byteCount": 1, "frameCount": 1,
                "fps": 1, "width": 1146, "height": 318,
            ]
            return try JSONDecoder().decode(EagleDockGalleryTheme.self, from: JSONSerialization.data(withJSONObject: entry))
        }
        func catalog(_ value: EagleDockGalleryTheme) throws -> [EagleDockGalleryTheme] {
            // Exercise the actual decode/schema/filter path, without a network request.
            let entry: [String: Any] = [
                "id": value.id, "version": 1, "title": "Fixture", "titleES": "Fixture",
                "subtitle": "Fixture", "subtitleES": "Fixture", "accent": "#000000",
                "previewURL": "https://example.invalid/preview.png", "packageURL": "https://example.invalid/package.zip",
                "sha256": String(repeating: "0", count: 64), "byteCount": 1, "frameCount": 1,
                "fps": 1, "width": 1146, "height": 318,
            ]
            return try EagleDockGalleryCatalog.decodeSupportedThemes(from:
                JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "themes": [entry]]))
        }
        func rejected(_ body: () throws -> Void) throws {
            do { try body(); preconditionFailure("Unsafe path accepted") }
            catch { precondition((error as? URLError)?.code == .badURL) }
        }
        let service = EagleDockGalleryCacheDirectory(fileManager: { manager })
        let valid = ["fixture", "fixture-12", "abc_def", "a.b", "space #?%", "café-🌙", "%2e%2e"]
        for id in valid {
            let value = try theme(id)
            precondition(value.isSupportedPackage)
            let accepted = try catalog(value)
            precondition(accepted.map(\.id) == [id])
            let destination = try service.directory(for: value)
            precondition(destination.lastPathComponent == "\(id)-v1")
            let cacheRoot = try EagleDockGalleryCacheDirectory.cacheRoot(fileManager: manager)
            let staging = try EagleDockGalleryStagingDirectory.create(
                beside: destination, themeID: id, fileManager: manager, cacheRoot: cacheRoot)
            try EagleDockGalleryCacheCommit.commit(staging: staging, to: destination, fileManager: manager, cacheRoot: cacheRoot) {
                try Data("frame fixture".utf8).write(to: staging.appendingPathComponent("frame01.png"))
            }
            let payload = try Data(contentsOf: destination.appendingPathComponent("frame01.png"))
            precondition(payload == Data("frame fixture".utf8))
        }
        let good = try theme("fixture")
        let destination = try service.directory(for: good)
        let root = destination.deletingLastPathComponent()
        let outside = base.appendingPathComponent("Collateral-v1", isDirectory: true)
        try fs.createDirectory(at: outside, withIntermediateDirectories: true)
        let marker = outside.appendingPathComponent("unrelated-marker.txt")
        let bytes = Data("untouched".utf8)
        try bytes.write(to: marker)
        for id in ["", ".", "..", "../relative", "../../Collateral", "/absolute", "nested/name", "nested\\name", "nul\0tail", "line\nbreak"] {
            let value = try theme(id)
            precondition(!value.isSupportedPackage)
            let accepted = try catalog(value)
            precondition(accepted.isEmpty)
            try rejected { _ = try service.directory(for: value) }
            try rejected { _ = try EagleDockGalleryStagingDirectory.create(
                beside: destination, themeID: id, fileManager: manager, cacheRoot: root) }
        }

        var callbacks = 0
        for unsafe in [outside, root.appendingPathComponent("../../Collateral-v1", isDirectory: true), root,
                       URL(string: "https://example.invalid/fixture-v1")!] {
            let staging = try EagleDockGalleryStagingDirectory.create(
                beside: destination, themeID: good.id, fileManager: manager, cacheRoot: root)
            try rejected { try EagleDockGalleryCacheCommit.commit(staging: staging, to: unsafe, fileManager: manager, cacheRoot: root) {
                callbacks += 1
            } }
            precondition(fs.fileExists(atPath: staging.path), "Rejected operation cleaned up a path it had not prepared")
            try fs.removeItem(at: staging)
            try rejected { _ = try EagleDockGalleryStagingDirectory.create(
                beside: unsafe, themeID: good.id, fileManager: manager, cacheRoot: root) }
        }
        try rejected { try EagleDockGalleryCacheCommit.commit(staging: outside, to: destination, fileManager: manager, cacheRoot: root) { callbacks += 1 } }
        try rejected { try EagleDockGalleryCacheCommit.commit(staging: destination, to: destination, fileManager: manager, cacheRoot: root) { callbacks += 1 } }
        precondition(callbacks == 0)
        let link = root.appendingPathComponent("outside-link-v1", isDirectory: true)
        try fs.createSymbolicLink(at: link, withDestinationURL: outside)
        try rejected { try EagleDockGalleryCacheCommit.commit(staging: link, to: destination, fileManager: manager, cacheRoot: root) { callbacks += 1 } }
        try rejected { _ = try service.directory(for: theme("outside-link")) }
        for (id, target) in [
            ("inside-link", destination),
            ("dangling-link", root.appendingPathComponent("no-package")),
        ] {
            let alias = root.appendingPathComponent("\(id)-v1", isDirectory: true)
            try fs.createSymbolicLink(at: alias, withDestinationURL: target)
            try rejected { _ = try service.directory(for: theme(id)) }
            try rejected { try EagleDockGalleryCacheCommit.commit(
                staging: alias, to: destination, fileManager: manager, cacheRoot: root
            ) { callbacks += 1 } }
        }
        precondition(callbacks == 0)
        let staging = try EagleDockGalleryStagingDirectory.create(
            beside: destination, themeID: good.id, fileManager: manager, cacheRoot: root)
        try rejected { try EagleDockGalleryCacheCommit.commit(staging: staging, to: destination, fileManager: manager, cacheRoot: root) {
            try fs.removeItem(at: staging)
            try fs.createSymbolicLink(at: staging, withDestinationURL: outside)
        } }
        let retained = try Data(contentsOf: marker)
        precondition(retained == bytes, "Escaped destination or cleanup changed the unrelated sentinel")
        let original = try Data(contentsOf: destination.appendingPathComponent("frame01.png"))
        precondition(original == Data("frame fixture".utf8))
        let otherBase = work.appendingPathComponent("SymlinkCaches", isDirectory: true)
        try fs.createDirectory(at: otherBase, withIntermediateDirectories: true)
        try fs.createSymbolicLink(at: otherBase.appendingPathComponent("EagleGallery"), withDestinationURL: outside)
        let symlinkService = EagleDockGalleryCacheDirectory(fileManager: { ScratchCacheManager(cache: otherBase) })
        try rejected { _ = try symlinkService.directory(for: good) }
        print("PASS: valid catalog/cache flow preserved; malformed IDs, traversal/absolute/root/same paths and escaping symlinks rejected before mutation; escaped scratch sentinel retained")
    }
}
