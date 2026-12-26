#!/usr/bin/env python3
"""Preview current home cards and release-note cards with local destinations.

Pass a booted Simulator UUID to install the UI preview, or use --compile-only
for an isolated Simulator-target compile. Preview data and navigation stay in
this separate app.
"""
from pathlib import Path
import argparse
import json
import plistlib
import shutil
import subprocess
import tempfile

from eagle_project_paths import app_source_path


VISUAL_SOURCES = (
    "EagleCore/Localization/EagleLocalization.swift",
    "EagleAdapters/Appearance/EagleVisualTheme.swift",
    "views/new/EagleSurfaceShadow.swift",
    "views/new/EaglePressableStyle.swift",
    "views/new/EagleArrival.swift",
    "views/new/EagleScrollDepth.swift",
    "views/new/EagleNewBadge.swift",
    "views/new/EagleBackdrop.swift",
    "views/new/EagleNumbers.swift",
    "views/new/EagleAuraStudioVisuals.swift",
    "views/new/EagleOptionIcons.swift",
    "views/new/EagleMarkSpinner.swift",
    "views/new/EagleLaunchSplash.swift",
)


def declaration(source, marker):
    assert source.count(marker) == 1, f"Expected one declaration of {marker}"
    start = source.index(marker)
    opening = source.index("{", start)
    end, depth = opening + 1, 1
    while depth:
        assert end < len(source), f"Unclosed declaration of {marker}"
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def preview_source(repo):
    def read(relative):
        return (repo / app_source_path(relative)).read_text()

    home = read("views/new/EagleHomeView.swift")
    cards = declaration(home, "VStack(alignment: .leading, spacing: 20)")
    # This tool previews the Aura card and the complete grouped tools section.
    assert "CompleteStylesView" not in home
    assert cards.count("EagleHomeAuraCard(") == 1
    assert cards.count("EagleHomeToolRow(") == 8

    components = read("views/new/EagleHomeCards.swift")
    extracted = [declaration(components, marker) for marker in (
        "struct EagleHomeAuraCard:", "struct EagleHomeToolRow:", "struct EagleCountBadge:",
    )]
    rainbow = read("views/new/EagleRainbowLoadingView.swift")
    extracted += [declaration(rainbow, marker) for marker in (
        "enum EagleSpectrumStyle {", "struct EagleBrandSweepSchedule:",
        "func eagleBrandSweepProgress(",
    )]
    backdrop = read("views/new/EagleScreenBackdrop.swift")
    extracted += [
        declaration(backdrop, "enum EagleSegmentedAppearance {"),
        "extension View {\n" + declaration(backdrop, "func eagleBackdropText()") + "\n}",
        declaration(backdrop, "private struct EagleBackdropShiftKey:"),
        "extension EnvironmentValues {\n" + declaration(backdrop, "var eagleBackdropShift:") + "\n}",
        declaration(backdrop, "private struct EagleBackdropTextModifier:"),
    ]
    welcome = read("views/new/EagleBeta10WelcomeView.swift")
    notes = "\n\n".join(declaration(welcome, marker) for marker in (
        "private var updatesCard:", "private var fixesCard:", "private var transferCard:",
        "private var compatibilityCard:", "private func welcomeCard<",
        "private func welcomeSectionTitle(", "private func welcomeRow(",
    ))
    return "import SwiftUI\nimport UIKit\nimport Combine\n\n" + "\n\n".join(extracted) + "\n\n" + (
        PREVIEW_APP.replace("__HOME_CARDS__", cards).replace("__NOTE_CARDS__", notes)
    )


