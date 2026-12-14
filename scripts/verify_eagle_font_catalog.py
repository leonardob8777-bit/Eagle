#!/usr/bin/env python3
"""Verify the real bundled catalog/transport/store with scratch files only."""
from pathlib import Path
import json
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from eagle_font_catalog_deltas import (
    assert_catalog_store_boundary, project_bounded_import_view, project_catalog_store, project_catalog_view, once,
)
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    store_path = app_source_path("EagleServices/Fonts/EagleFontRepositoryStore.swift")
    view_path = app_source_path("views/tweaks/FontPicker.swift")
    store = (root / store_path).read_text()
    view = (root / view_path).read_text()
    previous_store = subprocess.check_output(["git", "show", f"8c5b54a:{store_path}"], cwd=root, text=True)
    assert_catalog_store_boundary(store, project_catalog_store(previous_store))
    previous_view = subprocess.check_output(["git", "show", f"8c5b54a:{view_path}"], cwd=root, text=True)
    assert project_bounded_import_view(project_catalog_view(previous_view)) == view, \
        "Font screen changed outside the catalog/validation boundary"
    settings_path = app_source_path("EagleCore/Fonts/EagleFontRepositorySettings.swift")
    previous = subprocess.check_output(["git", "show", f"8c5b54a:{settings_path}"], cwd=root, text=True)
    expected = once(previous, 'struct EagleFontRepositorySettings {', 'struct EagleFontRepositorySettings {\n    nonisolated static let bundledURL = "eagle-fonts://bundled"\n')
    expected = once(expected, 'defaultURL: "https://raw.githubusercontent.com/rooootdev/larafonts/main/fonts.json"', 'defaultURL: bundledURL')
    assert (root / settings_path).read_text() == expected
    resource = root / app_source_path("other/EagleFontCatalog.json")
    catalog = json.loads(resource.read_text())
    assert catalog["repo_name"] == "Eagle Fonts" and len(catalog["fonts"]) == 3 and catalog["emojis"] == []
    expected_hashes = {
        "Fira Sans Regular": "a389cef71891df1232370fcebd7cfde5f74e741967070399adc91fd069b2094b",
        "Go Regular": "197d9f3703b4c00af609178876a8d73e396f64fe438b2c871778566632374be3",
        "Go Mono": "8bc66a0154bbf69cd24e5bde41a12ec9495c8a242c5def2255e4a164900f1ed7",
    }
    for entry in catalog["fonts"]:
        assert entry["requires_ios_preparation"] is True and len(entry["source_revision"]) == 40
        assert entry["url"].startswith("https://raw.githubusercontent.com/")
        assert "/" + entry["source_revision"] + "/" in entry["url"]
        assert entry["sha256"] == expected_hashes[entry["name"]]
        assert entry["license"] and entry["license_url"].startswith("https://github.com/")
    assert "SIL OPEN FONT LICENSE Version 1.1" in (root / app_source_path("licenses/LICENSE_Eagle_Font_Fira.txt")).read_text()
    assert "Copyright (c) 2016 Bigelow & Holmes" in (root / app_source_path("licenses/LICENSE_Eagle_Font_Go.txt")).read_text()

    documents = 'let fm = FileManager.default\n    let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]'
    assert store.count(documents) == 2
    store = store.replace(documents, 'let docs = FontCatalogFixture.documents')
    assert ".documentDirectory" not in store, "Fixture still accesses application cache paths"
    actions = 'import Foundation\n\n'
    for row, asset, downloaded in (("struct repofontrow:", "font", "iddownloaded"), ("private struct repoemojirow:", "emoji", "isdownloaded")):
        block = declaration(view, row)
        action = declaration(block, '        Button {')
        inner = action[len('        Button {'):-1]
        actions += f'''@MainActor func perform_{asset}(access: EagleFontAccess, repo: EagleFontRepoData, {asset}: EagleFontRepoAsset, repostore: EagleFontRepositoryStore) {{
    let localurl = EagleFontRepositoryStore.local{asset.title()}URL(repo: repo, {asset}: {asset})
    let {downloaded} = localurl.map {{ FileManager.default.fileExists(atPath: $0.path) }} ?? false
    let emojipath = "fixture-emoji-target"
{inner}
}}
'''
    # The font action has no emoji path; avoid introducing an unused fixture local.
    actions = actions.replace('    let emojipath = "fixture-emoji-target"\n', '', 1)
    with tempfile.TemporaryDirectory(prefix="eagle-font-catalog-") as directory:
        work = Path(directory)
        stores = work / "Stores.swift"; stores.write_text(store)
        buttons = work / "Actions.swift"; buttons.write_text(actions)
        bundle = work / "Catalog.bundle"; bundle.mkdir()
        (bundle / resource.name).write_bytes(resource.read_bytes())
        executable = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(root / settings_path),
            str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(root / app_source_path("EagleAdapters/Fonts/EagleFontRepositoryTransport.swift")),
            str(root / app_source_path("EagleAdapters/Fonts/EagleBundledFontCatalog.swift")),
            str(stores), str(buttons), str(root / "scripts/verify_eagle_font_catalog.swift"), "-o", str(executable),
        ], check=True, timeout=120)
        scratch = work / "files"; scratch.mkdir()
        subprocess.run([str(executable), str(scratch), str(bundle)], check=True, timeout=60)
    print("PASS: pinned licensed catalog, actual storage and both row actions; isolated files/defaults and no network, native write or device")


if __name__ == "__main__":
    main()
