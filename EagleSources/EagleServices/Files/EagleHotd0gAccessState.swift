import Combine
import Darwin
import Foundation

/// The user-selected FileProvider folder is a carrier for a separate file
/// access experiment. It never changes DarkSword Prepare readiness.
@MainActor
final class EagleHotd0gAccessState: ObservableObject {
    static let shared = EagleHotd0gAccessState()

    @Published private(set) var hasCarrier = false
    @Published private(set) var generation = UUID()
    @Published private(set) var message: String?
    @Published private(set) var cardProbeMessage: String?
    @Published private(set) var passcodeProbeStage: String?

    private static let maximumBookmarkBytes = 128 * 1024

    private init() {
        do {
            let file = try Self.bookmarkURL()
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            let bookmark = try EagleBoundedDownloadedData.read(
                at: file, maximumBytes: Self.maximumBookmarkBytes
            )
            try EagleHotd0gTransport.shared.setCarrier(bookmark: bookmark)
            guard EagleHotd0gTransport.shared.hasCarrier else {
                throw CocoaError(.fileReadNoPermission)
            }
            hasCarrier = true
        } catch {
            EagleHotd0gTransport.shared.clearCarrier()
            message = EagleLocalization.text(
                en: "The saved access folder could not be restored. Choose it again.",
                es: "No se pudo restaurar la carpeta de acceso guardada. Vuelve a elegirla."
            )
        }
    }

    func configure(url: URL) throws {
        try ensureNoFeatureOperation()
        guard (try url.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true,
              url.startAccessingSecurityScopedResource() else {
            throw CocoaError(.fileReadNoPermission)
        }
        defer { url.stopAccessingSecurityScopedResource() }

        let bookmark = try url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil
        )
        guard !bookmark.isEmpty, bookmark.count <= Self.maximumBookmarkBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }

        // Validate the FileProvider identifier before replacing the saved
        // carrier. A selected folder is not evidence that Card or Passcode can
        // read their exact destination; each feature performs its own probe.
        let file = try Self.bookmarkURL()
        let previous = try? EagleBoundedDownloadedData.read(
            at: file, maximumBytes: Self.maximumBookmarkBytes
        )
        let temporary = file.deletingLastPathComponent().appendingPathComponent(
            ".eagle-file-carrier-\(UUID().uuidString).tmp", isDirectory: false
        )
        try EagleHotd0gTransport.shared.setCarrier(bookmark: bookmark)
        guard EagleHotd0gTransport.shared.hasCarrier else {
            throw CocoaError(.fileReadNoPermission)
        }
        var replacedSavedBookmark = false
        do {
            try bookmark.write(to: temporary, options: .atomic)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
                 .posixPermissions: 0o600],
                ofItemAtPath: temporary.path
            )
            guard try EagleBoundedDownloadedData.read(
                at: temporary, maximumBytes: Self.maximumBookmarkBytes
            ) == bookmark else { throw CocoaError(.fileWriteUnknown) }
            let renamed = temporary.path.withCString { source in
                file.path.withCString { destination in Darwin.rename(source, destination) }
            }
            guard renamed == 0 else { throw CocoaError(.fileWriteUnknown) }
            replacedSavedBookmark = true
            guard try EagleBoundedDownloadedData.read(
                at: file, maximumBytes: Self.maximumBookmarkBytes
            ) == bookmark else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            if replacedSavedBookmark {
                if let previous {
                    do {
                        try previous.write(to: temporary, options: .atomic)
                        try FileManager.default.setAttributes(
                            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
                             .posixPermissions: 0o600],
                            ofItemAtPath: temporary.path
                        )
                        let restored = temporary.path.withCString { source in
                            file.path.withCString { destination in Darwin.rename(source, destination) }
                        }
                        guard restored == 0 else { throw CocoaError(.fileWriteUnknown) }
                    } catch {
                        try? FileManager.default.removeItem(at: temporary)
                        try? FileManager.default.removeItem(at: file)
                    }
                } else {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            let saved = try? EagleBoundedDownloadedData.read(
                at: file, maximumBytes: Self.maximumBookmarkBytes
            )
            if let previous, saved == previous,
               (try? EagleHotd0gTransport.shared.setCarrier(bookmark: previous)) != nil {
                hasCarrier = EagleHotd0gTransport.shared.hasCarrier
            } else {
                EagleHotd0gTransport.shared.clearCarrier()
                hasCarrier = false
            }
            generation = UUID()
            throw error
        }
        hasCarrier = true
        message = nil
        cardProbeMessage = nil
        passcodeProbeStage = nil
        generation = UUID()
    }

    /// Releases Eagle's grants and removes the saved carrier. The generation
    /// also invalidates every feature session bound to the previous carrier.
    func clear() throws {
        try ensureNoFeatureOperation()
        let file = try Self.bookmarkURL()
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
        EagleHotd0gTransport.shared.clearCarrier()
        hasCarrier = false
        message = nil
        cardProbeMessage = nil
        passcodeProbeStage = nil
        generation = UUID()
    }

    func record(_ error: Error) {
        message = error.localizedDescription
    }

    func clearMessage() {
        message = nil
    }

    func recordCardProbe(_ error: Error) {
        cardProbeMessage = error.localizedDescription
    }

    func clearCardProbe() {
        cardProbeMessage = nil
    }

    func recordPasscodeProbe(_ error: Error) {
        let allowedStages: Set<String> = [
            "no-inode", "scope", "resolved-path", "consume", "open",
            "timeout", "carrier-not-configured", "carrier-generation",
            "carrier-file-provider", "carrier-scope", "listing-limit"
        ]
        let stage = (error as? EagleHotd0gTransport.Failure)?.stage
        passcodeProbeStage = stage.flatMap { allowedStages.contains($0) ? $0 : nil }
            ?? "cache-check-failed"
    }

    func recordPasscodeVerified() {
        passcodeProbeStage = "file-probe-passed; visible-effect-unchecked"
    }

    func diagnosticText() -> String {
        [
            "Alternative file carrier: \(hasCarrier ? "configured" : "not configured")",
            "Card file probe: \(cardProbeMessage ?? "not verified")",
            "Passcode file probe: \(passcodeProbeStage ?? "not verified")"
        ].joined(separator: "\n")
    }

    private func ensureNoFeatureOperation() throws {
        let detail: String?
        if EagleWalletCardOperationGate.shared.isBusy {
            detail = EagleWalletCardOperationGate.busyMessage
        } else if EaglePasscodeOperationGate.shared.isBusy {
            detail = EaglePasscodeOperationGate.busyMessage
        } else {
            detail = nil
        }
        if let detail {
            throw NSError(domain: "EagleFileCarrier", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: detail])
        }
    }

    private static func bookmarkURL() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        return root.appendingPathComponent("eagle-file-carrier.bookmark", isDirectory: false)
    }
}
