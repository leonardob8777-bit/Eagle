#!/usr/bin/env python3
"""Exercise the read-only Compatibility Center status model."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = """
typealias Status = EagleCompatibilityFeatures.Status

func check(
    _ scenario: String,
    prepareAllowed: Bool = true,
    effectsReady: Bool = false,
    effectsSupportedOS: Bool = true,
    sandboxReady: Bool = false,
    canApplyIslandOnDevice: Bool = true,
    experimentalWallpapers: Bool = false,
    canAttemptWallpaperInstallation: Bool = false,
    wallpaper: Status,
    effects: Status,
    island: Status,
    passcodeAndWallet: Status
) {
    let features = EagleCompatibilityFeatures(
        prepareAllowed: prepareAllowed,
        effectsReady: effectsReady,
        effectsSupportedOS: effectsSupportedOS,
        sandboxReady: sandboxReady,
        canApplyIslandOnDevice: canApplyIslandOnDevice,
        experimentalWallpapers: experimentalWallpapers,
        canAttemptWallpaperInstallation: canAttemptWallpaperInstallation
    )
    precondition(features.wallpaperInstallation == wallpaper, scenario + ": wallpaper")
    precondition(features.effects == effects, scenario + ": effects")
    precondition(features.islandEffects == island, scenario + ": island")
    precondition(features.passcodeAndWallet == passcodeAndWallet, scenario + ": passcode and wallet")
}

check("before Prepare",
      wallpaper: .requiresPrepare, effects: .requiresPrepare,
      island: .requiresPrepare, passcodeAndWallet: .requiresPrepare)
check("Prepare unavailable", prepareAllowed: false,
      wallpaper: .prepareUnavailable, effects: .prepareUnavailable,
      island: .prepareUnavailable, passcodeAndWallet: .prepareUnavailable)
check("only effect prerequisites present", effectsReady: true,
      wallpaper: .requiresPrepare, effects: .checksRequired,
      island: .checksRequired, passcodeAndWallet: .requiresPrepare)
check("only sandbox prerequisites present", sandboxReady: true,
      wallpaper: .requiresPrepare, effects: .requiresPrepare,
      island: .requiresPrepare, passcodeAndWallet: .checksRequired)
check("wallpaper attempt already available", prepareAllowed: false,
      canAttemptWallpaperInstallation: true,
      wallpaper: .checksRequired, effects: .prepareUnavailable,
      island: .prepareUnavailable, passcodeAndWallet: .prepareUnavailable)
check("experimental wallpaper with no access", prepareAllowed: false,
      experimentalWallpapers: true,
      wallpaper: .experimental, effects: .prepareUnavailable,
      island: .prepareUnavailable, passcodeAndWallet: .prepareUnavailable)
check("experimental wallpaper with admission", experimentalWallpapers: true,
      canAttemptWallpaperInstallation: true,
      wallpaper: .experimental, effects: .requiresPrepare,
      island: .requiresPrepare, passcodeAndWallet: .requiresPrepare)
check("Island hardware unconfirmed before Prepare", canApplyIslandOnDevice: false,
      wallpaper: .requiresPrepare, effects: .requiresPrepare,
      island: .islandUnavailable, passcodeAndWallet: .requiresPrepare)
check("Island hardware unconfirmed after Prepare", effectsReady: true,
      sandboxReady: true, canApplyIslandOnDevice: false, canAttemptWallpaperInstallation: true,
      wallpaper: .checksRequired, effects: .checksRequired,
      island: .islandUnavailable, passcodeAndWallet: .checksRequired)
check("current readiness is separate from Prepare admission", prepareAllowed: false,
      effectsReady: true, sandboxReady: true,
      wallpaper: .prepareUnavailable, effects: .checksRequired,
      island: .checksRequired, passcodeAndWallet: .checksRequired)
check("iOS 26 before Prepare", effectsSupportedOS: false,
      wallpaper: .requiresPrepare, effects: .unsupportedOS,
      island: .unsupportedOS, passcodeAndWallet: .requiresPrepare)
check("iOS 26 after Prepare", effectsReady: true, effectsSupportedOS: false,
      sandboxReady: true, canAttemptWallpaperInstallation: true,
      wallpaper: .checksRequired, effects: .unsupportedOS,
      island: .unsupportedOS, passcodeAndWallet: .checksRequired)
print("PASS: 12 read-only scenarios, including iOS 26 Prepare versus SpringBoard effects")
"""


def main():
    repo = Path(__file__).resolve().parents[1]
    model = repo / app_source_path("EagleCore/Features/EagleCompatibilityFeatures.swift")
    with tempfile.TemporaryDirectory(prefix="eagle-compatibility-features-") as directory:
        source = Path(directory) / "main.swift"
        executable = Path(directory) / "checks"
        source.write_text(FIXTURE)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors",
            str(model), str(source), "-o", str(executable)
        ], check=True, timeout=60)
        subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    main()
