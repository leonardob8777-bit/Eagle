#!/usr/bin/env python3
"""Check that both Eagle installation catalogs ship their referenced artwork."""

import json
from pathlib import Path

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    artwork = "design-assets/branding/Eagle-Light.png"
    artwork_url = "https://raw.githubusercontent.com/leonardob8777-bit/Eagle/main/" + artwork
    app_icon = app_source_path("other/media.xcassets/AppIcon.appiconset/Eagle-Light.png")
    assert (root / artwork).read_bytes() == (root / app_icon).read_bytes(), (
        "Catalog artwork differs from the Eagle app icon"
    )

    for filename in ("source.json", "source_nightly.json"):
        catalog = json.loads((root / filename).read_text())
        assert catalog["iconURL"] == artwork_url, f"{filename} icon does not use the tracked Eagle artwork"
        assert catalog["headerURL"] == artwork_url, f"{filename} header does not use the tracked Eagle artwork"
        for app in catalog["apps"]:
            assert app["iconURL"] == artwork_url, f"{filename} app icon does not match its catalog"
    print("PASS: both catalogs reference the tracked Eagle artwork, which matches the bundled app icon")


if __name__ == "__main__":
    main()
