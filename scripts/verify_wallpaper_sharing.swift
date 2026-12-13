import CryptoKit
import UIKit

@main struct Checks {
    @MainActor static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let size = CGSize(width: 4, height: 6)
        func png(_ color: UIColor, size: CGSize) -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }.pngData()!
        }
        let background = png(.red, size: size)
        let foreground = png(.green, size: size)
        let wrongSize = png(.green, size: CGSize(width: 2, height: 3))
        precondition(EagleWallpaperShareService.hasSafePNGDimensions(background))
        var oversizedDimensions = background
        oversizedDimensions.replaceSubrange(16..<24, with: [0, 0, 16, 0, 0, 0, 16, 0])
        precondition(!EagleWallpaperShareService.hasSafePNGDimensions(oversizedDimensions))
        func wallpaper(foregroundData: Data? = nil, hash: String? = nil) throws -> EagleWallpaper {
            var entry: [String: Any] = [
                "id": "share-test", "name": "Test", "url": "test.tendies",
                "preview": "previews/wallpapers/background.png",
                "sha256": String(repeating: "a", count: 64), "byteCount": 3,
            ]
            if let data = foregroundData {
                entry["foregroundPreview"] = "previews/wallpapers/foreground/subject.png"
                entry["foregroundByteCount"] = data.count
                entry["foregroundSha256"] = hash ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().uppercased()
            }
            return try JSONDecoder().decode(EagleWallpaper.self, from: JSONSerialization.data(withJSONObject: entry))
        }
        func service(_ front: Data, status: Int = 200, back: Data? = nil) -> EagleWallpaperShareService {
            let back = back ?? background
            return EagleWallpaperShareService(requestData: { request in
                precondition(request.timeoutInterval == 30)
                let data = request.url!.path.contains("/foreground/") ? front : back
                return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }, outputDirectory: { folder })
        }
        let prepared = try await service(foreground).prepare(wallpaper(foregroundData: foreground))
        precondition(prepared.lastPathComponent == "share-test.png")
        let composite = try Data(contentsOf: prepared)
        precondition(UIImage(data: composite)?.size == size && composite != background)
        let plain = try await service(foreground).prepare(wallpaper())
        let plainData = try Data(contentsOf: plain)
        precondition(plainData == background)

        let invalidCases: [(EagleWallpaperShareService, EagleWallpaper)] = [
            (service(foreground, status: 503), try wallpaper()),
            (service(foreground, back: Data([0, 1])), try wallpaper()),
            (service(foreground), try wallpaper(foregroundData: foreground, hash: String(repeating: "0", count: 64))),
            (service(wrongSize), try wallpaper(foregroundData: wrongSize)),
            (service(Data([1])), try wallpaper(foregroundData: foreground)),
        ]
        for (transport, entry) in invalidCases {
            do {
                _ = try await transport.prepare(entry)
                fatalError("Accepted invalid sharing data")
            } catch EagleWallpaperError.invalidResponse {}
            let preserved = try Data(contentsOf: plain)
            precondition(preserved == plainData)
        }
        print("PASS: image composition, plain export, HTTP/PNG/hash/dimension rejection and previous export preservation")
    }
}