PREVIEW_APP = r'''
private enum PreviewTool: Hashable {
    case islandGallery, dockGallery, hideSurfaces, wallpapers
    case passcode, cards, dock, homeLabelColor
}

private final class PreviewReleaseNews: ObservableObject {
    @Published var seen: Set<PreviewTool> = []
    func markSeen(_ tool: PreviewTool) { seen.insert(tool) }
}

struct PreviewDestination: View {
    var title = "Preview destination"
    var body: some View { Text(title) }
}

typealias AnimatedWallpapersView = PreviewDestination
typealias CardView = PreviewDestination
typealias DockCustomizerView = PreviewDestination

struct PasscodeView: View {
    let access: Int
    var body: some View { PreviewDestination(title: "Passcode preview") }
}

struct HomeCardsPreview: View {
    @StateObject private var releaseNews = PreviewReleaseNews()
    private let passcodeAccess = 0
    private var auraStudioDestination: some View { PreviewDestination(title: "Aura preview") }
    private var islandGalleryDestination: some View { PreviewDestination(title: "Island preview") }
    private var dockGalleryDestination: some View { PreviewDestination(title: "Dock preview") }
    private var hideSurfacesDestination: some View { PreviewDestination(title: "Visibility preview") }
    private var homeLabelColorDestination: some View { PreviewDestination(title: "Text color preview") }

    private func newBadge(_ tool: PreviewTool) -> String? {
        releaseNews.seen.contains(tool) ? nil : EagleLocalization.text(en: "NEW", es: "NUEVO")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                __HOME_CARDS__
                    .padding(20)
            }
            .background(EagleBackdrop().ignoresSafeArea())
        }
    }
}

struct ReleaseNotesPreview: View {
    private let colorScheme: ColorScheme = .dark

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if CommandLine.arguments.contains("--fixes") {
                        fixesCard
                    } else if CommandLine.arguments.contains("--news") {
                        updatesCard
                    } else {
                        updatesCard
                        fixesCard
                        transferCard
                        compatibilityCard
                    }
                }
                .environment(\.colorScheme, .dark)
                .padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(EagleLocalization.text(en: "Updates", es: "Actualizaciones"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    __NOTE_CARDS__
}

@main struct PreviewApp: App {
    init() {
        UserDefaults.standard.set(CommandLine.arguments.contains("--english") ? "en" : "es",
                                  forKey: EagleLanguage.storageKey)
        EagleArrival.shared.arrive()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if CommandLine.arguments.contains("--updates") ||
                   CommandLine.arguments.contains("--fixes") ||
                   CommandLine.arguments.contains("--news") {
                    ReleaseNotesPreview()
                } else {
                    HomeCardsPreview()
                }
            }
            .preferredColorScheme(CommandLine.arguments.contains("--light") ? .light : .dark)
            .dynamicTypeSize(CommandLine.arguments.contains("--large-text") ? .accessibility2 : .large)
        }
    }
}
'''


def build(repo, work):
    app = work / "EagleReleasePreview.app"
    app.mkdir()
    swift = work / "Preview.swift"
    swift.write_text(preview_source(repo))
    project = json.loads(subprocess.check_output([
        "plutil", "-convert", "json", "-o", "-",
        str(repo / "Eagle.xcodeproj/project.pbxproj"),
    ]))
    objects = project["objects"]
    target = next(value for value in objects.values()
                  if value.get("isa") == "PBXNativeTarget"
                  and value.get("productType") == "com.apple.product-type.application")
    configurations = objects[target["buildConfigurationList"]]["buildConfigurations"]
    settings = objects[configurations[0]]["buildSettings"]
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": "local.eagle.release-preview",
        "CFBundleExecutable": "EagleReleasePreview",
        "CFBundleName": "Eagle Release Preview",
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": settings["CURRENT_PROJECT_VERSION"],
        "CFBundleShortVersionString": settings["MARKETING_VERSION"],
        "MinimumOSVersion": "16.0",
        "UIDeviceFamily": [1],
        "UILaunchScreen": {},
        "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False},
    }))
    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True
    ).strip()
    subprocess.run([
        "xcrun", "--sdk", "iphonesimulator", "swiftc", "-parse-as-library",
        "-swift-version", "5", "-target", "arm64-apple-ios16.0-simulator", "-sdk", sdk,
        *[str(repo / app_source_path(relative)) for relative in VISUAL_SOURCES],
        str(swift), "-o", str(app / "EagleReleasePreview"),
    ], check=True)
    return app


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator", nargs="?", help="UUID of an already booted Simulator")
    parser.add_argument("--compile-only", action="store_true", help="Compile in temporary storage without installing")
    args = parser.parse_args()
    if not args.compile_only and args.simulator is None:
        parser.error("Pass a booted Simulator UUID or use --compile-only")
    repo = Path(__file__).resolve().parents[1]
    if args.compile_only:
        with tempfile.TemporaryDirectory(prefix="eagle-release-preview-") as directory:
            build(repo, Path(directory))
        print("PASS: current home/tool cards, badges, backdrop and release-note cards compile for Simulator")
        return
    work = Path(tempfile.mkdtemp(prefix="eagle-release-preview-"))
    try:
        app = build(repo, work)
        subprocess.run(["xattr", "-cr", str(app)], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True)
        subprocess.run(["xcrun", "simctl", "install", args.simulator, str(app)], check=True)
    except (OSError, subprocess.SubprocessError):
        shutil.rmtree(work)
        raise
    print("PREVIEW_APP:", app)


if __name__ == "__main__":
    main()
