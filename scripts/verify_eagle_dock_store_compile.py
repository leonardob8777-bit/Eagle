#!/usr/bin/env python3
"""Typecheck the actual Gallery Store, benign Core and adapters with the iOS SDK.

This creates no app or executable and excludes Prepare and native executors.
Only the diagnostic logger is stubbed in the exact owned composition; localization
uses the registered Core source, and the Store is compiled unchanged once.
"""
from pathlib import Path
import subprocess
import tempfile
from dock_store_test_sources import store_sources
from verify_eagle_core_module_build import STORE_RELATIVE_PATH, bootstrap_unit

repo = Path(__file__).resolve().parents[1]
bootstrap = bootstrap_unit(repo)
core_sources, adapter_sources = store_sources(repo, localized=True)
assert adapter_sources.count(repo / STORE_RELATIVE_PATH) == 1
sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
flags = ["-swift-version", "5", "-default-isolation", "MainActor",
         "-strict-concurrency=complete", "-warnings-as-errors",
         "-target", "arm64-apple-ios16.0", "-sdk", sdk, "-typecheck"]
with tempfile.TemporaryDirectory(prefix="eagle-dock-store-compile-") as directory:
    unit = Path(directory) / "ExactDockGalleryStoreBootstrap.swift"
    unit.write_text(bootstrap)
    subprocess.run(["xcrun", "--sdk", "iphoneos", "swiftc", *flags,
                    *map(str, core_sources), *map(str, adapter_sources),
                    str(unit)], check=True, timeout=55)
print(f"PASS: unchanged production Gallery Store source, {len(core_sources)} Core files and {len(adapter_sources)} adapters "
      "typecheck together for iOS with owned composition, exact StateObject binding, localization and an inert logger; "
      "no duplicate Store, native engine or app binary")
