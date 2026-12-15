#!/usr/bin/env python3
"""Exercise serialized directory results, cancellation and presentation with fake reads."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/fm/DirectoryView.swift")).read_text()
assert view.count("let nativeRow = model.displayedNativeRow(for: entry)") == 1
assert view.count("copy(entry, nativeRow: nativeRow)") == 1, \
    "VFS Copy must capture the row token when its context menu is built"
assert view.count("replace(entry, nativeRow: nativeRow)") == 1, \
    "Replace must capture the row token when its context menu is built"
copy = view[view.index("    private func copy("):view.index("    private func rename(")]
assert "model.vfsSourceReservation(for: nativeRow)" in copy
assert "source = .sandbox" in copy and "source = .vfs(reservation: reservation)" in copy
assert "clip.set(item:" in copy and "clip.item =" not in copy
replace = view[view.index("    private func replace("):view.index("    private func delete(")]
assert replace.index("guard row.item == entry") < replace.index("model.withDisplayedVFSWrite(for: row)") \
    < replace.index("copied.source.withCurrentSession") \
    < replace.index("EagleFileManagerAccess.live.overwrite(at: row.item.path"), \
    "VFS Replace used an unbound path or selected the current listing at action time"
with tempfile.TemporaryDirectory(prefix="eagle-directory-store-") as temporary:
    work = Path(temporary)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / "scripts/verify_directory_store.swift"),
        str(root / app_source_path("EagleServices/Files/EagleDirectoryStore.swift")),
        str(root / app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileBrowserReadReservation.swift")),
        str(root / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileCollection.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileModels.swift")),
        str(root / app_source_path("EagleAdapters/Files/EagleFilePaths.swift")),
        "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary), temporary], check=True, timeout=20)
