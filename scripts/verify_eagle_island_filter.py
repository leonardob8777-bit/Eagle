#!/usr/bin/env python3
"""Verify Island category behavior against an in-tree reference and the screen."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_dock_apply_flow import declaration, replace_once

VIEW = app_source_path("views/new/IslandGalleryPresentation.swift")
MODEL = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryFilter.swift")
REFERENCE = '''enum IslandGalleryFilter: String, CaseIterable, Identifiable {
    case all, live, still, favorites
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return EagleLocalization.text(en: "All", es: "Todo")
        case .live: return "Live"
        case .still: return "Static"
        case .favorites: return "Saves"
        }
    }
    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .live: return "play.circle"
        case .still: return "sparkles"
        case .favorites: return "heart"
        }
    }
    func includes(_ artwork: IslandGalleryArtwork, favorites: Set<String>) -> Bool {
        switch self {
        case .all: return true
        case .live: return artwork.isLive
        case .still: return !artwork.isLive
        case .favorites: return favorites.contains(artwork.id)
        }
    }
}'''
BRIDGE = '''typealias IslandGalleryFilter = EagleIslandGalleryFilter

extension EagleIslandGalleryFilter {
    var title: String {
        title(localizedText: { EagleLocalization.text(en: $0, es: $1) })
    }
    func includes(_ artwork: IslandGalleryArtwork, favorites: Set<String>) -> Bool {
        includes(isLive: artwork.isLive, artworkID: artwork.id, favorites: favorites)
    }
}'''
HEADER = '''func includes(
        isLive: @autoclosure () -> Bool,
        artworkID: @autoclosure () -> String,
        favorites: Set<String>
    ) -> Bool'''
COMMENTS = '''/// Island category metadata and inclusion rules, independent of presentation.
/// Deferred properties preserve the original per-category artwork reads.
'''


def inline_filter(view):
    from verify_eagle_island_favorites import inline_favorites
    view = inline_favorites(view)
    return replace_once(view, BRIDGE, REFERENCE)


def expected_model():
    result = REFERENCE
    for old, new in (
        ("enum IslandGalleryFilter: String, CaseIterable, Identifiable", "nonisolated enum EagleIslandGalleryFilter: String, CaseIterable, Identifiable, Sendable"),
        ("var title: String", "func title(localizedText: (String, String) -> String) -> String"),
        ('EagleLocalization.text(en: "All", es: "Todo")', 'localizedText("All", "Todo")'),
        ("func includes(_ artwork: IslandGalleryArtwork, favorites: Set<String>) -> Bool", HEADER),
        ("return artwork.isLive", "return isLive()"),
        ("return !artwork.isLive", "return !isLive()"),
        ("favorites.contains(artwork.id)", "favorites.contains(artworkID())"),
    ):
        result = replace_once(result, old, new)
    return "import Foundation\n\n" + COMMENTS + result + "\n"


def verify_texts(view, model):
    assert view.count(BRIDGE) == 1, "Island filter bridge changed"
    assert view.count('items: [IslandGalleryFilter.still, .live, .favorites].map') == 1, \
        "Island picker must show Static, Live and Saves without All"
    assert view.count('@State private var filter: IslandGalleryFilter = .still') == 1, \
        "Island picker must open on Static"
    assert model == expected_model(), "Island filter differs from the in-tree reference"


def verify_sources(repo):
    view, model = [(repo / path).read_text() for path in (VIEW, MODEL)]
    verify_texts(view, model)
    cases = (
        ("model", "case all, live, still, favorites", "case all, still, live, favorites"),
        ("model", 'return "Static"', 'return "Still"'),
        ("model", 'localizedText("All", "Todo")', 'localizedText("All", "Todos")'),
        ("model", 'return "Saves"', 'return "Favorites"'),
        ("model", 'return "heart"', 'return "star"'),
        ("model", "case .all: return true", "case .all: return false"),
        ("model", "case .live: return isLive()", "case .live: return !isLive()"),
        ("model", "case .still: return !isLive()", "case .still: return isLive()"),
        ("model", "favorites.contains(artworkID())", 'favorites.contains("singularity-live")'),
        ("model", "isLive: @autoclosure () -> Bool", "isLive: Bool"),
        ("model", "import Foundation", "import Foundation\nimport UIKit"),
        ("view", "isLive: artwork.isLive", "isLive: true"),
        ("view", "artworkID: artwork.id", 'artworkID: "other"'),
        ("view", "EagleLocalization.text(en: $0, es: $1)", "EagleLocalization.text(en: $1, es: $0)"),
        ("view", 'items: [IslandGalleryFilter.still, .live, .favorites].map',
         'items: [IslandGalleryFilter.all, .still, .live, .favorites].map'),
        ("view", '@State private var filter: IslandGalleryFilter = .still',
         '@State private var filter: IslandGalleryFilter = .all'),
    )
    for target, old, new in cases:
        changed = replace_once(view if target == "view" else model, old, new)
        try:
            verify_texts(changed if target == "view" else view, changed if target == "model" else model)
        except AssertionError:
            continue
        raise AssertionError(f"Accepted filter regression: {old}")
    verify_texts(view + "\n// unrelated visual edit\n", model)
    print(f"PASS: in-tree category reference and current bridge; {len(cases)} negative mutations rejected", flush=True)


def main():
    repo = Path(__file__).resolve().parents[1]
    verify_sources(repo)
    reference = replace_once(REFERENCE, "enum IslandGalleryFilter:", "@MainActor enum ReferenceIslandGalleryFilter:")
    fixture = "import Foundation\n" + reference + "\n" + BRIDGE + '''
@MainActor final class Recorder {
    var events: [String] = []
    var language = "en"
}
@MainActor enum EagleLocalization {
    static let recorder = Recorder()
    static func text(en: String, es: String) -> String {
        recorder.events.append("language.\\(en).\\(es)")
        return recorder.language == "es" ? es : en
    }
}
@MainActor struct IslandGalleryArtwork {
    let live: Bool
    let identifier: String
    let recorder: Recorder
    var isLive: Bool { recorder.events.append("live"); return live }
    var id: String { recorder.events.append("id"); return identifier }
}
@main struct Checks {
    static func main() async {
        let raw = ["all", "live", "still", "favorites"]
        precondition(EagleIslandGalleryFilter.allCases.map(\\.rawValue) == raw)
        precondition(ReferenceIslandGalleryFilter.allCases.map(\\.rawValue) == raw)
        // The visible picker deliberately omits the legacy All case.
        precondition([IslandGalleryFilter.still, .live, .favorites].map(\\.rawValue) == ["still", "live", "favorites"])
        for value in raw + ["", "All", "Static", "Saves", "unknown"] {
            precondition(EagleIslandGalleryFilter(rawValue: value)?.rawValue == ReferenceIslandGalleryFilter(rawValue: value)?.rawValue)
        }
        var labels = 0
        for language in ["en", "es", "en"] {
            EagleLocalization.recorder.language = language
            for old in ReferenceIslandGalleryFilter.allCases {
                let owned = EagleIslandGalleryFilter(rawValue: old.rawValue)!
                EagleLocalization.recorder.events = []
                let expected = old.title
                let events = EagleLocalization.recorder.events
                EagleLocalization.recorder.events = []
                precondition(owned.title == expected && EagleLocalization.recorder.events == events)
                precondition(events.count == (old == .all ? 1 : 0))
                precondition(owned.id == old.id && owned.icon == old.icon)
                labels += 1
            }
        }
        var cases = 0
        for identifier in ["", "island-9", "singularity-live", "blue-flame", "UNKNOWN", "á", "a\\u{301}", "🌈"] {
            let sets: [Set<String>] = [[], [identifier], ["other"], ["island-9", "singularity-live"], [identifier, "other"], ["á"]]
            for live in [false, true] {
                for favorites in sets {
                    for old in ReferenceIslandGalleryFilter.allCases {
                        let owned = EagleIslandGalleryFilter(rawValue: old.rawValue)!
                        let recorder = Recorder()
                        let artwork = IslandGalleryArtwork(live: live, identifier: identifier, recorder: recorder)
                        let expected = old.includes(artwork, favorites: favorites)
                        let reads = recorder.events
                        recorder.events = []
                        precondition(owned.includes(artwork, favorites: favorites) == expected)
                        precondition(recorder.events == reads)
                        let exactReads = old == .all ? [] : old == .favorites ? ["id"] : ["live"]
                        precondition(reads == exactReads, "Unnecessary/eager artwork reads")
                        let detached = await Task.detached { owned.includes(isLive: live, artworkID: identifier, favorites: favorites) }.value
                        precondition(detached == expected)
                        cases += 1
                    }
                }
            }
        }
        print("PASS: \\(cases) reference/owned category cases also detached, with exact per-category property reads")
        print("PASS: \\(labels) late-language/metadata checks; raw identity, picker order, invalid IDs and unchanged app bridge")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-island-filter-") as directory:
        work = Path(directory)
        source = work / "FilterChecks.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
                        str(repo / MODEL), str(source), "-o", str(binary)], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=55)


if __name__ == "__main__":
    main()
