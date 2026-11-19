#!/usr/bin/env python3
"""Compare the real editor state and save integration against the reference with simulated writes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_file_edit_safety import verify_edit_safety


def verify_editor_migration(root):
    path = "lara/views/fm/FileView.swift"
    previous = subprocess.check_output(["git", "show", f"36973e8:{path}"], cwd=root, text=True)
    expected = previous.replace('''    @State private var editing = false
    @State private var editable = false
    @State private var text = ""
    @State private var original = ""
''', '''    @State private var editor = EagleFileEditor()
''', 1)
    for before, after in (
        ("if editing && canedit {", "if editor.isEditing && canedit {"),
        ("TextEditor(text: $text)", "TextEditor(text: $editor.text)"),
        ('Button(editing ? "Save" : "Edit")', 'Button(editor.isEditing ? "Save" : "Edit")'),
        ("if editing {", "if editor.isEditing {"),
        ('''                text = loaded.text
                original = loaded.text
                editable = loaded.editable''', '''                editor.receive(text: loaded.text, editable: loaded.editable)'''),
    ):
        expected = expected.replace(before, after, 1)
    expected = expected.replace(declaration(previous, "    private func startedit()"), '''    private func startedit() {
        guard editor.beginEditing() else {
            msg = EagleFileMessage(title: "Edit Unavailable", text: "This file type isn't editable in the viewer.")
            return
        }
    }''', 1)
    expected = expected.replace(declaration(previous, "    private func save()"), '''    private func save() {
        let result = editor.save(path: item.path) { data in
            santanderfs.writefile(path: item.path, data: data, readsbx: readsbx, writevfs: writevfs)
        }
        switch result {
        case .saved:
            preview = .text(editor.text, true)
            msg = EagleFileMessage(title: "Saved", text: "File updated.")
            if !readsbx {
                exporturl = santanderfs.preparetemp(item: item, readsbx: readsbx, maxbytes: 128 * 1024 * 1024)
                resources.retainCreatedFile(exporturl)
            }
        case .invalidPropertyList:
            msg = EagleFileMessage(title: "Save Failed", text: "Invalid plist format.")
        case .writeFailed:
            msg = EagleFileMessage(title: "Save Failed", text: writevfs ? "VFS overwrite failed." : "Unable to write file.")
        }
    }''', 1)
    current_view = verify_edit_safety(root)[app_source_path("views/fm/FileView.swift")]
    assert current_view == expected, "Viewer changed outside editor state, validation and save delegation"
    core = (root / app_source_path("EagleCore/Files/EagleFileEditor.swift")).read_text()
    assert [line for line in core.splitlines() if line.startswith("import ")] == ["import Foundation"]
    assert all(symbol not in core for symbol in (
        "SwiftUI", "UIKit", "santander", "laramgr", "EagleAccessManager", "RemoteCall", "vfs_", "FileManager", "UserDefaults",
    )), "Editor gained a UI, storage or native engine dependency"
    return previous


def main():
    root = Path(__file__).resolve().parents[1]
    previous = verify_editor_migration(root)
    current = (root / app_source_path("views/fm/FileView.swift")).read_text()
    fixture = (root / "scripts/verify_file_editor.swift").read_text()
    for name, view in (("ReferenceEditor", previous), ("CurrentEditor", current)):
        # Use the exact production handlers. Only their file-access receiver is
        # substituted; all writes/exports are recorded without accessing files.
        methods = "\n\n".join(declaration(view, marker) for marker in (
            "    private func startedit()", "    private func save()",
        ))
        methods = methods.replace("private func", "func").replace("santanderfs.", "access.")
        if name == "CurrentEditor":
            for production, simulated in (
                ("EagleFileContentServices.live.write(path: item.path, data: data, readsSandbox: readsbx, writesVFS: writevfs)",
                 "access.writefile(path: item.path, data: data, readsbx: readsbx, writevfs: writevfs)"),
                ("EagleFileContentServices.live.prepareTemporary(item: item, readsSandbox: readsbx, maximumSize: 128 * 1024 * 1024)",
                 "access.preparetemp(item: item, readsbx: readsbx, maxbytes: 128 * 1024 * 1024)"),
            ):
                assert methods.count(production) == 1
                methods = methods.replace(production, simulated, 1)
        fixture += "\nextension " + name + " {\n" + methods + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-file-editor-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(root / app_source_path("EagleCore/Files/EagleFileEditor.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileModels.swift")), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
