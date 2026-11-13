import Foundation
import CryptoKit

/// Verifies passcode gallery bytes after transport, before preview or installation.
nonisolated enum EaglePasscodeGalleryPayload {
    static func previewHTML(
        _ data: Data,
        statusCode: Int?,
        expectedBytes: Int,
        expectedSHA: String
    ) throws -> String {
        guard statusCode == 200,
              data.count == expectedBytes, data.count <= 512 * 1024,
              Data(SHA256.hash(data: data)).map({ String(format: "%02x", $0) }).joined() == expectedSHA.lowercased(),
              let html = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return html
    }

    static func validatePackage(
        _ data: Data,
        expectedBytes: Int,
        expectedSHA: String
    ) throws {
        guard data.count == expectedBytes,
              data.count <= 50 * 1024 * 1024,
              Data(SHA256.hash(data: data)).map({ String(format: "%02x", $0) }).joined() == expectedSHA.lowercased() else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}
