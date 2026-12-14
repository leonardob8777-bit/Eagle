import CoreTransferable
import CoreGraphics
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Composer keeps a bounded snapshot until ImageIO has decoded its first frame.
/// Composer uses Eagle's existing 512 MiB movie ceiling for compressed input;
/// ImageIO decodes only a bounded thumbnail for analysis.
nonisolated struct EagleComposerPhoto: Transferable, Sendable {
    static let maximumBytes = 512 * 1_048_576

    let url: URL
    private let lease: EagleComposerImportLease

    private init(url: URL) {
        self.url = url
        lease = EagleComposerImportLease(url)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try importedCopy(from: received.file)
        }
    }

    static func importedCopy(
        from source: URL,
        in temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) throws -> Self {
        let destination = try EagleComposerDrafts.destination(
            in: temporaryDirectory, fileExtension: "img", preserving: source
        )
        do {
            try EagleBoundedDownloadedData.copyLocalFile(
                source, to: destination, maximumBytes: maximumBytes
            )
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw EagleComposerError.photoTooLarge
        }
        return Self(url: destination)
    }
}

/// Read ImageIO metadata before decoding, then cap the bitmap used by Composer.
/// The same owned snapshot supplies metadata and pixels even if Photos changes.
nonisolated enum EagleComposerPhotoDecoder {
    static let maximumDecodedDimension = 4_096
    static let maximumSourceDimension = 32_768
    static let maximumSourcePixels = 256_000_000

    @concurrent
    static func image(at url: URL) async throws -> CGImage {
        try Task.checkCancellation()
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              width <= maximumSourceDimension, height <= maximumSourceDimension,
              width <= maximumSourcePixels / height else {
            throw EagleComposerError.unsupportedSelection
        }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumDecodedDimension
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions),
              image.width > 0, image.height > 0,
              image.width <= maximumDecodedDimension,
              image.height <= maximumDecodedDimension else {
            throw EagleComposerError.unsupportedSelection
        }
        try Task.checkCancellation()
        return image
    }
}

@MainActor
enum EagleComposerMediaImport {
    static func load(_ item: PhotosPickerItem) async throws -> EagleComposerAnalysis {
        try await load(
            contentTypes: item.supportedContentTypes,
            photo: { try await item.loadTransferable(type: EagleComposerPhoto.self) },
            movie: { try await item.loadTransferable(type: EagleComposerMovie.self) }
        )
    }

    static func load(
        contentTypes: [UTType],
        photo: () async throws -> EagleComposerPhoto?,
        movie: () async throws -> EagleComposerMovie?
    ) async throws -> EagleComposerAnalysis {
        if contentTypes.contains(where: { $0.conforms(to: .image) }) {
            guard let imported = try await photo() else {
                throw EagleComposerError.unsupportedSelection
            }
            defer { withExtendedLifetime(imported) {} }
            try Task.checkCancellation()
            let image = UIImage(cgImage: try await EagleComposerPhotoDecoder.image(at: imported.url))
            return try EagleComposerAnalysis.analyze(image, sourceKind: .photo)
        }

        if contentTypes.contains(where: { $0.conforms(to: .movie) }),
           let imported = try await movie() {
            defer { withExtendedLifetime(imported) {} }
            try Task.checkCancellation()
            let frame = try await EagleComposerVideo.bestFrame(from: imported.url)
            try Task.checkCancellation()
            return try EagleComposerAnalysis.analyze(frame, sourceKind: .video)
        }

        throw EagleComposerError.unsupportedSelection
    }
}
