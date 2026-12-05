#!/usr/bin/env python3
"""Check the Eagle preview loader against 1.0.7 and preserve public view behavior."""

from pathlib import Path
import subprocess

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_eagle_remote_media_preview import verify_sources


repo = Path(__file__).resolve().parents[1]
historic_adapter_path = "lara/EagleAdapters/EagleRemoteMediaLoader.swift"
adapter_path = app_source_path("EagleAdapters/EagleRemoteMediaLoader.swift")
expected_adapter = subprocess.run(
    ["git", "show", f"f28c7a3:{historic_adapter_path}"],
    cwd=repo, check=True, capture_output=True, text=True,
).stdout
adapter = (repo / adapter_path).read_text()
# Project the bounded metadata gate out of the current loader, then compare
# every untouched request, cache, cancellation and retry path with 1.0.7.
gate = declaration(adapter, "nonisolated enum EagleRemoteMediaValidation")
assert adapter.count(gate) == 1
gate_comment = ("/// Metadata gates shared by local and downloaded gallery previews. Gallery\n"
                "/// artwork never needs a full-resolution decode to decide whether to display.\n")
assert adapter.count(gate_comment + gate) == 1
projected = adapter.replace(gate_comment + gate + "\n\n", "", 1)
new_local = declaration(projected, "                if url.isFileURL {")
old_local = declaration(expected_adapter, "                if url.isFileURL {")
assert "EagleRemoteMediaValidation.localFileIsWithinLimit(url)" in new_local
assert "EagleRemoteMediaValidation.imageDataIsWithinLimit(data)" in new_local
projected = projected.replace(new_local, old_local, 1)
new_remote = "                guard EagleRemoteMediaValidation.imageDataIsWithinLimit(data) else {"
old_remote = ("                guard let source = CGImageSourceCreateWithData(data as CFData, nil),\n"
              "                      CGImageSourceGetCount(source) > 0 else {")
assert projected.count(new_remote) == 1 and expected_adapter.count(old_remote) == 1
projected = projected.replace(new_remote, old_remote, 1)
assert projected == expected_adapter, "Loader paths beyond the bounded image gate differ from Eagle 1.0.7"

current_view, _ = verify_sources(repo)
assert current_view.count("@StateObject private var loader = EagleRemoteMediaLoader()") == 1
assert current_view.count("EagleRemoteMediaLoader.clearCache()") == 1
assert all(name not in adapter for name in (
    "laramgr", "EagleAccessManager", "DarkSword", "RemoteCall", "LaraL10n", "SwiftUI", "WebKit",
)), "Eagle-owned loader gained a screen or native engine dependency"
print("PASS: media requests, cache, retries and cancellation match Eagle 1.0.7 outside bounded image validation")
print("PASS: owned preview and gallery composition preserve public view behavior and loader wiring")
