#!/usr/bin/env python3
"""Test the production Island Gallery models/selection helpers, without native writes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
source = (repo / app_source_path("views/new/IslandGalleryPresentation.swift")).read_text()
assert "IslandGalleryScene" not in source
assert "presentationPicker" not in source
assert "collectionIntro" not in source
assert "Small Island" not in source
assert "A preview of the look" not in source
# It opens on the most liked, once its themes and their order are here, and only the first time.
assert source.count("openOnMostLiked()") == 3
assert ".onChange(of: canOpen) { _ in openOnMostLiked() }" in source
assert "restoreSelection()\n            openOnMostLiked()" in source
filter_model = (repo / app_source_path("EagleCore/IslandGallery/EagleIslandGalleryFilter.swift")).read_text()
assert 'case .still: return "Static"' in filter_model


def declaration(marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


style = (repo / app_source_path("views/new/IslandGalleryView.swift")).read_text()
model = (repo / app_source_path("EagleCore/IslandGallery/EagleIslandGalleryCatalog.swift")).read_text() + "\n" + (repo / app_source_path("views/new/IslandLiveMedia.swift")).read_text().split("/// An isolated,")[0]
types = (repo / app_source_path("EagleCore/IslandGallery/EagleIslandGalleryFavorites.swift")).read_text() + "\n" + filter_model + "\n" + source.split("struct IslandGalleryView: View")[0]
types = (repo / app_source_path("EagleCore/IslandGallery/EagleIslandGallerySelection.swift")).read_text() + "\n" + types
types = "\n".join((repo / app_source_path(f"EagleCore/IslandGallery/EagleIslandGallery{name}.swift")).read_text()
                  for name in ("Collection", "Recovery")) + "\n" + types
helpers = "\n".join(declaration(marker) for marker in [
    "private var artworks:", "private var favorites:", "private var visibleArtworks:",
    "private var selected:", "private var activeArtwork:",
    "private var hasRetiredIslandStyle:", "private var hasVerifiedIslandSession:",
    "private func isActive(",
    "private var selectionIndex:", "private var selectionController:", "private func toggleFavorite(", "private func select(",
    "private func selectFilter(", "private func synchronizeSelection(",
    "private func restoreSelection(", "private var hasThemes:", "private var canOpen:", "private func openOnMostLiked(", "private func step(",
])
stub = r'''
enum EagleLocalization { static func text(en: String, es: String) -> String { es } }
// Unranked offline fixture unless a check says what is most liked; no network or preference writes.
struct EagleLikes {
    enum Kind { case island }
    static let shared = Self()
    var settled = true
    var most: String?
    func isSettled(_ kind: Kind) -> Bool { settled }
    func sortedByLikes<T>(_ items: [T], _ kind: Kind, id: (T) -> String) -> [T] {
        items.filter { id($0) == most } + items.filter { id($0) != most }
    }
    func setLiked(_ kind: Kind, _ id: String, liked: Bool) {}
}
enum IslandLiveMedia {
    static let previewURL = URL(string: "https://example.test/singularity-live.gif")!
    static let posterURL = URL(string: "https://example.test/singularity-live.png")!
}
struct UISelectionFeedbackGenerator { func selectionChanged() {} }
@MainActor enum ProcessProbe { static var count = 0 }
@MainActor func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 {
    assert(String(cString: name) == "SpringBoard")
    ProcessProbe.count += 1
    return 42
}
struct EagleDynamicIslandCompatibility {
    static let current = Self()
    let modelIdentifier = "iPhone15,2"
}
enum EagleSpringBoardEffectIdentity {
    enum Surface { case island, dock }
    static func isCurrent(storedPID: Int, currentPID: Int32,
                          version: OperatingSystemVersion,
                          surface: Surface, modelIdentifier: String) -> Bool {
        assert(surface == .island && modelIdentifier == "iPhone15,2")
        return storedPID == Int(currentPID) && storedPID > 0
    }
}
@MainActor final class Harness {
    var likes = EagleLikes.shared
    var selectedRaw = IslandGalleryStyle.starlight.rawValue
    var selectedID = ""
    var favoritesJSON = "[]"
    var activeFlagsRaw = 0
    var activeSpringBoardPID = 42
    var activeIslandModeRaw = 0
    var activeLiveID = "singularity-live"
    var liveThemes: [IslandLiveTheme] = []
    var filter: IslandGalleryFilter = .all
    enum Status { case idle, failed }
    var catalogStatus = Status.idle
    var waitedEnough = false
    var opened = false
    var search = ""
    var applying = false
    var rememberedSelections: [IslandGalleryFilter: String] = [:]
'''
tests = r'''
    static func verify() throws {
        let catalog = try JSONDecoder().decode(IslandLiveCatalog.self,
            from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        assert(catalog.isSupported)
        let h = Harness()
        assert(IslandGalleryFilter.still.title == "Static")
        assert(IslandGalleryFilter.favorites.title == "Saves")
        h.restoreSelection()
        let lookupsBeforeInactive = ProcessProbe.count
        assert(h.activeArtwork == nil && ProcessProbe.count == lookupsBeforeInactive)
        assert(h.selectedID == "island-9")
        h.liveThemes = catalog.themes
        let liveCount = catalog.themes.filter(\.isAnimated).count
        let stillCount = catalog.themes.count - liveCount + 6
        let allCount = catalog.themes.count + 6
        assert(h.artworks.count == allCount && Set(h.artworks.map(\.id)).count == allCount)
        assert(Set(h.artworks.map(\.id)).isDisjoint(with: ["island-32", "island-33", "island-34"]))
        let retired = Harness()
        retired.selectedRaw = 32
        retired.selectedID = "island-32"
        retired.restoreSelection()
        assert(retired.selectedID == "island-9" && retired.selectedRaw == 9)
        retired.activeFlagsRaw = 1
        retired.activeIslandModeRaw = 32
        assert(retired.hasRetiredIslandStyle && retired.activeArtwork == nil)
        h.selectFilter(.live)
        assert(h.visibleArtworks.count == liveCount)
        var seen = Set<String>()
        for _ in 0..<liveCount { seen.insert(h.selected!.id); h.step(1) }
        assert(seen.count == liveCount && h.selectionIndex == 0)
        h.step(-1)
        assert(h.selectionIndex == liveCount - 1)
        let lastLive = h.selected!
        h.selectFilter(.still)
        assert(h.visibleArtworks.count == stillCount)
        h.step(3)
        let still = h.selected!
        h.selectFilter(.live)
        assert(h.selectedID == lastLive.id && h.selectedRaw == 36)
        h.selectFilter(.still)
        assert(h.selectedID == still.id && h.selectedRaw == still.style.rawValue)
        h.toggleFavorite(still)
        h.toggleFavorite(lastLive)
        h.selectFilter(.favorites)
        assert(h.visibleArtworks.count == 2)
        let saved = Harness()
        saved.liveThemes = catalog.themes
        saved.favoritesJSON = h.favoritesJSON
        saved.selectFilter(.favorites)
        assert(Set(saved.visibleArtworks.map(\.id)) == [still.id, lastLive.id])
        h.toggleFavorite(still)
        h.synchronizeSelection() // The view's onChange observer.
        assert(h.selected?.id == lastLive.id)
        h.toggleFavorite(lastLive)
        h.synchronizeSelection()
        assert(h.visibleArtworks.isEmpty && h.selected == nil)
        h.step(1)
        h.selectFilter(.all)
        h.search = "  BLUE-FLAME  "
        h.synchronizeSelection()
        assert(h.visibleArtworks.count == 1 && h.selected?.id == "blue-flame")
        h.search = "no-such-island-style"
        h.synchronizeSelection()
        assert(h.selected == nil)
        h.search = ""
        h.synchronizeSelection()
        assert(h.selected?.id == "blue-flame")
        h.activeFlagsRaw = 1
        h.activeIslandModeRaw = 36
        h.activeLiveID = "blue-flame"
        assert(h.artworks.filter(h.isActive).map(\.id) == ["blue-flame"])
        h.applying = true
        let selectedBefore = h.selectedID
        let favoritesBefore = h.favoritesJSON
        h.step(1)
        h.selectFilter(.still)
        h.toggleFavorite(lastLive)
        assert(h.selectedID == selectedBefore && h.filter == .all && h.favoritesJSON == favoritesBefore)
        h.applying = false
        h.favoritesJSON = "invalid"
        assert(h.favorites.isEmpty)
        let restored = Harness()
        restored.activeFlagsRaw = 1
        restored.activeIslandModeRaw = 36
        restored.activeLiveID = "blue-flame"
        restored.restoreSelection()
        assert(restored.selectedID == "blue-flame") // Before remote catalog arrives.
        restored.liveThemes = catalog.themes
        restored.synchronizeSelection()
        assert(restored.selected?.id == "blue-flame")
        restored.liveThemes = []
        restored.synchronizeSelection()
        assert(restored.selected != nil) // Built-in art remains usable offline.
        // Nothing is chosen until the themes and their order are here.
        let late = Harness()
        late.filter = .still
        late.selectedID = "blue-flame"
        late.likes.settled = false
        late.likes.most = "singularity-live"
        late.restoreSelection()
        late.openOnMostLiked()
        assert(!late.opened && late.filter == .still && late.selectedID == "blue-flame")
        late.liveThemes = catalog.themes
        late.openOnMostLiked()
        assert(!late.opened)
        // Then it opens on the most liked of all, in its category, whatever was seen the last time.
        late.likes.settled = true
        late.openOnMostLiked()
        late.synchronizeSelection()
        assert(late.opened && late.filter == .live && late.selected?.id == "singularity-live")
        assert(late.selectedRaw == late.selected?.style.rawValue)
        // From there on it does not move by itself: neither another order nor another catalog changes it.
        late.likes.most = "blue-flame"
        late.openOnMostLiked()
        late.synchronizeSelection()
        assert(late.selected?.id == "singularity-live")
        late.selectFilter(.still)
        late.openOnMostLiked()
        assert(late.filter == .still)
        // Without the catalog it opens on Eagle's own styles: when it fails, or when it does not answer.
        for reason in 0..<2 {
            let offline = Harness()
            offline.filter = .still
            offline.restoreSelection()
            offline.openOnMostLiked()
            assert(!offline.opened)
            if reason == 0 { offline.catalogStatus = .failed } else { offline.waitedEnough = true }
            offline.openOnMostLiked()
            assert(offline.opened && offline.filter == .still && offline.selected != nil)
        }
        print("PASS: \(allCount) unique styles; \(liveCount) Live; \(stillCount) static; carousel wraparound; category memory; saved/removable favorites; empty/search states; unique active identity; operation lock; opens once on the most liked; offline fallback")
    }
}
@main struct SelectionChecks {
    @MainActor static func main() throws { try Harness.verify() }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-island-selection-") as temporary:
    path = Path(temporary) / "Selection.swift"
    path.write_text((style + model + types + stub + helpers + tests).replace("import UIKit\n", ""))
    binary = Path(temporary) / "verify"
    subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", "-swift-version", "5", "-parse-as-library",
                    str(path), "-o", str(binary)], check=True)
    # An isolated worktree may be far from the sibling Eagle-Gallery checkout.
    common_git = Path(subprocess.check_output(
        ["git", "rev-parse", "--path-format=absolute", "--git-common-dir"],
        cwd=repo, text=True
    ).strip())
    candidates = (repo.parent, *common_git.parents)
    catalog = next((base / "Eagle-Gallery/catalogs/island-gallery-v1.json"
                    for base in candidates
                    if (base / "Eagle-Gallery/catalogs/island-gallery-v1.json").is_file()), None)
    assert catalog is not None, "Eagle-Gallery catalog checkout not found"
    subprocess.run([str(binary), str(catalog)], check=True)
