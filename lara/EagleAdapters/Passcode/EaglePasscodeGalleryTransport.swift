import Foundation

/// Replaceable network calls for passcode catalogs, previews and packages.
nonisolated struct EaglePasscodeGalleryTransport {
    let requestData: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    let urlData: @Sendable (URL) async throws -> (Data, URLResponse)

    static let live = EaglePasscodeGalleryTransport(
        requestData: { try await URLSession.shared.data(for: $0) },
        urlData: { try await URLSession.shared.data(from: $0) }
    )
}
