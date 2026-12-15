#!/usr/bin/env python3
"""Exercise the real Styles Passcode mutation journal across process exits."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
VIEW = ROOT / app_source_path("views/styles/CompleteStylesView.swift")


def block(source: str, marker: str) -> str:
    start = source.index(marker)
    index = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[index] == "{") - (source[index] == "}")
        index += 1
    return source[start:index]


source = VIEW.read_text()
apply = block(source, "    static func apply(\n        images:")
restore_snapshot = block(source, "    static func restoreSnapshot(_ files:")
restore_originals = block(source, "    static func restoreOriginals() throws -> Bool")
assert apply.index("EagleStylePasscodeMutationJournal.shared.markActive()") < apply.index("fileAccess.write(path, image)")
assert restore_snapshot.index("files.allSatisfy({ currentTargets.contains($0.path) })") < restore_snapshot.index("rearmReleasedOriginalsIfNeeded(currentTargets: currentTargets)")
assert restore_snapshot.index("rearmReleasedOriginalsIfNeeded(currentTargets: currentTargets)") < restore_snapshot.index("journal.markActive()") < restore_snapshot.index("EagleAccessManager.shared.overwriteFile")
assert restore_originals.index("EagleStylePasscodeMutationJournal.shared.markReleased") < restore_originals.index("CompletePasscodeOriginalStore.shared.clear()")
assert restore_originals.index("EagleStylePasscodeMutationJournal.shared.load()") < restore_originals.index("EaglePasscodeThemeManager.shared.restoreAll")

with tempfile.TemporaryDirectory(prefix="eagle-style-passcode-mutation-") as temporary:
    work = Path(temporary)
    executable = work / "verify"
    main = work / "main.swift"
    main.write_text((ROOT / "scripts/verify_style_passcode_mutation_journal.swift").read_text())
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors",
        str(ROOT / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
        str(ROOT / app_source_path("EagleAdapters/Styles/EagleStylePasscodeMutationJournal.swift")),
        str(main),
        "-o", str(executable),
    ], check=True, timeout=120)
    directory = work / "EagleCompleteStyles"
    for step in ("active", "reopen-active", "reopen-released", "corrupt", "symlink"):
        subprocess.run([str(executable), str(directory), step], check=True, timeout=60)
print("PASS: Styles Passcode mutation journal source ordering and process restart")
