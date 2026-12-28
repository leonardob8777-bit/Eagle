#!/usr/bin/env python3
"""Check Creator/Gallery route notices without attempting PosterBoard access."""
from pathlib import Path
import json
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]


def source(path: str) -> str:
    return (ROOT / app_source_path(path)).read_text()


gallery = source("views/wallpapers/WallpaperGalleryView.swift")
creator = source("views/wallpapers/AnimatedWallpapersView.swift")
compatibility = source("views/new/EagleCompatibilityCenterView.swift")
start = gallery.index("nonisolated enum EagleWallpaperRouteNotice {")
end = gallery.index("\nstruct WallpaperGalleryView: View", start)
route_model = gallery[start:end]

fixture = """
import Foundation

@main enum RouteNoticeChecks {
    static func main() {
        typealias Route = EagleWallpaperRouteNotice
        func os(_ major: Int, _ minor: Int, _ patch: Int) -> OperatingSystemVersion {
            OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
        }

        precondition(Route.creator(prepared: true, savedUUIDRoute: false, experimental: false) == .prepared)
        precondition(Route.creator(prepared: false, savedUUIDRoute: false, experimental: false) == .requiresPrepare)
        precondition(EaglePosterBoardUUID.supportsSavedUUID(version: os(26, 1, 0)))
        precondition(Route.creator(prepared: false, savedUUIDRoute: true, experimental: true) == .savedUUIDWriteOnly)
        precondition(Route.creator(prepared: false, savedUUIDRoute: false, experimental: true) == .experimentalUnavailable)
        precondition(!EaglePosterBoardUUID.supportsSavedUUID(version: os(26, 2, 0)))
        precondition(Route.gallery(version: os(18, 6, 2), experimental: false, canAttempt: true) == .ordinary)
        precondition(Route.gallery(version: os(26, 1, 0), experimental: true, canAttempt: false) == .restorePaused)
        precondition(Route.gallery(version: os(26, 1, 0), experimental: true, canAttempt: true) == .restorePaused)
        precondition(Route.gallery(version: os(27, 0, 0), experimental: true, canAttempt: true) == .versionUnavailable)
        precondition(Route.gallery(version: os(27, 0, 1), experimental: true, canAttempt: false) == .restorePaused)
        precondition(Route.gallery(version: os(27, 2, 0), experimental: true, canAttempt: true) == .restorePaused)
        precondition(Route.gallery(version: os(27, 3, 0), experimental: true, canAttempt: true) == .versionUnavailable)
        print("PASS: 13 Creator/Gallery route notice cases; no native access")
    }
}
"""

with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-route-notice-") as directory:
    work = Path(directory)
    model = work / "RouteModel.swift"
    model.write_text("import Foundation\n\n" + route_model + "\n")
    checks = work / "Checks.swift"
    checks.write_text(fixture)
    executable = work / "checks"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete",
        "-warnings-as-errors",
        str(ROOT / app_source_path("EagleCore/PosterBoard/EaglePosterBoardAccess.swift")),
        str(ROOT / app_source_path("EagleCore/PosterBoard/EaglePosterBoardUUID.swift")),
        str(model), str(checks), "-o", str(executable),
    ], check=True, timeout=60)
    subprocess.run([str(executable)], check=True, timeout=20)

assert "savedUUIDRoute: !savedPosterBoardUUID.isEmpty && EaglePosterBoardUUID.allowsInstallWithoutPreparing" in creator
assert 'systemImage: experimentalRouteStatus == .canCheckAccess' in gallery
assert '"checkmark.shield" : "exclamationmark.triangle"' in gallery
assert "if EagleWallpaperGalleryAccess.showsExperimentalInstallation" in compatibility
assert '.disabled(!canInstall || gallery.installingID != nil || isIncompatible)' in gallery
assert "if EaglePosterBoardExperimentPolicy.mutationPaused { return .restorePaused }" in route_model
assert "if wallpaperRestorePaused {\n                            diagnoseKamuiAccess" in gallery
assert "EaglePosterBoardExperimentPolicy.mutationPaused(for: EaglePosterBoardAccesses.selected.identifier)" in gallery
assert "EaglePosterBoardAccesses.usesLaraRoute || EagleWallpaperGalleryAccess.showsExperimentalInstallation" in gallery

english = re.findall(r'en: "([^"\\]*(?:\\.[^"\\]*)*)"', route_model + creator + gallery + compatibility)
notice_keys = [key for key in english if key.startswith((
    "Create can send", "Create cannot use", "Check access reads", "An existing test wallpaper",
    "Gallery's adapter", "Gallery needs a signed", "Gallery can check", "Create may send",
    "Kamui and worse_query remain",
))]
assert len(notice_keys) == 10 and len(set(notice_keys)) == 10, notice_keys
for language in ("Chinese", "Russian", "Vietnamese"):
    translations = source(f"config/Eagle{language}Text.swift")
    table = dict(re.findall(r'^\s*("(?:\\.|[^"\\])*"):\s*("(?:\\.|[^"\\])*"),?$', translations, re.M))
    decoded = {json.loads(key): json.loads(value) for key, value in table.items()}
    for key in notice_keys:
        assert decoded.get(key) and decoded[key] != key, (language, key)

print("PASS: ten route notices translated in Chinese, Russian and Vietnamese; paused mutation has a distinct notice")
