#!/usr/bin/env python3
"""Check explicit main/export-only bridge identities and shared schemes without building."""
import json
import argparse
import plistlib
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

from eagle_bundle_identity import (
    BRIDGE_PROJECT, CURRENT_BUNDLE_ID, LEGACY_BUNDLE_ID, application_configurations,
    expected_executable,
)

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--bridge-app", type=Path, help="Inspect only the local export bridge artifact")
args = parser.parse_args()
for relative, identity, product, display in (
    ("Eagle.xcodeproj/project.pbxproj", CURRENT_BUNDLE_ID, "Eagle", "Eagle"),
    (BRIDGE_PROJECT, LEGACY_BUNDLE_ID, "EagleTransfer", "Eagle Transfer"),
):
    path = ROOT / relative
    configurations = application_configurations(path)
    assert set(configurations) == {"Debug", "Release"}
    for settings in configurations.values():
        assert settings["PRODUCT_BUNDLE_IDENTIFIER"] == identity
        assert settings["PRODUCT_NAME"] == product
        assert settings["INFOPLIST_KEY_CFBundleDisplayName"] == display
        assert settings["MARKETING_VERSION"] == "1.0.8"
        expected_build = "109" if product == "Eagle" else "107"
        assert str(settings["CURRENT_PROJECT_VERSION"]) == expected_build
        assert settings["IPHONEOS_DEPLOYMENT_TARGET"] == "16.0"
    data = json.loads(subprocess.check_output(
        ["plutil", "-convert", "json", "-o", "-", str(path)], text=True
    ))
    objects = data["objects"]
    project = objects[data["rootObject"]]
    target = project["targets"][0]
    scheme = path.parent / "xcshareddata/xcschemes" / (product + ".xcscheme")
    references = ET.parse(scheme).findall(".//BuildableReference")
    assert references and all(ref.attrib["BlueprintIdentifier"] == target for ref in references)
    assert all(ref.attrib["BuildableName"] == product + ".app" for ref in references)
    if product == "EagleTransfer":
        phases = [objects[key] for key in objects[target]["buildPhases"]]
        assert all(phase["isa"] != "PBXShellScriptBuildPhase" for phase in phases)
        sources = next(phase for phase in phases if phase["isa"] == "PBXSourcesBuildPhase")
        paths = {objects[objects[key]["fileRef"]]["path"] for key in sources["files"]}
        assert paths == {
            "EagleMigrationBridgeApp.swift",
            "../EagleSources/views/migration/EagleDataTransferView.swift",
            "../EagleSources/EagleCore/Migration/EagleMigrationArchive.swift",
            "../EagleSources/EagleCore/Migration/EagleMigrationDataPolicy.swift",
            "../EagleSources/EagleCore/Migration/EagleIdentityMigrationService.swift",
            "../EagleSources/EagleCore/Archives/EagleZIPArchive.swift",
            "../EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift",
        }, "The transfer bridge must keep an explicit local-data-only source list"
        references = [obj.get("path", "") for obj in objects.values()
                      if obj.get("isa") == "PBXFileReference"]
        assert not any("/kexploit/" in name or name.endswith((".m", ".a", ".dylib"))
                       for name in references), "Native implementation entered the data bridge"
        frameworks = next(phase for phase in phases if phase["isa"] == "PBXFrameworksBuildPhase")
        links = {objects[objects[key]["fileRef"]]["path"] for key in frameworks["files"]}
        assert links == {"usr/lib/libz.tbd"}
        assert all("CODE_SIGN_ENTITLEMENTS" not in settings for settings in configurations.values())
        app = (path.parent.parent / "EagleMigrationBridgeApp.swift").read_text()
        assert "EagleDataTransferView(mode: .export)" in app
        assert "EagleApp(" not in app

print("PASS: main Eagle identity and export-only legacy bridge are separate; shared schemes and local source allowlist match")

if args.bridge_app is not None:
    app = args.bridge_app.resolve(strict=True)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    assert info["CFBundleIdentifier"] == LEGACY_BUNDLE_ID
    assert info["CFBundleDisplayName"] == "Eagle Transfer"
    assert (info["CFBundleShortVersionString"], info["CFBundleVersion"]) == ("1.0.8", "107")
    executable = app / expected_executable(info)
    assert not any(path.suffix in {".dylib", ".a", ".m", ".h"} for path in app.rglob("*")), \
        "Export-only bridge contains a native input or library"
    imports = subprocess.check_output(["otool", "-L", str(executable)], text=True)
    for line in imports.splitlines():
        if not line[:1].isspace():
            continue
        library = line.strip().split(" (", 1)[0]
        assert library.startswith(("/System/Library/", "/usr/lib/")), \
            "Export bridge depends on a bundled or non-system library"
    symbols = subprocess.check_output(["nm", "-u", str(executable)], text=True)
    assert not any(value in symbols for value in (
        "RemoteCall", "ds_kread", "ds_kwrite", "eagle_rc_", "grabkernel", "xpf_",
    )), "Export bridge imports a native engine symbol"
    print("PASS: built export bridge has its legacy identity, system-library imports and no native engine inputs")
