#!/usr/bin/env python3
"""Verify Island's typed network/cache screen flow without network/native calls."""
from pathlib import Path
import subprocess
import tempfile
from eagle_project_paths import app_source_path
from verify_eagle_dock_apply_flow import declaration, replace_once

PUBLIC = "823ab22c60ac6289314577034085784b8fdc24a4"
PUBLIC_VIEW = "lara/views/new/IslandGalleryPresentation.swift"
VIEW = app_source_path("views/new/IslandGalleryPresentation.swift")
CORE = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryLoadFlow.swift")
MARKER = "private func loadCatalog(force: Bool = false) async"
BRIDGE = '''private func loadCatalog(force: Bool = false) async {
        await EagleIslandGalleryLoadFlow.load(
            force: force,
            readLoading: { loading },
            writeLoading: { loading = $0 },
            hasCurrentThemes: { !liveThemes.isEmpty },
            fetch: { try await IslandLiveMedia.loadCatalog(force: $0) },
            writeThemes: { liveThemes = $0 },
            writeStatus: { catalogStatus = $0 },
            restoreSelection: {
                restoreSelection()
                chooseInitialFilterForSelectedArtwork()
            },
            synchronizeSelection: { synchronizeSelection() }
        )
    }'''
def original():
    repo = Path(__file__).resolve().parents[1]
    public = subprocess.check_output(["git", "show", f"{PUBLIC}:{PUBLIC_VIEW}"], cwd=repo, text=True)
    return declaration(public, MARKER)


def inline_load_flow(view):
    from verify_eagle_island_action_flow import inline_action_flow
    view = inline_action_flow(view)
    return replace_once(view, BRIDGE, original())


def verify_texts(view, core):
    assert declaration(view, MARKER) == BRIDGE, "Catalog load bridge changed"
    assert view.count('.task { await loadCatalog() }') == 1, "Initial catalog load changed"
    assert view.count('Task { await loadCatalog(force: true) }') == 2, "Refresh and retry changed"
    assert 'if catalogStatus == .cached || catalogStatus == .failed { catalogRetry }' in view
    assert 'en: "The Live collection couldn\'t be refreshed. Showing previously loaded themes."' in view
    for fragment in (
        'enum EagleIslandGalleryCatalogSource: Sendable, Equatable',
        'struct EagleIslandGalleryCatalogResult<Theme: Sendable>: Sendable',
        'enum EagleIslandGalleryLoadStatus: Sendable, Equatable',
        'fetch: @MainActor (Bool) async throws -> EagleIslandGalleryCatalogResult<Theme>',
        'guard !readLoading() else { return }',
        'defer { writeLoading(false) }',
        'let result = try await fetch(force)',
        'guard !Task.isCancelled else { return }',
        'if result.source == .network || !hasCurrentThemes()',
        'writeThemes(result.themes)',
        'restoreSelection()',
        'synchronizeSelection()',
        'writeStatus(result.source == .network ? .fresh : .cached)',
        'if !Task.isCancelled { writeStatus(.failed) }',
    ):
        assert fragment in core, f"Island load contract changed: {fragment}"


def verify_sources(repo):
    view, core = [(repo / p).read_text() for p in (VIEW, CORE)]
    verify_texts(view, core)
    mutations = [
        (0, "force: force,\n            readLoading", "force: false,\n            readLoading"),
        (0, "readLoading: { loading }", "readLoading: { false }"),
        (0, "hasCurrentThemes: { !liveThemes.isEmpty }", "hasCurrentThemes: { false }"),
        (0, "writeThemes: { liveThemes = $0 }", "writeThemes: { _ in }"),
        (0, "writeStatus: { catalogStatus = $0 }", "writeStatus: { _ in }"),
        (0, "restoreSelection: {\n                restoreSelection()\n                chooseInitialFilterForSelectedArtwork()\n            },",
         "restoreSelection: { chooseInitialFilterForSelectedArtwork() },"),
        (0, "restoreSelection: {\n                restoreSelection()\n                chooseInitialFilterForSelectedArtwork()\n            },",
         "restoreSelection: { restoreSelection() },"),
        (0, "synchronizeSelection: { synchronizeSelection() }", "synchronizeSelection: {}"),
        (0, '.task { await loadCatalog() }', '.task { await loadCatalog(force: true) }'),
        (0, 'Task { await loadCatalog(force: true) }', 'Task { await loadCatalog(force: false) }'),
        (0, 'if catalogStatus == .cached || catalogStatus == .failed { catalogRetry }', 'if catalogStatus == .failed { catalogRetry }'),
        (1, "guard !readLoading()", "guard readLoading()"),
        (1, "defer { writeLoading(false) }", "writeLoading(false)"),
        (1, "fetch(force)", "fetch(false)"),
        (1, "guard !Task.isCancelled else { return }", "// cancellation removed"),
        (1, "if result.source == .network || !hasCurrentThemes()", "if true"),
        (1, "writeStatus(result.source == .network ? .fresh : .cached)", "writeStatus(.fresh)"),
        (1, "if !Task.isCancelled { writeStatus(.failed) }", "writeStatus(.failed)"),
    ]
    for index, before, after in mutations:
        texts = [view, core]
        if before == 'Task { await loadCatalog(force: true) }':
            assert texts[index].count(before) == 2
            texts[index] = texts[index].replace(before, after, 1)
        else:
            texts[index] = replace_once(texts[index], before, after)
        try:
            verify_texts(*texts)
        except AssertionError:
            continue
        raise AssertionError(f"Accepted mutation: {before}")
    verify_texts(view + "\n// unrelated visual edit\n", core)
    print(f"PASS: typed network/cache flow, UI retry and {len(mutations)} rejected mutations", flush=True)


def main():
    repo = Path(__file__).resolve().parents[1]
    verify_sources(repo)
    fixture = (repo / "scripts/verify_eagle_island_load_flow.swift").read_text()
    with tempfile.TemporaryDirectory(prefix="eagle-island-load-flow-") as temporary:
        source = Path(temporary) / "Fixture.swift"
        source.write_text(fixture)
        for mode in ("-Onone", "-O"):
            binary = Path(temporary) / ("debug" if mode == "-Onone" else "release")
            subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                            "-warnings-as-errors", "-parse-as-library", mode, str(repo / CORE),
                            str(source), "-o", str(binary)], check=True, timeout=55)
            subprocess.run([str(binary)], check=True, timeout=55)


if __name__ == "__main__":
    main()
