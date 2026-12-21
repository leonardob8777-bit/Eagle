#!/usr/bin/env python3
"""Check the release app carries Eagle and upstream license bytes exactly."""

import argparse
from pathlib import Path
import plistlib


root = Path(__file__).resolve().parents[1]
licenses = root / "EagleSources" / "licenses"
eagle_license = licenses / "LICENSE_Eagle_AGPL3.txt"
assert eagle_license.is_file() and not eagle_license.is_symlink()
assert eagle_license.read_bytes() == (root / "LICENSE").read_bytes(), \
    "Bundled Eagle AGPL text differs from the repository license"

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--app", type=Path, help="Built Eagle.app to inspect before packaging")
args = parser.parse_args()

if args.app is not None:
    app = args.app.resolve(strict=True)
    with (app / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    assert info["CFBundleIdentifier"] == "com.leonardobaptiste.laracustom", \
        "Update bundle identifier changed"
    assert info["CFBundleExecutable"] == "Eagle", "Unexpected app executable"

    resources = sorted(path for path in licenses.iterdir()
                       if path.is_file() and path.suffix in {".txt", ".md"})
    for source in resources:
        bundled = app / source.name
        assert bundled.is_file() and not bundled.is_symlink(), \
            f"Missing bundled license or notice: {source.name}"
        assert bundled.read_bytes() == source.read_bytes(), \
            f"Bundled license or notice changed: {source.name}"
    print(f"PASS: Eagle.app preserves bundle identity and {len(resources)} exact license/notice files")
else:
    print("PASS: Eagle AGPL bundle source is byte-identical to LICENSE")
