import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Holds the Wallet artwork transaction across Styles' asynchronous preparation
/// and CardView's direct writes. The token belongs to one operation only.
@MainActor
final class EagleWalletCardOperationGate {
    static let shared = EagleWalletCardOperationGate()

    private var activeToken: UUID?
    var isBusy: Bool { activeToken != nil }

    private init() {}

    func begin() -> UUID? {
        guard activeToken == nil else { return nil }
        let token = UUID()
        activeToken = token
        return token
    }

    func end(_ token: UUID) {
        guard activeToken == token else { return }
        activeToken = nil
    }

    static var busyMessage: String {
        EagleLocalization.text(
            en: "Another card design change is in progress. Wait for it to finish and try again.",
            es: "Hay otro cambio de diseño de tarjeta en curso. Espera a que termine e inténtalo de nuevo."
        )
    }
}

/// Decode only the dimensions needed for a Wallet card. A small compressed
/// file can otherwise expand into a very large bitmap before PNG encoding.
nonisolated enum EagleWalletCardArtworkDecoder {
    static let maximumDimension = 2048
    static let maximumSourcePixels: Int64 = 100_000_000
    static let maximumPhotoFileBytes = 128 * 1024 * 1024

    static func decode(
        _ data: Data,
        maximumDimension: Int = maximumDimension,
        maximumSourcePixels: Int64 = maximumSourcePixels
    ) -> CGImage? {
        guard !data.isEmpty, data.count <= EagleWalletCardImportReader.maximumSize,
              maximumDimension > 0, maximumSourcePixels > 0,
              let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
              ) else { return nil }
        return decode(source: source, maximumDimension: maximumDimension,
                      maximumSourcePixels: maximumSourcePixels)
    }

    private static func decode(
        source: CGImageSource, maximumDimension: Int,
        maximumSourcePixels: Int64
    ) -> CGImage? {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              Int64(width) <= maximumSourcePixels / Int64(height) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumDimension
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              max(image.width, image.height) <= maximumDimension else { return nil }
        return image
    }

    static func acceptsEncodedArtwork(_ data: Data) -> Bool {
        !data.isEmpty && data.count <= EagleWalletCardImportReader.maximumSize
    }

    /// Wallet may already contain artwork larger than Eagle's write limit.
    /// Preview it from the file at a bounded size without decoding a full
    /// resolution UIImage or loading its compressed bytes into Data.
    static func previewFile(_ url: URL, maximumDimension: Int = 640) -> CGImage? {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
              ]), values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0,
              size <= maximumPhotoFileBytes,
              let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
              ) else { return nil }
        return decode(source: source, maximumDimension: maximumDimension,
                      maximumSourcePixels: maximumSourcePixels)
    }

    /// PHPicker's file URL is valid only inside its completion handler. ImageIO
    /// downsamples from that URL; the original is never loaded into a Data.
    static func preparePhotoFile(_ url: URL) -> EagleWalletCardImportReader.Result {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
              ]), values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0 else { return .unreadable }
        guard size <= maximumPhotoFileBytes else { return .tooLarge }
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
        ) else { return .unreadable }
        // A detailed RGBA photo can exceed the Card readback limit even at
        // 2048 pixels. Retry from the source URL at smaller sizes instead of
        // rejecting a valid selection or retaining each encoded attempt.
        for dimension in [maximumDimension, 1024, 512, 202] {
            guard let image = decode(source: source, maximumDimension: dimension,
                                     maximumSourcePixels: maximumSourcePixels) else { return .unreadable }
            let encoded = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                encoded, UTType.png.identifier as CFString, 1, nil
            ) else { return .unreadable }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return .unreadable }
            let data = encoded as Data
            if acceptsEncodedArtwork(data) { return .loaded(data) }
        }
        return .tooLarge
    }
}

/// Read a copied document-picker file without allowing an oversized import to
/// allocate an unbounded Data value before CardView can validate the image.
nonisolated enum EagleWalletCardImportReader {
    enum Result: Sendable {
        case loaded(Data)
        case tooLarge
        case unreadable
    }

    static let maximumSize = 16 * 1024 * 1024

    static func read(_ url: URL, maximumSize: Int = maximumSize) -> Result {
        guard maximumSize > 0 else { return .unreadable }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unreadable }
        defer { try? handle.close() }

        var data = Data()
        do {
            while true {
                let remaining = maximumSize - data.count
                let chunk = try handle.read(upToCount: min(64 * 1024, remaining + 1))
                guard let chunk, !chunk.isEmpty else { break }
                data.append(chunk)
                if data.count > maximumSize { return .tooLarge }
            }
        } catch {
            return .unreadable
        }
        return data.isEmpty ? .unreadable : .loaded(data)
    }
}

/// A picker can finish after another card has been selected or Wallet has
/// changed. Only the current request for the same artwork may continue.
enum EagleWalletCardPickerAdmission {
    enum Decision: Equatable {
        case stale
        case unavailable
        case ready
    }

    static func evaluate(
        receivedRequestID: UUID, activeRequestID: UUID?,
        selected: EagleWalletCard?, current: [EagleWalletCard],
        sandboxReady: Bool
    ) -> Decision {
        guard receivedRequestID == activeRequestID else { return .stale }
        guard let selected, EagleWalletCardMutationAdmission.allows(
            selected: selected, current: current, sandboxReady: sandboxReady
        ) else { return .unavailable }
        return .ready
    }
}

/// A Wallet card discovered before access changed may no longer name the same
/// artwork. Every Card mutation rechecks this at the moment it starts.
enum EagleWalletCardMutationAdmission {
    static func allows(
        selected: EagleWalletCard, current: [EagleWalletCard], sandboxReady: Bool
    ) -> Bool {
        sandboxReady && current.contains(where: {
            $0.id == selected.id && $0.imgpath == selected.imgpath &&
                $0.bgfilename == selected.bgfilename
        })
    }
}

/// A scan finishing after Prepare is lost cannot publish an old card list.
enum EagleWalletCardScanAdmission {
    static func accepts(
        receivedRequestID: UUID, activeRequestID: UUID, sandboxReady: Bool
    ) -> Bool {
        sandboxReady && receivedRequestID == activeRequestID
    }
}

/// Map only the card bundle's extension. Changing every "pkpass" component in
/// an ancestor can select an unrelated folder for cache deletion.
enum EagleWalletCardCachePath {
    static func path(for cardDirectory: String) -> String {
        let url = URL(fileURLWithPath: cardDirectory, isDirectory: true)
        if url.pathExtension.lowercased() == "pkpass" {
            return url.deletingPathExtension().appendingPathExtension("cache").path
        }
        return cardDirectory + ".cache"
    }
}
