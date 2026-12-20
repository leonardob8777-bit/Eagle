#!/usr/bin/env python3
"""Run the version matrix and guard the gallery/bridge integration boundaries."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]


def source(path: str) -> str:
    return (repo / app_source_path(path)).read_text()


adapter = source("EagleAdapters/PosterBoard/EaglePosterBoardAdapters.swift")
access = source("EagleServices/Wallpapers/EagleWallpaperGalleryAccess.swift")
store = source("EagleServices/Wallpapers/EagleWallpaperGalleryStore.swift")
view = source("views/wallpapers/WallpaperGalleryView.swift")
bridge = source("EagleCore/PosterBoard/EagleKamuiBridge.m")
assert "if EaglePosterBoardExperimentPolicy.usesExperimentalRoute(version)" in adapter
assert "return EagleDarkSwordPosterBoardAccess()" in adapter
assert "EagleKamuiBridge.hasUsableAppGroup()" in adapter
assert "EagleKamuiBridge.hasSignedAppGroupEntitlement()" not in adapter
assert adapter.count('snapshot["receiptStatus"] as? String') == 2
assert adapter.count('snapshot["receiptError"] as? String') == 2
assert 'let recorded = EagleKamuiBridge.latestInstalledAdapterIdentifier()' in adapter
assert 'choice == "worse_query" &&' in adapter
assert 'recorded != nil || (version.majorVersion == 27 && version.minorVersion == 2)' in adapter
assert adapter.count('snapshot["receiptAdapter"] as? String') == 2
assert "EaglePosterBoardExperimentPolicy.usesExperimentalRoute(" in access
assert "EaglePosterBoardExperimentPolicy.usesExperimentalRoute(" in store
assert "version.majorVersion == 26 && version.minorVersion >= 1" in bridge
assert "0x800000000ULL" not in bridge  # PosterBoard is app data, not App Group target.
assert "return [self hasSignedAppGroupEntitlement] && EKGroupID() != nil;" in bridge
assert "if (![self verifyAccessForStrategy:strategy error:error]) return nil;" in bridge
assert "BOOL leaseOK = EKWithLease(candidate, strategy" in bridge
assert "if (found && leaseOK)" in bridge
assert "if (!EKPublishJournal(receipt, error)) return nil;" in bridge
assert "EKCurrentReceipts(&journalPresent, error)" in bridge
assert "return ok && EKFinishRecordedRestore(receipts, receiptIndex, journalPresent, error);" in bridge
assert "if (!EKValidLegacyReceipt(receipt))" in bridge
assert "if (!EKRecordedPathIsDirectDescriptor(path, container))" in bridge
assert "Only a recorded experimental installation can be restored" in bridge
assert "EKManifestIsSubset(observed, expectedManifest)" in bridge
assert "ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 &&" in view
assert "ProcessInfo.processInfo.operatingSystemVersion.minorVersion == 2" in view
assert ".disabled(!canInstall || gallery.installingID != nil || isIncompatible)" in view

with tempfile.TemporaryDirectory(prefix="eagle-poster-route-") as directory:
    binary = Path(directory) / "verify"
    for version in ("5", "6"):
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", version,
            "-default-isolation", "MainActor", "-strict-concurrency=complete",
            "-warnings-as-errors",
            str(repo / app_source_path("EagleCore/PosterBoard/EaglePosterBoardAccess.swift")),
            str(repo / "scripts/verify_posterboard_experiment_route.swift"),
            "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=20)
