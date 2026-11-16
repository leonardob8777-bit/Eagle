#!/usr/bin/env python3
"""Verify the real directory store with simulated reads and controlled completion order."""
from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
store = (root / "lara/EagleServices/Files/EagleDirectoryStore.swift").read_text()
view = (root / "lara/views/fm/DirectoryView.swift").read_text()
assert "final class santanderdirmodel" not in view
assert "@StateObject private var model: EagleDirectoryStore" in view
assert "StateObject(wrappedValue: EagleDirectoryStore(item: item, readsbx: readsbx, writevfs: writevfs))" in view
assert "guard self.latestRequest == request else { return }" in store

reference = subprocess.check_output(
    ["git", "show", "2c4bfc2:lara/views/fm/DirectoryView.swift"], cwd=root, text=True,
)
original_model = declaration(reference, "final class santanderdirmodel:")
expected = original_model.replace("santanderdirmodel", "EagleDirectoryStore")
expected = expected.replace("santanderitem", "EagleFileItem").replace("santandersort", "EagleFileSortOrder")
expected = expected.replace(
    "    var recsearch = false\n",
    "    var recsearch = false\n    private var latestRequest: UUID?\n",
)
expected = expected.replace(
    '    func load(query: String = "") {\n',
    '    func load(query: String = "") {\n        let request = UUID()\n        latestRequest = request\n',
)
expected = expected.replace(
    "            DispatchQueue.main.async {\n",
    "            DispatchQueue.main.async {\n                guard self.latestRequest == request else { return }\n",
)
expected = expected.replace('''            let shown = santanderfs.filteritems(
                all: listing.items,
                base: item.path,
                query: query,
                showhidden: showhidden,
                recsearch: recsearch,
                sort: sort,
                readsbx: readsbx
            )
            let empty = santanderfs.emptymessage(
                shown: shown,
                all: listing.items,
                query: query,
                showhidden: showhidden,
                fallback: listing.empty
            )''', '''            let shown = EagleFileCollection.visible(
                all: listing.items,
                query: query,
                showsHiddenFiles: showhidden,
                sort: sort,
                recursiveSearch: recsearch && readsbx
                    ? { EagleFilePaths.recursiveSearch(root: item.path, query: $0) }
                    : nil
            )
            let empty = EagleFileCollection.emptyMessage(
                shown: shown,
                all: listing.items,
                query: query,
                showsHiddenFiles: showhidden,
                fallback: listing.empty
            )''')
assert declaration(store, "final class EagleDirectoryStore:") == expected
expected_view = reference.replace(original_model + "\n\n", "", 1)
for before, after in (
    ("santanderdirmodel", "EagleDirectoryStore"),
    ("santandernav", "EagleFileNavigation"),
    ("santanderclipitem", "EagleFileClipboardItem"),
    ("santanderclip", "EagleFileClipboard"),
    ("santandermsg", "EagleFileMessage"),
    ("santanderfs.uniquepath(base: base)", "EagleFilePaths.availableCopyPath(base: base)"),
):
    expected_view = expected_view.replace(before, after)
assert view == expected_view

with tempfile.TemporaryDirectory(prefix="eagle-directory-store-") as temporary:
    work = Path(temporary)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / "scripts/verify_directory_store.swift"), str(root / "lara/EagleServices/Files/EagleDirectoryStore.swift"),
        str(root / "lara/EagleCore/Files/EagleFileCollection.swift"),
        str(root / "lara/EagleCore/Files/EagleFileItem.swift"),
        str(root / "lara/EagleCore/Files/EagleFileInformation.swift"),
        str(root / "lara/EagleCore/Files/EagleFileModels.swift"),
        str(root / "lara/EagleAdapters/Files/EagleFileClipboard.swift"),
        str(root / "lara/EagleAdapters/Files/EagleFileDocument.swift"),
        str(root / "lara/EagleAdapters/Files/EagleFileNavigation.swift"),
        str(root / "lara/EagleAdapters/Files/EagleFilePaths.swift"),
        str(root / "lara/config/LegacyFileManagerTypes.swift"), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary), temporary], check=True, timeout=20)
