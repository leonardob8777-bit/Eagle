import Foundation

nonisolated enum EagleWallpaperFavorites {
    static let storageKey = "eagle.wallpapers.favoriteIDs"

    static func toggled(_ id: String, in value: String) -> (json: String, isFavorite: Bool) {
        var identifiers = decode(value)
        let inserted = identifiers.insert(id).inserted
        if !inserted {
            identifiers.remove(id)
        }
        return (encode(identifiers), inserted)
    }

    static func decode(_ value: String) -> Set<String> {
        guard let data = value.data(using: .utf8),
              let identifiers = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(identifiers)
    }

    static func encode(_ identifiers: Set<String>) -> String {
        guard let data = try? JSONEncoder().encode(identifiers.sorted()),
              let value = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return value
    }
}
