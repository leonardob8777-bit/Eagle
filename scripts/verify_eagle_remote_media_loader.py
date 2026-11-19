#!/usr/bin/env python3
"""Check the Eagle preview loader against 1.0.7 and preserve public view behavior."""

from pathlib import Path
import subprocess

from eagle_project_paths import app_source_path
from verify_eagle_remote_media_preview import verify_sources


repo = Path(__file__).resolve().parents[1]
historic_adapter_path = "lara/EagleAdapters/EagleRemoteMediaLoader.swift"
adapter_path = app_source_path("EagleAdapters/EagleRemoteMediaLoader.swift")
expected_adapter = subprocess.run(
    ["git", "show", f"f28c7a3:{historic_adapter_path}"],
    cwd=repo, check=True, capture_output=True, text=True,
).stdout
adapter = (repo / adapter_path).read_text()
assert adapter == expected_adapter, "Media requests, local previews, cache or cancellation differ from Eagle 1.0.7"

current_view, _ = verify_sources(repo)
assert current_view.count("@StateObject private var loader = EagleRemoteMediaLoader()") == 1
assert current_view.count("EagleRemoteMediaLoader.clearCache()") == 1
assert all(name not in adapter for name in (
    "laramgr", "EagleAccessManager", "DarkSword", "RemoteCall", "LaraL10n", "SwiftUI", "WebKit",
)), "Eagle-owned loader gained a screen or native engine dependency"
print("PASS: media loader matches Eagle 1.0.7, including local previews and cache limits")
print("PASS: owned preview and gallery composition preserve public view behavior and loader wiring")
