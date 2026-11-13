import Combine
import Foundation

@MainActor
final class EagleCompositionStore: ObservableObject {
    static let shared = EagleCompositionStore(
        applicationSupportDirectory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    )

    @Published private(set) var matches: [EagleSavedComposition]
    private let storageURL: URL

    init(applicationSupportDirectory: URL) {
        let directory = applicationSupportDirectory.appendingPathComponent("LaraMatches", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        storageURL = directory.appendingPathComponent("Matches.plist")

        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? PropertyListDecoder().decode([EagleSavedComposition].self, from: data) {
            matches = decoded
        } else {
            matches = []
        }
    }

    func save(_ composition: EagleSavedComposition) throws {
        var updated = matches
        updated.insert(composition, at: 0)
        try persist(Array(updated.prefix(8)))
    }

    func delete(_ composition: EagleSavedComposition) throws {
        try persist(matches.filter { $0.id != composition.id })
    }

    private func persist(_ updated: [EagleSavedComposition]) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(updated).write(to: storageURL, options: .atomic)
        matches = updated
    }
}
