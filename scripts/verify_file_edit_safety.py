#!/usr/bin/env python3
"""Verify read completeness and empty editor data without device/native access."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_file_content_bindings import verify_content_migration


def verify_local_mutation_migration(root):
    path = "lara/views/fm/FileSystemHelpers.swift"
    previous = subprocess.check_output(["git", "show", "18d896a:" + path], cwd=root, text=True)
    expected = previous
    for marker in ("static func clearImmutableIfPossible(", "static func removeItemClearingImmutable("):
        method = "    " + declaration(previous, marker) + "\n\n"
        assert expected.count(method) == 1
        expected = expected.replace(method, "", 1)
    call = "            clearImmutableIfPossible(atPath: path)"
    assert expected.count(call) == 1
    expected = expected.replace(call, "            EagleLocalFileAttributes.clearImmutableIfPossible(atPath: path)", 1)
    assert verify_content_migration(root)["helper"] == expected, "Read, write or preview bindings changed outside local mutation extraction"
    return previous


def verify_edit_safety(root):
    # Freeze the rest of each file while exercising the intentional method
    # changes with production Swift below. No duplicated method implementation.
    scopes = {
        "EagleAdapters/Files/EagleFilePreviewLoader.swift": ["static func load("],
        "views/fm/FileSystemHelpers.swift": ["static func loadfile("],
        "views/fm/FileView.swift": ["    private func save()"],
        "EagleCore/Files/EagleFileEditor.swift": ["mutating func save("],
    }
    references = {}
    for relative, markers in scopes.items():
        path = app_source_path(relative)
        previous = subprocess.check_output(["git", "show", "586a55d:lara/" + relative], cwd=root, text=True)
        if path.endswith("FileSystemHelpers.swift"):
            current = verify_local_mutation_migration(root)
        elif path.endswith("FileView.swift"):
            current = verify_content_migration(root)["view"]
        else:
            current = (root / path).read_text()
        normalized = current
        for marker in markers:
            normalized = normalized.replace(declaration(current, marker), declaration(previous, marker), 1)
        if path.endswith("EagleFileEditor.swift"):
            assert normalized.count("    case editUnavailable\n") == 1
            normalized = normalized.replace("    case editUnavailable\n", "", 1)
        expected = previous
        if path.endswith("FileSystemHelpers.swift"):
            # Later extractions removed these directory and metadata methods.
            # All other helper code still compares.
            for name in (
                "filteritems", "emptymessage", "recsearchsbx", "uniquepath",
                "listdir", "listsbx", "appnamecache", "bundleappname", "bundleidforcontainer",
                "fileDetails", "isimage", "ismedia", "render", "unreadabledetails", "sbxfilesize",
            ):
                method = declaration(expected, f"static func {name}(")
                expected = expected.replace("    " + method + "\n", "", 1).replace("\n\n\n", "\n\n")
            expected = expected.removesuffix("\n\n}\n") + "\n}\n" if expected.endswith("\n\n}\n") else expected
            expected = expected.replace("import UniformTypeIdentifiers\n", "", 1)
        assert normalized == expected, "Unexpected change outside approved methods: " + path
        references[path] = previous
    return references


def main():
    root = Path(__file__).resolve().parents[1]
    verify_edit_safety(root)
    adapter = (root / app_source_path("EagleAdapters/Files/EagleFilePreviewLoader.swift")).read_text().replace("import UIKit\n", "", 1)
    with tempfile.TemporaryDirectory(prefix="eagle-editor-safety-") as temporary:
        work = Path(temporary)
        source = work / "Adapter.swift"
        source.write_text(adapter)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(root / "scripts/verify_file_edit_safety.swift"),
            str(root / app_source_path("EagleCore/Files/EagleFileEditor.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileContent.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
            str(root / app_source_path("EagleAdapters/Files/EagleFileReader.swift")), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), temporary], check=True, timeout=30)

if __name__ == "__main__":
    main()
