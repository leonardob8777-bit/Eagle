#!/usr/bin/env python3
"""Read-only final consistency audit for the separate offline preview outputs."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import stat
import zipfile

from build_eagle_interface_preview import (
    ASSET_ROOT, BUNDLE_ID, GENERATED_MARKERS, LICENSE_SOURCES, NAME, NEW_SOURCES,
    NOTIFICATION_SOURCES, PREVIEW_ADAPTER_SOURCES, PREVIEW_CORE_SOURCES,
    RAINBOW_GENERATED, RAINBOW_ORIGINAL,
    VISUAL_SUPPORT_SOURCES, audit_binary, audit_bundle,
)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def inventory(archive):
    names = archive.namelist()
    assert len(names) == len(set(names)), "Duplicate ZIP entries"
    for entry in archive.infolist():
        path = PurePosixPath(entry.filename)
        assert not path.is_absolute() and ".." not in path.parts, "Unsafe ZIP path"
        assert not stat.S_ISLNK(entry.external_attr >> 16), "ZIP symlink"
    assert archive.testzip() is None, "Invalid ZIP CRC"
    return set(names)


def verify(output, *, static_only=False):
    manifest = json.loads((output / "PreviewBuildManifest.json").read_text())
    schema = manifest["schema_version"]
    assert schema in (1, 2), "Unsupported preview manifest schema"
    assert manifest["bundle_id"] == BUNDLE_ID
    selected_platform = manifest["platform"]
    assert selected_platform in ("device", "simulator")
    if schema == 1:
        assert selected_platform == "device"
        assert (manifest["core_sources"], manifest["adapter_sources"],
                manifest["compiled_input_count"]) == (17, 5, 27)
    else:
        expected_sources = (*PREVIEW_CORE_SOURCES, *PREVIEW_ADAPTER_SOURCES,
                            *NOTIFICATION_SOURCES, *VISUAL_SUPPORT_SOURCES,
                            *NEW_SOURCES, RAINBOW_GENERATED)
        actual_sources = [item["path"] for item in manifest["sources"]]
        assert actual_sources == list(expected_sources), "Preview input allowlist changed"
        assert manifest["core_sources"] == len(PREVIEW_CORE_SOURCES)
        assert manifest["adapter_sources"] == len(PREVIEW_ADAPTER_SOURCES)
        assert manifest["compiled_input_count"] == len(expected_sources)
        assert all(item["unchanged_input"] == (item["path"] != RAINBOW_GENERATED)
                   for item in manifest["sources"])
        assert manifest["sources"][-1]["extracted_declarations"] == list(GENERATED_MARKERS)
        assert all(item["path"].startswith(ASSET_ROOT + "/")
                   for item in manifest["asset_input_hashes"])

    architecture = manifest["binary_audit"]["architecture"]
    assert architecture in (("arm64",) if selected_platform == "device" else ("arm64", "x86_64"))
    assert manifest["binary_audit"]["entitlements"] == "none"
    assert manifest["binary_audit"]["native_engine_symbol_audit"] == "passed"
    bundle_files = manifest["bundle_files"]
    bundle_names = {item["path"] for item in bundle_files}
    assert len(bundle_names) == len(bundle_files), "Duplicate bundle manifest paths"
    app = output / (NAME + ".app")
    if schema == 2:
        actual_bundle = audit_bundle(app, manifest["resource_paths"])
        assert actual_bundle == bundle_files, "Exported app differs from its audited manifest"
        assert audit_binary(app / NAME, selected_platform, architecture) == manifest["binary_audit"]
        info = plistlib.loads((app / "Info.plist").read_bytes())

    if "ipa" in manifest:
        assert selected_platform == "device"
        ipa = output / manifest["ipa"]["filename"]
        assert sha(ipa.read_bytes()) == manifest["ipa"]["sha256"]
        prefix = "Payload/" + NAME + ".app/"
        with zipfile.ZipFile(ipa) as archive:
            names = inventory(archive)
            expected = {prefix + name for name in bundle_names}
            assert names == expected, "Unexpected IPA members"
            if schema == 1:
                assert len(names) == 12
            for item in bundle_files:
                data = archive.read(prefix + item["path"])
                assert sha(data) == item["sha256"] and len(data) == item["byte_count"]
            info = plistlib.loads(archive.read(prefix + "Info.plist"))
            assert not any(name.endswith((".mobileprovision", ".dylib", ".c", ".h")) for name in names)
    else:
        assert schema == 2, "Historical preview requires its IPA"

    assert info["CFBundleIdentifier"] == BUNDLE_ID
    assert (info["CFBundleShortVersionString"], info["CFBundleVersion"]) == ("0.1.0", "1")
    assert info["CFBundleSupportedPlatforms"] == [
        "iPhoneOS" if selected_platform == "device" else "iPhoneSimulator"
    ]
    assert info["UIDeviceFamily"] == [1]

    source = output / manifest["corresponding_sources"]["filename"]
    assert sha(source.read_bytes()) == manifest["corresponding_sources"]["sha256"]
    with zipfile.ZipFile(source) as archive:
        names = inventory(archive)
        for item in [*manifest["sources"], *manifest["asset_input_hashes"]]:
            assert sha(archive.read(item["path"])) == item["sha256"], "Source input hash mismatch"
        assert {name for name in names if name.endswith(".swift")} == {
            item["path"] for item in manifest["sources"]
        }
        excluded_rainbow = "lara/views/new/EagleRainbowLoadingView.swift" if schema == 1 else RAINBOW_ORIGINAL
        assert excluded_rainbow not in names
        assert not any(name.endswith((".c", ".h", ".m", ".a", ".dylib", ".ipa")) for name in names)
        licenses = {"LICENSE", "lara/licenses/NOTICE_Dynamic_Notifications.txt"} if schema == 1 else set(LICENSE_SOURCES)
        assert licenses.issubset(names)
        if schema == 2:
            assert "scripts/eagle_project_paths.py" in names

    print(f"PASS: {selected_platform} preview identity, {len(bundle_files)} bundle files, "
          f"{manifest['compiled_input_count']} corresponding Swift inputs, hashes and licenses")
    if not static_only:
        qa = json.loads((output / "QA/PreviewQA.json").read_text())
        assert qa["result"] == "PASS" and len(qa["checks"]) == 33
        assert qa["scope"] == "interface-and-local-data-only"
        assert qa["nativeEngineIncluded"] is False and qa["systemChanges"] is False
        print("PASS: 33 local application QA checks")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--static-only", action="store_true",
                        help="Audit build artifacts without requiring a runtime QA report")
    arguments = parser.parse_args()
    verify(arguments.output, static_only=arguments.static_only)
