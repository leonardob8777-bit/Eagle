#!/usr/bin/env python3
"""Verify the real directory store with simulated reads and controlled completion order."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
store_path = app_source_path("EagleServices/Files/EagleDirectoryStore.swift")
view_path = app_source_path("views/fm/DirectoryView.swift")
store = (root / store_path).read_text()
view = (root / view_path).read_text()

def reference(path):
    return subprocess.check_output(["git", "show", f"01d28ce:{path}"], cwd=root, text=True)

original = reference("lara/EagleServices/Files/EagleDirectoryStore.swift")
expected = original.replace(
    "final class EagleDirectoryStore: ObservableObject {\n",
    "final class EagleDirectoryStore: ObservableObject {\n"
    "    typealias ReadDirectory = @Sendable (EagleFileItem, Bool) -> EagleDirectoryListing\n\n", 1
).replace(
    "    private var latestRequest: UUID?\n",
    "    private var latestRequest: UUID?\n    private let readDirectory: ReadDirectory\n", 1
).replace(
    "init(item: EagleFileItem, readsbx: Bool, writevfs: Bool)",
    "init(item: EagleFileItem, readsbx: Bool, writevfs: Bool, readDirectory: @escaping ReadDirectory)", 1
).replace(
    "        self.writevfs = writevfs\n",
    "        self.writevfs = writevfs\n        self.readDirectory = readDirectory\n", 1
).replace(
    "        let recsearch = recsearch\n",
    "        let recsearch = recsearch\n        let readDirectory = readDirectory\n", 1
).replace(
    "santanderfs.listdir(item: item, readsbx: readsbx)",
    "readDirectory(item, readsbx)", 1
)
assert store == expected, "Directory presentation or request ownership changed"
assert "santanderfs" not in store and "EagleFileManagerAccess" not in store

expected_view = reference("lara/views/fm/DirectoryView.swift").replace(
    "StateObject(wrappedValue: EagleDirectoryStore(item: item, readsbx: readsbx, writevfs: writevfs))",
    """StateObject(wrappedValue: EagleDirectoryStore(
            item: item, readsbx: readsbx, writevfs: writevfs,
            readDirectory: { EagleDirectoryListingSource.live(item: $0, readsSandbox: $1) }
        ))""", 1
)
for action, call in (
    ("rename", "            guard let dest = try EagleFilePaths.renamePath(item: entry, to: newname) else { return }"),
    ("newfolder", "            let dest = try EagleFilePaths.newItemPath(name: name, in: item.path)"),
    ("newfile", "            let dest = try EagleFilePaths.newItemPath(name: name, in: item.path)"),
):
    old = declaration(expected_view, f"private func {action}(")
    start = old.index("        let trimmed")
    end = old.index("        do {\n", start) + len("        do {\n")
    expected_view = expected_view.replace(old, old[:start] + "        do {\n" + call + "\n" + old[end:], 1)
for action, plan in (
    ("paste", "            let dest = try EagleFilePaths.pastePath(item: clipitem, in: item.path, replacing: replace)"),
    ("replace", "            let dest = try EagleFilePaths.replacementPath(item: clipitem, at: entry.path)"),
):
    old = declaration(expected_view, f"private func {action}(")
    start = old.index("        if clipitem.isdir")
    end = old.index("        do {\n", start) + len("        do {\n")
    mutations = old[end:]
    if action == "replace":
        mutations = mutations.replace("atPath: entry.path", "atPath: dest").replace("toPath: entry.path", "toPath: dest")
    expected_view = expected_view.replace(old, old[:start] + "        do {\n" + plan + "\n" + mutations, 1)
for condition, replacing in (
    ("replace && FileManager.default.fileExists(atPath: dest)", "replace"),
    ("FileManager.default.fileExists(atPath: dest)", "true"),
):
    previous_copy = f"""            if {condition} {{
                try santanderfs.removeItemClearingImmutable(atPath: dest)
            }}
            try FileManager.default.copyItem(atPath: clipitem.path, toPath: dest)"""
    current_copy = f"""            try EagleLocalFileCopy.copy(
                from: URL(fileURLWithPath: clipitem.path), to: URL(fileURLWithPath: dest),
                replacing: {replacing}
            ) {{ destination in
                santanderfs.clearImmutableIfPossible(atPath: destination.path)
            }}"""
    assert expected_view.count(previous_copy) == 1
    expected_view = expected_view.replace(previous_copy, current_copy, 1)
old_upload = """            if FileManager.default.fileExists(atPath: dest) {
                try santanderfs.removeItemClearingImmutable(atPath: dest)
            }
            try FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: dest))"""
assert expected_view.count(old_upload) == 1
expected_view = expected_view.replace(
    old_upload, "            try EagleLocalFileCopy.copy(from: url, to: URL(fileURLWithPath: dest))", 1
)
for previous, current in (
    ("""            guard let dest = try EagleFilePaths.renamePath(item: entry, to: newname) else { return }
            santanderfs.clearImmutableIfPossible(atPath: entry.path)
            try FileManager.default.moveItem(atPath: entry.path, toPath: dest)""",
     """            let renamed = try EagleLocalFileChanges.rename(item: entry, to: newname) { path in
                santanderfs.clearImmutableIfPossible(atPath: path)
            }
            guard renamed else { return }"""),
    ("""            let dest = try EagleFilePaths.newItemPath(name: name, in: item.path)
            try FileManager.default.createDirectory(atPath: dest, withIntermediateDirectories: false, attributes: nil)""",
     "            try EagleLocalFileChanges.createFolder(name: name, in: item.path)"),
    ("""            let dest = try EagleFilePaths.newItemPath(name: name, in: item.path)
            try Data(text.utf8).write(to: URL(fileURLWithPath: dest), options: .atomic)""",
     "            try EagleLocalFileChanges.createFile(name: name, in: item.path, text: text)"),
):
    assert expected_view.count(previous) == 1
    expected_view = expected_view.replace(previous, current, 1)
assert expected_view.count("santanderfs.clearImmutableIfPossible(") == 5
expected_view = expected_view.replace(
    "santanderfs.clearImmutableIfPossible(", "EagleLocalFileAttributes.clearImmutableIfPossible("
)
previous_remove = "try santanderfs.removeItemClearingImmutable(atPath: entry.path)"
assert expected_view.count(previous_remove) == 1
expected_view = expected_view.replace(previous_remove, "try EagleLocalFileChanges.remove(at: entry.path)", 1)
for old, new in (
    ("entry.path.withCString { apfs_mod($0, mode) == 0 }",
     "EagleFilePermissionsServices.live.changeMode(path: entry.path, mode: mode)"),
    ("entry.path.withCString { apfs_own($0, uid, gid) == 0 }",
     "EagleFilePermissionsServices.live.changeOwner(path: entry.path, uid: uid, gid: gid)"),
):
    assert expected_view.count(old) == 1
    expected_view = expected_view.replace(old, new, 1)
assert project_previous_project_banner(view) == expected_view, "Directory controls changed outside verified read and local operation composition"
assert "santanderfs" not in view, "Directory screen regained a dependency on the inherited helper"

with tempfile.TemporaryDirectory(prefix="eagle-directory-store-") as temporary:
    work = Path(temporary)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / "scripts/verify_directory_store.swift"), str(root / store_path),
        str(root / app_source_path("EagleCore/Files/EagleFileCollection.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileModels.swift")),
        str(root / app_source_path("EagleAdapters/Files/EagleFilePaths.swift")),
        "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary), temporary], check=True, timeout=20)
