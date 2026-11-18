#!/usr/bin/env python3
"""Compare the production wallpaper collection with the previous screen logic."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

repo = Path(__file__).resolve().parents[1]
historic_view_path = "lara/views/wallpapers/WallpaperGalleryView.swift"
view_path = app_source_path("views/wallpapers/WallpaperGalleryView.swift")
previous = subprocess.check_output(["git", "show", f"8732bfe:{historic_view_path}"], cwd=repo, text=True)
body = declaration(previous, "private var displayedItems:")
bridge = r"""private var displayedItems: [EagleWallpaper] {
        EagleWallpaperCollection.visible(
            gallery.wallpapers,
            matchingWallpaperID: matchingWallpaperID,
            showsFavoritesOnly: showsFavoritesOnly,
            favoriteIDsJSON: favoriteIDsJSON,
            searchText: searchText,
            sort: { likes.sortedByLikes($0, .wallpaper, id: \.id) }
        )
    }"""
assert declaration((repo / view_path).read_text(), "private var displayedItems:") == bridge
signature = """static func reference(
        _ wallpapers: [EagleWallpaper], matchingWallpaperID: String?,
        showsFavoritesOnly: Bool, favoriteIDsJSON: String, searchText: String,
        sort: ([EagleWallpaper]) -> [EagleWallpaper]
    ) -> [EagleWallpaper]"""
reference = body.replace("private var displayedItems: [EagleWallpaper]", signature, 1).replace(
    "gallery.wallpapers.filter", "wallpapers.filter"
).replace("likes.sortedByLikes(items, .wallpaper, id: \\.id)", "sort(items)")
fixture = r"""
import Foundation

@main struct Checks {
    @MainActor static func main() throws {
        func item(_ id: String, listed: Bool = true, minimumIOS: Int = 0) throws -> EagleWallpaper {
            let entry: [String: Any] = [
                "id": id, "name": "Red " + id, "authors": "Artist", "description": "Soft blue",
                "names": Dictionary(uniqueKeysWithValues: EagleLanguage.allCases.map { ($0.rawValue, "Display-only") }),
                "listed": listed, "minimumIOSMajor": minimumIOS,
                "url": "package.tendies", "preview": "preview.png", "sha256": "fixture", "byteCount": 1,
            ]
            return try JSONDecoder().decode(EagleWallpaper.self, from: JSONSerialization.data(withJSONObject: entry))
        }
        let items = try [item("one"), item("two"), item("paired", listed: false), item("future", minimumIOS: 999)]
        var scenarios = 0
        for matching in [nil, "one", "paired", "future", "missing"] as [String?] {
            for favoritesOnly in [false, true] {
                for favorites in ["[]", "[\"one\",\"paired\"]", "invalid"] {
                    for search in ["", "RED", "blue", "display-only", "artist", "missing", " Red ", " "] {
                        for reversed in [false, true] {
                            var oldInputs: [[String]] = []
                            var newInputs: [[String]] = []
                            let expected = reference(items, matchingWallpaperID: matching,
                                showsFavoritesOnly: favoritesOnly, favoriteIDsJSON: favorites, searchText: search,
                                sort: { values in oldInputs.append(values.map(\.id)); return reversed ? Array(values.reversed()) : values })
                            let actual = EagleWallpaperCollection.visible(items, matchingWallpaperID: matching,
                                showsFavoritesOnly: favoritesOnly, favoriteIDsJSON: favorites, searchText: search,
                                sort: { values in newInputs.append(values.map(\.id)); return reversed ? Array(values.reversed()) : values })
                            precondition(expected == actual && oldInputs == newInputs && newInputs.count == 1)
                            scenarios += 1
                        }
                    }
                }
            }
        }
        let companion = EagleWallpaperCollection.visible(items, matchingWallpaperID: "paired",
            showsFavoritesOnly: false, favoriteIDsJSON: "[]", searchText: "", sort: { $0 })
        precondition(companion.map(\.id) == ["paired"])
        let normal = EagleWallpaperCollection.visible(items, matchingWallpaperID: nil,
            showsFavoritesOnly: false, favoriteIDsJSON: "[]", searchText: "", sort: { $0 })
        precondition(normal.map(\.id) == ["one", "two"])
        let added = EagleWallpaperFavorites.toggled("one", in: #"["two","two"]"#)
        precondition(added.isFavorite && added.json == #"["one","two"]"#)
        let removed = EagleWallpaperFavorites.toggled("one", in: added.json)
        precondition(!removed.isFavorite && removed.json == #"["two"]"#)
        let recovered = EagleWallpaperFavorites.toggled("paired", in: "invalid")
        precondition(recovered.isFavorite && recovered.json == #"["paired"]"#)
        print("PASS: \(scenarios) collection scenarios, compatible and companion items, favorite decoding, search and sort ordering")
        print("PASS: favorite addition, removal, and recovery from malformed storage")
    }
"""
fixture += "\n    @MainActor " + reference + "\n}\n"
with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-collection-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(fixture)
    binary = folder / "verify"
    sources = [
        app_source_path("EagleCore/Localization/EagleLocalization.swift"),
        app_source_path("EagleCore/Wallpapers/EagleWallpaper.swift"),
        app_source_path("EagleCore/Wallpapers/EagleWallpaperFavorites.swift"),
        app_source_path("EagleCore/Wallpapers/EagleWallpaperCollection.swift"),
    ]
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *[str(repo / path) for path in sources], str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
