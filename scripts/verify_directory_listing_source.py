#!/usr/bin/env python3
"""Exercise directory routing with simulated access and a scratch directory."""
from pathlib import Path
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parents[1]
    sources = [
        "scripts/verify_directory_listing_source.swift",
        "lara/EagleServices/Files/EagleDirectoryListingSource.swift",
        "lara/EagleAdapters/Files/EagleSandboxDirectoryListing.swift",
        "lara/EagleAdapters/Files/EagleApplicationNames.swift",
        "lara/EagleCore/Files/EagleFileItem.swift",
        "lara/EagleCore/Files/EagleFileModels.swift",
        "lara/EagleCore/Preferences/EaglePreferenceTypes.swift",
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-directory-source-") as temporary:
        work = Path(temporary)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            *[str(root / source) for source in sources], "-o", str(binary),
        ], check=True, timeout=55)
        # UserDefaults reads these from the process argument domain. No
        # preference is written to the host/app's persistent defaults.
        for mode in ("UUID", "Bundle ID"):
            scratch = work / mode
            scratch.mkdir()
            subprocess.run(
                [str(binary), str(scratch), mode, "-selectedFMAppsDisplayMode", mode],
                check=True, timeout=20,
            )


if __name__ == "__main__":
    main()
