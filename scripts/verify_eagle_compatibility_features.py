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
    passcodeReady: Bool? = nil,
    walletMutationReady: Bool? = nil,
    canApplyIslandOnDevice: Bool = true,
    experimentalWallpapers: Bool = false,
    wallpaperExperimentPaused: Bool = false,
    canAttemptWallpaperInstallation: Bool = false,
    wallpaper: Status,
    effects: Status,
    island: Status,
    passcodeAndWallet: Status,
    passcode: Status? = nil,
    wallet: Status? = nil
) {
    let features = EagleCompatibilityFeatures(
        prepareAllowed: prepareAllowed,
        effectsReady: effectsReady,
        effectsSupportedOS: effectsSupportedOS,
        passcodeReady: passcodeReady ?? sandboxReady,
        walletMutationReady: walletMutationReady ?? sandboxReady,
        canApplyIslandOnDevice: canApplyIslandOnDevice,
        experimentalWallpapers: experimentalWallpapers,
        wallpaperExperimentPaused: wallpaperExperimentPaused,
        canAttemptWallpaperInstallation: canAttemptWallpaperInstallation
    )
    precondition(features.wallpaperInstallation == wallpaper, scenario + ": wallpaper")
    precondition(features.effects == effects, scenario + ": effects")
    precondition(features.islandEffects == island, scenario + ": island")
    precondition(features.passcodeThemes == (passcode ?? passcodeAndWallet), scenario + ": passcode")
    precondition(features.walletArtwork == (wallet ?? passcodeAndWallet), scenario + ": wallet")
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
check("experimental wallpaper mutation paused", experimentalWallpapers: true,
      wallpaperExperimentPaused: true,
      wallpaper: .experimentalPaused, effects: .requiresPrepare,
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
check("Wallet ready without Passcode", walletMutationReady: true,
      wallpaper: .requiresPrepare, effects: .requiresPrepare,
      island: .requiresPrepare, passcodeAndWallet: .requiresPrepare,
      wallet: .checksRequired)
check("Passcode ready without Wallet", passcodeReady: true,
      wallpaper: .requiresPrepare, effects: .requiresPrepare,
      island: .requiresPrepare, passcodeAndWallet: .requiresPrepare,
      passcode: .checksRequired)
print("PASS: 15 read-only scenarios, including independent Wallet and Passcode status")
"""


def main():
    repo = Path(__file__).resolve().parents[1]
    model = repo / app_source_path("EagleCore/Features/EagleCompatibilityFeatures.swift")
    center = (repo / app_source_path("views/new/EagleCompatibilityCenterView.swift")).read_text()
    assert "passcodeReady: !simulator && passcodeAccess.isReady" in center
    assert "walletMutationReady: !simulator && walletAccess.canMutate" in center
    assert "status: features.passcodeThemes" in center
    assert "status: features.walletArtwork" in center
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
