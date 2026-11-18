import Foundation

@MainActor
enum EagleWallpaperCollection {
    static func visible(
        _ wallpapers: [EagleWallpaper],
        matchingWallpaperID: String?,
        showsFavoritesOnly: Bool,
        favoriteIDsJSON: String,
        searchText: String,
        sort: ([EagleWallpaper]) -> [EagleWallpaper]
    ) -> [EagleWallpaper] {
        var items = wallpapers.filter(\.isCompatibleWithCurrentIOS)
        if let matchingWallpaperID {
            items = items.filter { $0.id == matchingWallpaperID }
        } else {
            items = items.filter(\.listed)
        }
        if showsFavoritesOnly {
            let favoriteIDs = EagleWallpaperFavorites.decode(favoriteIDsJSON)
            items = items.filter { favoriteIDs.contains($0.id) }
        }
        // Most liked first, in every section and in search results.
        items = sort(items)
        guard !searchText.isEmpty else { return items }
        let query = searchText.lowercased()
        return items.filter {
            $0.name.lowercased().contains(query) ||
            $0.displayName.lowercased().contains(query) ||
            ($0.description ?? "").lowercased().contains(query) ||
            $0.authorLine.lowercased().contains(query)
        }
    }
}
