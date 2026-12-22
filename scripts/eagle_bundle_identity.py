"""Known application identities for the independent app and local transfer bridge."""
import json
from pathlib import Path
import subprocess

CURRENT_BUNDLE_ID = "app.eagle.personalization"
LEGACY_BUNDLE_ID = "com.leonardobaptiste.laracustom"
BRIDGE_PROJECT = "EagleMigrationBridge/EagleMigrationBridge.xcodeproj/project.pbxproj"
EXECUTABLES = {CURRENT_BUNDLE_ID: "Eagle", LEGACY_BUNDLE_ID: "EagleTransfer"}


def expected_executable(info):
    identifier = info.get("CFBundleIdentifier")
    assert identifier in EXECUTABLES, "Unexpected application bundle identity"
    executable = EXECUTABLES[identifier]
    assert info.get("CFBundleExecutable") == executable, \
        "Application identity does not match its main/transfer role"
    return executable


def application_configurations(path: Path):
    project = json.loads(subprocess.check_output(
        ["/usr/bin/plutil", "-convert", "json", "-o", "-", str(path)], text=True
    ))
    objects = project["objects"]
    root = objects[project["rootObject"]]
    applications = [objects[key] for key in root["targets"]
                    if objects[key].get("productType") == "com.apple.product-type.application"]
    assert len(applications) == 1, "Expected one explicit application target per project"
    target = applications[0]
    configurations = objects[target["buildConfigurationList"]]["buildConfigurations"]
    return {objects[key]["name"]: objects[key]["buildSettings"] for key in configurations}
