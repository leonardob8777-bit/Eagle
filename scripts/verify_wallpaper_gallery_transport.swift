import CryptoKit
import Foundation

@main struct WallpaperTransportChecks {
    static func main() async throws {
        let bytes = Data([1, 2, 3])
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let resources = Bundle.main.resourceURL!.appendingPathComponent("EaglePrivateWallpapers")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: resources) }
        for file in ["package.tendies", "preview.png", "still.png", "motion.gif"] {
            try bytes.write(to: resources.appendingPathComponent(file))
        }
        let bundledURL = resources.appendingPathComponent("catalog.json")
        let item: [String: Any] = [
            "id": "shared", "name": "Remote", "url": "package.tendies",
            "preview": "preview.png", "sha256": hash.uppercased(), "byteCount": bytes.count,
        ]
        let bundled = item.merging([
            "isBundled": true, "name": "Local", "stillPreview": "still.png", "motionPreview": "motion.gif",
        ]) { _, new in new }
        try manifest([bundled]).write(to: bundledURL)
        let remoteManifest = try manifest([item, item.merging(["id": "online"]) { _, new in new }])
        let remote = try EagleWallpaperCatalog.decodeRemote(remoteManifest)[1]
        let transport = EagleWallpaperGalleryTransport(bundledCatalogURL: { bundledURL }, requestData: { request in
            if request.url == EagleWallpaperCatalogLocation.catalogURL {
                precondition(request.timeoutInterval == 30 && request.cachePolicy == .reloadIgnoringLocalCacheData)
                return (remoteManifest, response(request, 200))
            }
            precondition(request.url == remote.downloadURL && request.timeoutInterval == 120)
            precondition(request.cachePolicy == .useProtocolCachePolicy)
            return (bytes, response(request, 200))
        })
        let merged = try await transport.fetch(forceRefresh: true)
        precondition(merged.map(\.id) == ["shared", "online"] && merged.map(\.name) == ["Local", "Remote"])
        let bundledBytes = try await transport.download(merged[0])
        let remoteBytes = try await transport.download(remote)
        precondition(bundledBytes == bytes && remoteBytes == bytes)

        let unavailable: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
            precondition(request.cachePolicy == .useProtocolCachePolicy)
            return (remoteManifest, response(request, 503))
        }
        let fallback = EagleWallpaperGalleryTransport(bundledCatalogURL: { bundledURL }, requestData: unavailable)
        let localOnly = try await fallback.fetch(forceRefresh: false)
        precondition(localOnly.map(\.name) == ["Local"])
        let noBundle = EagleWallpaperGalleryTransport(bundledCatalogURL: { nil }, requestData: unavailable)
        do {
            _ = try await noBundle.fetch(forceRefresh: false)
            fatalError("Accepted HTTP 503 without a bundled catalog")
        } catch EagleWallpaperError.invalidResponse {}
        do {
            _ = try await fallback.download(remote)
            fatalError("Accepted HTTP 503 for a package")
        } catch EagleWallpaperError.invalidResponse {}
        for corrupt in [Data([1]), Data([1, 2, 9])] {
            let bad = EagleWallpaperGalleryTransport(bundledCatalogURL: { nil }, requestData: { request in
                (corrupt, response(request, 200))
            })
            do {
                _ = try await bad.download(remote)
                fatalError("Accepted corrupt bytes")
            } catch EagleWallpaperError.packageIntegrity {}
        }
        print("PASS: request policy, bundled precedence and fallback, HTTP errors, and package size and hash checks")
    }

    static func manifest(_ entries: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "wallpapers": entries])
    }

    nonisolated static func response(_ request: URLRequest, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }
}
