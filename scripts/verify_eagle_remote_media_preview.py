#!/usr/bin/env python3
"""Check the owned media view against public Eagle and the gallery composition."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import APP_SOURCE_DIRECTORY, app_source_path
from verify_eagle_core_module_build import declaration

PUBLIC_COMMIT = "823ab22c60ac6289314577034085784b8fdc24a4"
PUBLIC_VIEW_PATH = "lara/views/new/LaraRemoteMediaPreview.swift"
GALLERY_PATH = app_source_path("views/new/EagleGalleryMediaPreview.swift")
OWNED_PATH = app_source_path("EagleAdapters/EagleRemoteMediaPreview.swift")
EXPECTED_COMPOSITION = '''import SwiftUI

typealias EagleGalleryMediaPreview = EagleRemoteMediaPreview<EagleRainbowSpinner, EagleGalleryPresentationMotion>

extension EagleRemoteMediaPreview where LoadingIndicator == EagleRainbowSpinner, ImageMotion == EagleGalleryPresentationMotion {
    init(
        url: URL?,
        animated: Bool = false,
        contentMode: ContentMode = .fill,
        showsRetry: Bool = true,
        compactPlaceholder: Bool = false,
        thumbnail: Bool = false,
        background: Color = Color(uiColor: .tertiarySystemFill),
        presentationMotion: Bool = false,
        onReady: ((Bool) -> Void)? = nil
    ) {
        self.init(
            url: url,
            animated: animated,
            contentMode: contentMode,
            showsRetry: showsRetry,
            compactPlaceholder: compactPlaceholder,
            thumbnail: thumbnail,
            background: background,
            presentationMotion: presentationMotion,
            onReady: onReady,
            loadingIndicator: { EagleRainbowSpinner(size: 22) },
            imageMotion: { EagleGalleryPresentationMotion(active: $0) },
            localizedText: { en, es in EagleLocalization.text(en: en, es: es) }
        )
    }
}
'''


def replace_counted(source, old, new, count=1):
    assert source.count(old) == count, f"Preview projection changed: {old}"
    return source.replace(old, new)


def expected_preview(public):
    old_loader = declaration(public, "@MainActor\nprivate final class LaraRemoteMediaLoader:")
    source = replace_counted(public, old_loader + "\n\n", "")
    for old, new, count in (
        ("import ImageIO\n", "", 1),
        ("LaraRemoteMediaLoader", "EagleRemoteMediaLoader", 2),
        ("LaraMediaPreviewsEnabledKey", "EagleMediaPreviewsEnabledKey", 3),
        ("laraMediaPreviewsEnabled", "eagleMediaPreviewsEnabled", 2),
        ("struct LaraRemoteMediaPreview: View {",
         "struct EagleRemoteMediaPreview<LoadingIndicator: View, ImageMotion: ViewModifier>: View {", 1),
        ("LaraAnimatedDataView", "EagleAnimatedMediaView", 2),
        ("    var onReady: ((Bool) -> Void)? = nil\n",
         "    var onReady: ((Bool) -> Void)? = nil\n\n"
         "    let loadingIndicator: () -> LoadingIndicator\n"
         "    let imageMotion: (Bool) -> ImageMotion\n"
         "    let localizedText: (String, String) -> String\n", 1),
        ("                .eagleGalleryPresentationMotion(\n"
         "                    active: presentationMotion && shouldLoad\n"
         "                )",
         "                .modifier(imageMotion(presentationMotion && shouldLoad))", 1),
        ("EagleRainbowSpinner(size: 22)", "loadingIndicator()", 1),
        ('LaraL10n.text(en: "Loading preview…", es: "Cargando vista previa…")',
         'localizedText("Loading preview…", "Cargando vista previa…")', 1),
        ('LaraL10n.text(en: "Preview unavailable", es: "Vista previa no disponible")',
         'localizedText("Preview unavailable", "Vista previa no disponible")', 1),
        ('LaraL10n.text(en: "Try again", es: "Intentar de nuevo")',
         'localizedText("Try again", "Intentar de nuevo")', 1),
    ):
        source = replace_counted(source, old, new, count)
    return source


def without_grid_thumbnail(preview):
    """Project the new grid-only decode path out of the public view comparison."""
    for current, previous in (
        ("    var thumbnail = false\n", ""),
        ('''                case .loadedThumbnail(let image, _):
                    Image(uiImage: UIImage(cgImage: image))
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .modifier(imageMotion(presentationMotion && shouldLoad))
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
''', ""),
        (r'.task(id: "\(url?.absoluteString ?? "missing")-\(retryID)-\(shouldLoad)-\(thumbnail)")',
         r'.task(id: "\(url?.absoluteString ?? "missing")-\(retryID)-\(shouldLoad)")'),
        ('''            await loader.load(
                url, profile: thumbnail ? .thumbnail : .full, forceRefresh: retryID > 0
            )''', "            await loader.load(url, forceRefresh: retryID > 0)"),
        ('''            switch loader.state {
            case .loaded, .loadedThumbnail:
                onReady?(true)
            case .loading, .failed:
                onReady?(false)
            }''', '''            if case .loaded = loader.state {
                onReady?(true)
            } else {
                onReady?(false)
            }'''),
        ("        case .loaded, .loadedThumbnail: return 1", "        case .loaded: return 1"),
    ):
        preview = replace_counted(preview, current, previous)
    return preview


def verify_sources(repo, public=None):
    if public is None:
        public = subprocess.run(
            ["git", "show", f"{PUBLIC_COMMIT}:{PUBLIC_VIEW_PATH}"],
            cwd=repo, check=True, capture_output=True, text=True, timeout=55,
        ).stdout
    owned = (repo / OWNED_PATH).read_text()
    composition = (repo / GALLERY_PATH).read_text()
    assert without_grid_thumbnail(owned) == expected_preview(public), (
        "Full preview rendering/lifecycle differs from public projection"
    )
    assert composition == EXPECTED_COMPOSITION, "Preview defaults or dependency binding changed"
    # The Dock wall draws its own frames, each decoded no wider than its tile, so none is held at full size.
    grid = (repo / app_source_path("views/new/DockGalleryView.swift")).read_text()
    assert "theme: theme, pixels: Int((proxy.size.width * UIScreen.main.scale).rounded(.up)), playing: !isApplying" in grid
    art = (repo / app_source_path("views/new/EagleGalleryArt.swift")).read_text()
    assert "kCGImageSourceThumbnailMaxPixelSize: self.pixels" in art and "[kCGImageSourceShouldCache: false]" in art
    shell = (repo / app_source_path("views/new/EagleAppShellView.swift")).read_text()
    for section in ("access", "customize"):
        assert shell.count(
            f".environment(\\.eagleMediaPreviewsEnabled, selectedSection == .{section})"
        ) == 1
    for path in (repo / APP_SOURCE_DIRECTORY).rglob("*.swift"):
        source = path.read_text()
        assert "LaraRemoteMediaPreview" not in source and "laraMediaPreviewsEnabled" not in source, path
    assert all(name not in owned for name in (
        "Lara", "lara", "laramgr", "EagleAccessManager", "RemoteCall", "DarkSword", "AnyView",
        "EagleRainbowSpinner", "EagleGalleryPresentationMotion",
    )), "Owned view depends on app-specific presentation or native services"
    return owned, composition


def verify_environment(owned):
    # Exercise the production key without mounting a view or networking.
    fixture = "import SwiftUI\n\n" + "\n\n".join((
        declaration(owned, "private struct EagleMediaPreviewsEnabledKey:"),
        declaration(owned, "extension EnvironmentValues {"),
    )) + r'''
@main struct MediaEnvironmentChecks {
    @MainActor static func main() {
        var values = EnvironmentValues()
        precondition(values.eagleMediaPreviewsEnabled)
        values.eagleMediaPreviewsEnabled = false
        precondition(!values.eagleMediaPreviewsEnabled)
        var copy = values
        copy.eagleMediaPreviewsEnabled = true
        precondition(copy.eagleMediaPreviewsEnabled && !values.eagleMediaPreviewsEnabled)
        print("PASS: default, override and copied preview environment values")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-media-environment-") as directory:
        work = Path(directory)
        source = work / "EnvironmentChecks.swift"
        source.write_text(fixture)
        binary = work / "environment-checks"
        subprocess.run([
            "xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library",
            "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors",
            str(source), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=55)


def main():
    repo = Path(__file__).resolve().parents[1]
    owned, _ = verify_sources(repo)
    print("PASS: complete public preview/animated-renderer projection and gallery composition and active tab wiring", flush=True)
    verify_environment(owned)


if __name__ == "__main__":
    main()
