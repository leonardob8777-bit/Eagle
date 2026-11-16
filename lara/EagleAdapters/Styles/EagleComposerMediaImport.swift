import CoreTransferable
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
enum EagleComposerMediaImport {
    static func load(_ item: PhotosPickerItem) async throws -> EagleComposerAnalysis {
        try await load(
            contentTypes: item.supportedContentTypes,
            imageData: { try await item.loadTransferable(type: Data.self) },
            movie: { try await item.loadTransferable(type: EagleComposerMovie.self) }
        )
    }

    static func load(
        contentTypes: [UTType],
        imageData: () async throws -> Data?,
        movie: () async throws -> EagleComposerMovie?
    ) async throws -> EagleComposerAnalysis {
        if contentTypes.contains(where: { $0.conforms(to: .image) }) {
            guard let data = try await imageData(), let image = UIImage(data: data) else {
                throw EagleComposerError.unsupportedSelection
            }
            try Task.checkCancellation()
            return try EagleComposerAnalysis.analyze(image, sourceKind: .photo)
        }

        if contentTypes.contains(where: { $0.conforms(to: .movie) }),
           let imported = try await movie() {
            defer { try? FileManager.default.removeItem(at: imported.url) }
            try Task.checkCancellation()
            let frame = try await EagleComposerVideo.bestFrame(from: imported.url)
            try Task.checkCancellation()
            return try EagleComposerAnalysis.analyze(frame, sourceKind: .video)
        }

        throw EagleComposerError.unsupportedSelection
    }
}
