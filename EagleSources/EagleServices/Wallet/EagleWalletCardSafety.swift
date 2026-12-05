import Foundation

/// Read a copied document-picker file without allowing an oversized import to
/// allocate an unbounded Data value before CardView can validate the image.
enum EagleWalletCardImportReader {
    enum Result {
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
