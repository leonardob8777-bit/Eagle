#!/usr/bin/env python3
"""Verify the real directory store with simulated reads and controlled completion order."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
store_path = "lara/EagleServices/Files/EagleDirectoryStore.swift"
view_path = "lara/views/fm/DirectoryView.swift"
store = (root / store_path).read_text()
view = (root / view_path).read_text()

def reference(path):
    return subprocess.check_output(["git", "show", f"01d28ce:{path}"], cwd=root, text=True)

original = reference(store_path)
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

expected_view = reference(view_path).replace(
    "StateObject(wrappedValue: EagleDirectoryStore(item: item, readsbx: readsbx, writevfs: writevfs))",
    """StateObject(wrappedValue: EagleDirectoryStore(
            item: item, readsbx: readsbx, writevfs: writevfs,
            readDirectory: { EagleDirectoryListingSource.live(item: $0, readsSandbox: $1) }
        ))""", 1
)
assert view == expected_view, "Directory controls changed outside read source composition"

with tempfile.TemporaryDirectory(prefix="eagle-directory-store-") as temporary:
    work = Path(temporary)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / "scripts/verify_directory_store.swift"), str(root / "lara/EagleServices/Files/EagleDirectoryStore.swift"),
        str(root / "lara/EagleCore/Files/EagleFileCollection.swift"),
        str(root / "lara/EagleCore/Files/EagleFileItem.swift"),
        str(root / "lara/EagleCore/Files/EagleFileModels.swift"),
        str(root / "lara/EagleAdapters/Files/EagleFilePaths.swift"),
        "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary), temporary], check=True, timeout=20)
