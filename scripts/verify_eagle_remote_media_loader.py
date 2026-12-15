#!/usr/bin/env python3
"""Check the full preview contract and grid-only bounded decode wiring."""

from pathlib import Path

from eagle_project_paths import app_source_path
from verify_eagle_remote_media_preview import verify_sources


repo = Path(__file__).resolve().parents[1]
adapter = (repo / app_source_path("EagleAdapters/EagleRemoteMediaLoader.swift")).read_text()
current_view, _ = verify_sources(repo)

# Full previews retain the 1.0.7 request/retry contract and their 40 MiB
# transport cap. The new grid profile has a separate, smaller input limit.
for required in (
    "static let maximumBytes = 40 * 1024 * 1024",
    "static let maximumThumbnailBytes = 4 * 1024 * 1024",
    "static let maximumThumbnailDimension = 512",
    "case .full: return EagleRemoteMediaValidation.maximumBytes",
    "case .thumbnail: return EagleRemoteMediaValidation.maximumThumbnailBytes",
    "cache.countLimit = 80",
    "cache.totalCostLimit = 48 * 1024 * 1024",
    "for attempt in 0..<2",
    "request.timeoutInterval = 35",
    ".returnCacheDataElseLoad",
    "try? await Task.sleep(nanoseconds: 450_000_000)",
    "guard !Task.isCancelled, generation == requestGeneration else { return }",
    "request, maximumBytes: profile.maximumBytes",
    "url, maximumAllowedBytes: profile.maximumBytes",
    "data, maximumAllowedBytes: profile.maximumBytes",
    "EagleRemoteMediaValidation.thumbnail(from: cached.data)",
    "state = .loadedThumbnail(image, requestGeneration)",
    "state = .loaded(cached.data, cached.mimeType, requestGeneration)",
):
    assert required in adapter, f"Remote-media contract changed: {required}"

assert adapter.count("EagleRemoteMediaValidation.thumbnail(from: data)") == 2
assert current_view.count("@StateObject private var loader = EagleRemoteMediaLoader()") == 1
assert current_view.count("EagleRemoteMediaLoader.clearCache()") == 1
assert all(name not in adapter for name in (
    "laramgr", "EagleAccessManager", "DarkSword", "RemoteCall", "LaraL10n", "SwiftUI", "WebKit",
)), "Eagle-owned loader gained a screen or native engine dependency"

print("PASS: full preview request/retry contract and bounded grid profile wiring")
print("PASS: owned preview and gallery composition preserve public full-preview behavior")
