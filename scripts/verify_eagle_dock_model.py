#!/usr/bin/env python3
"""Check Dock's owned model against the public format and recording ports.

The screen may change independently. No native executor or access engine is
compiled or run by this fixture.
"""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_gallery_services import verify_texts as verify_store_composition


ROOT = Path(__file__).resolve().parents[1]
MODEL = ROOT / app_source_path("EagleCore/DockGallery/EagleDockGalleryTheme.swift")
CORE = ROOT / app_source_path("EagleCore/DockGallery/EagleDockGalleryCore.swift")
STORE = ROOT / app_source_path("EagleAdapters/DockGallery/EagleDockGalleryStore.swift")
VIEW = ROOT / app_source_path("views/new/DockGalleryView.swift")
EXECUTOR = ROOT / app_source_path("EagleAdapters/Access/EagleDockGalleryExecutor.swift")
SERVICES = ROOT / app_source_path("config/EagleGalleryServices.swift")
PUBLIC_COMMIT = "823ab22c60ac6289314577034085784b8fdc24a4"


def declaration(source, marker):
    assert source.count(marker) == 1, "Expected one public Dock declaration: " + marker
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def public_model():
    baseline = subprocess.check_output([
        "git", "show", f"{PUBLIC_COMMIT}:lara/views/new/DockGalleryView.swift",
    ], cwd=ROOT, text=True)
    original = declaration(baseline, "private struct RemoteDockGalleryTheme:")
    original = original.replace(
        "private struct RemoteDockGalleryTheme:",
        "nonisolated struct BaselineDockGalleryTheme:", 1,
    )
    presentation = [line for line in original.splitlines() if any(
        f"var {name}:" in line for name in ("localizedTitle", "localizedSubtitle", "color")
    )]
    assert len(presentation) == 3
    for line in presentation:
        original = original.replace(line + "\n", "", 1)
    support = declaration(baseline, "private static func isSupported(_ theme:")
    support_body = support[support.index("{") + 1:-1].replace("theme.", "")
    original = original[:-1] + "    var isSupportedPackage: Bool {" + support_body + "    }\n}"
    return original, presentation


def source_contract(model, core, store, view, executor, services, presentation):
    verify_store_composition(view, services, store)
    assert "private final class RemoteDockGalleryStore:" not in view
    assert view.count("private typealias RemoteDockGalleryTheme = EagleDockGalleryTheme") == 1
    for line in presentation:
        current_line = line.replace("LaraL10n.text(", "EagleLocalization.text(")
        assert (view + executor).count(current_line) == 1, "Dock presentation adapter changed: " + line
    for source in (model, core):
        assert [line for line in source.splitlines() if line.startswith("import ")] == ["import Foundation"]
        assert all(name not in source for name in (
            "LaraL10n", "laramgr", "EagleAccessManager", "SwiftUI", "UIKit",
            "RemoteDockGalleryTheme", "RemoteCall", "DarkSword",
        )), "Core model gained a UI, app-manager or native dependency"
    assert model.count("nonisolated struct EagleDockGalleryTheme: Decodable, Identifiable, Hashable, Sendable") == 1
    assert model.count("hasSafeCacheIdentifier &&") == 1, "Unsafe cache ID could enter a package"
    assert "width == 1146 && height == 318" in model
    assert core.count("nonisolated struct EagleDockGalleryApplyRequest: Sendable") == 1
    assert core.count("protocol EagleDockGalleryPort") == 1
    assert core.count("await port.applyRemote(request)") == 1
    assert core.count("await port.restore()") == 1


def negative_cases(sources, presentation):
    model, core, store, view, executor, services = sources
    mutations = (
        (model.replace("import Foundation", "import SwiftUI", 1), core, store, view, executor, services),
        (model.replace("hasSafeCacheIdentifier &&", "true &&", 1), core, store, view, executor, services),
        (model.replace("width == 1146", "width == 1024", 1), core, store, view, executor, services),
        (model, core.replace("await port.restore()", "EagleDockGalleryOutcome(succeeded: true, message: \"skip\")", 1), store, view, executor, services),
        (model, core, store.replace("var loading = false", "var loading = true", 1), view, executor, services),
        (model, core, store, view.replace("@StateObject private var remoteGallery", "@ObservedObject private var remoteGallery", 1), executor, services),
        (model, core, store, view, executor.replace("var localizedTitle: String", "var legacyTitle: String", 1), services),
    )
    for changed in mutations:
        assert changed != sources, "Negative fixture no longer changes production text"
        try:
            source_contract(*changed, presentation)
        except AssertionError:
            continue
        raise AssertionError("A Dock contract mutation was accepted")
    return len(mutations)


def main():
    original, presentation = public_model()
    sources = tuple(path.read_text() for path in (MODEL, CORE, STORE, VIEW, EXECUTOR, SERVICES))
    source_contract(*sources, presentation)
    rejected = negative_cases(sources, presentation)
    flags = ["-swift-version", "5", "-default-isolation", "MainActor",
             "-strict-concurrency=complete", "-warnings-as-errors"]
    subprocess.run(["swiftc", *flags, "-typecheck", str(MODEL), str(CORE)], check=True, timeout=60)
    with tempfile.TemporaryDirectory(prefix="eagle-dock-model-") as directory:
        work = Path(directory)
        reference = work / "PublicDockModel.swift"
        reference.write_text("import Foundation\n" + original)
        for runner in ("verify_eagle_dock_model.swift", "verify_eagle_core_dock.swift"):
            executable = work / runner.removesuffix(".swift")
            inputs = [str(MODEL), str(CORE), str(ROOT / "scripts" / runner)]
            if runner == "verify_eagle_dock_model.swift":
                inputs.append(str(reference))
            subprocess.run(["swiftc", *flags, "-parse-as-library", *inputs, "-o", str(executable)],
                           check=True, timeout=90)
            subprocess.run([str(executable)], check=True, timeout=30)
    print(f"PASS: owned Dock model/Store boundaries, public format parity and {rejected} rejected mutations; no native engine")


if __name__ == "__main__":
    main()
