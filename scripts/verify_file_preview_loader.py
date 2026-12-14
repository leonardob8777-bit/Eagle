#!/usr/bin/env python3
"""Compare preview selection with the reference using simulated reads and image decoding."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_file_editor import verify_editor_migration
from verify_file_reader import verify_reader_migration
from verify_file_edit_safety import verify_edit_safety


def verify_source_migration(root):
    def previous(path):
        return subprocess.check_output(["git", "show", f"9d28946:{path}"], cwd=root, text=True)

    view_path = "lara/views/fm/FileView.swift"
    helper_path = "lara/views/fm/FileSystemHelpers.swift"
    view = previous(view_path)
    helper = previous(helper_path)
    preview = declaration(view, "enum santanderpreview")
    loaded = declaration(view, "struct santanderloadedfile")
    load = declaration(helper, "static func loadfile(")
    image = declaration(helper, "static func isimage(")
    media = declaration(helper, "static func ismedia(")
    moved_load = load.replace(load[:load.index(" {")], '''static func load(
        item: EagleFileItem,
        readsSandbox: Bool,
        readData: (String, Int) -> Data?,
        prepareMedia: (EagleFileItem, Int64) -> URL?,
        unreadableDetails: (String) -> String
    ) -> EagleLoadedFile''', 1)
    for before, after in (
        ("isimage(item)", "isImage(item)"), ("ismedia(item)", "isMedia(item)"),
        ("readdata(path: item.path, readsbx: readsbx, max: 8 * 1024 * 1024)", "readData(item.path, 8 * 1024 * 1024)"),
        ("readdata(path: item.path, readsbx: readsbx, max: 2 * 1024 * 1024)", "readData(item.path, 2 * 1024 * 1024)"),
        ("preparetemp(item: item, readsbx: readsbx, maxbytes: 128 * 1024 * 1024)", "prepareMedia(item, 128 * 1024 * 1024)"),
        ("santanderloadedfile", "EagleLoadedFile"), ("readsbx ?", "readsSandbox ?"),
        ("unreadabledetails(path: item.path)", "unreadableDetails(item.path)"),
        ("render(data: data)", "EagleFileContent.render(data: data)"),
    ):
        moved_load = moved_load.replace(before, after)
    expected_adapter = '''// File preview selection extracted from FileView.swift and FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation
import UIKit
import UniformTypeIdentifiers

''' + preview.replace("enum santanderpreview", "nonisolated enum EagleFilePreview") + "\n\n"
    expected_adapter += loaded.replace("struct santanderloadedfile", "nonisolated struct EagleLoadedFile").replace("santanderpreview", "EagleFilePreview")
    expected_adapter += "\n\nnonisolated enum EagleFilePreviewLoader {\n    " + moved_load + "\n\n    "
    expected_adapter += image.replace("isimage", "isImage").replace("santanderitem", "EagleFileItem") + "\n\n    "
    expected_adapter += media.replace("ismedia", "isMedia").replace("santanderitem", "EagleFileItem") + "\n}\n"
    adapter_path = app_source_path("EagleAdapters/Files/EagleFilePreviewLoader.swift")
    adapter = (root / adapter_path).read_text()
    assert verify_edit_safety(root)[adapter_path] == expected_adapter, "Preview selection, limits or model changed during extraction"
    before_downsampling = subprocess.check_output(
        ["git", "show", f"75e32de9:{adapter_path}"], cwd=root, text=True
    )
    assert adapter == before_downsampling.replace(
        "UIImage(data: data)", "EagleFileImagePreviewDecoder.decode(data)"
    ), "Only the bounded image decoder may differ from the verified preview"
    assert all(symbol not in adapter for symbol in ("santander", "laramgr", "EagleAccessManager", "vfs_", "RemoteCall", "DarkSword"))
    expected_view = view.replace(preview + "\n\n", "", 1).replace("\n" + loaded + "\n", "\n", 1)
    expected_view = expected_view.replace("santanderpreview", "EagleFilePreview").rstrip() + "\n"
    # Validate the editor extraction, then compare its reference with this migration.
    assert verify_editor_migration(root) == expected_view, "Viewer edit, save, ownership or export changed"
    expected_helper = helper.replace(load, '''static func loadfile(item: santanderitem, readsbx: Bool) -> EagleLoadedFile {
        EagleFilePreviewLoader.load(
            item: item,
            readsSandbox: readsbx,
            readData: { readdata(path: $0, readsbx: readsbx, max: $1) },
            prepareMedia: { preparetemp(item: $0, readsbx: readsbx, maxbytes: $1) },
            unreadableDetails: { unreadabledetails(path: $0) }
        )
    }''', 1)
    for original, old_name, new_name in ((image, "isimage", "isImage"), (media, "ismedia", "isMedia")):
        expected_helper = expected_helper.replace(original, "static func " + old_name + "(_ item: santanderitem) -> Bool {\n        EagleFilePreviewLoader." + new_name + "(item)\n    }", 1)
    # Verify the reader extraction before comparing its reference helper.
    assert verify_reader_migration(root) == expected_helper, "Read/write or temporary-copy integration changed"
    return view, helper


def main():
    root = Path(__file__).resolve().parents[1]
    _, helper = verify_source_migration(root)
    methods = "\n\n".join(declaration(helper, marker).replace("static func", "func", 1) for marker in (
        "static func loadfile(", "static func isimage(", "static func ismedia(", "static func render(",
    ))
    adapter = (root / app_source_path("EagleAdapters/Files/EagleFilePreviewLoader.swift")).read_text()
    # The host has no UIKit. Only image decoding is substituted; branching,
    # UTType classification and content formatting are production Swift code.
    adapter = adapter.replace("import UIKit\n", "", 1)
    fixture = (root / "scripts/verify_file_preview_loader.swift").read_text()
    fixture += "\nnonisolated extension LegacyPreview {\n" + methods + "\n}\n"
    # Compile the actual integration wrapper as well, with the same read fixture.
    current = (root / app_source_path("EagleAdapters/Files/EagleFileContentAccess.swift")).read_text()
    bound = declaration(current, "func load(")
    # Check the direct component bindings, then use scratch fixture metadata
    # so both the archived and current flows can run without device access.
    for production, simulated in (
        ("unreadableDetails: EagleFileMetadata.unreadableDetails,", "unreadableDetails: { unreadabledetails(path: $0) },"),
        ("return EagleFileReader.sandboxFileSize(path: path)", "return sbxfilesize(path: path)"),
        ("outsideFileSize(path)", "vfs_filesize(path)"),
    ):
        assert bound.count(production) == 1
        bound = bound.replace(production, simulated, 1)
    fixture += "\nnonisolated extension BoundPreview {\n" + bound + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-preview-loader-") as directory:
        work = Path(directory)
        (work / "Adapter.swift").write_text(adapter)
        (work / "Fixture.swift").write_text(fixture)
        executable = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(work / "Adapter.swift"), str(work / "Fixture.swift"),
            str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileContent.swift")), "-o", str(executable),
        ], check=True, timeout=55)
        subprocess.run([str(executable)], check=True, timeout=20)


if __name__ == "__main__":
    main()
