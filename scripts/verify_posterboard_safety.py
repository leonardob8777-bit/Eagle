#!/usr/bin/env python3
"""Check preference preservation and ownership of wallpaper staging on scratch files."""
from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


def verify_source_changes(repo):
    path = "lara/EagleServices/Wallpapers/EaglePosterBoardWriter.swift"
    previous = subprocess.check_output(["git", "show", f"586a55d:{path}"], cwd=repo, text=True)
    current = (repo / path).read_text()
    old_refresh = declaration(previous, "    private static func requestPosterBoardRefresh()")
    new_refresh = declaration(current, "    private static func requestPosterBoardRefresh()")
    before = old_refresh.index("            var values:")
    after = old_refresh.index('            log("(wallpaper) requested PosterBoard', before)
    assert new_refresh == old_refresh[:before] + "            try writeRefreshPreferences(at: preferences)\n" + old_refresh[after:]
    old_import = declaration(previous, "    private static func importThroughLaraBridge(")
    new_import = declaration(current, "    private static func importThroughLaraBridge(")
    expected = old_import.replace('''        let staging = documents.appendingPathComponent(
            destination.lastPathComponent,
            isDirectory: true
        )
''', "", 1).replace("        var importCompleted = false", "        var importCompleted = false\n        var importAttempted = false", 1)
    expected = expected.replace("if !importCompleted && canVerify", "if importAttempted && !importCompleted && canVerify", 1)
    expected = expected.replace("            try? fm.removeItem(at: staging)\n", "", 1)
    expected = expected.replace('''        try fm.copyItem(at: descriptor, to: staging)
        var resultingURL: NSURL?
        try fm.trashItem(at: staging, resultingItemURL: &resultingURL)''', '''        try withStagedDescriptor(
            descriptor: descriptor, destinationName: destination.lastPathComponent,
            documents: documents
        ) { staging in
            var resultingURL: NSURL?
            importAttempted = true
            try fm.trashItem(at: staging, resultingItemURL: &resultingURL)''', 1)
    begin = expected.index("        guard canVerify else {")
    end = expected.rfind("\n    }")
    expected = expected[:begin] + "".join("    " + line if line.strip() else line for line in expected[begin:end].splitlines(keepends=True)) + "\n        }" + expected[end:]
    assert new_import == expected, "PosterBoard import routing/readback changed outside staged-copy ownership"
    normalized = current.replace(new_refresh, old_refresh, 1).replace(new_import, old_import, 1)
    for marker in ("    private static func writeRefreshPreferences(", "    private static func withStagedDescriptor<T>("):
        if "writeRefreshPreferences" in marker:
            # Default reader/writer closures contain braces in the signature.
            start = normalized.index(marker)
            opening = normalized.index("\n    ) throws {", start) + len("\n    ) throws ")
            end, depth = opening + 1, 1
            while depth:
                depth += (normalized[end] == "{") - (normalized[end] == "}")
                end += 1
            method = normalized[start:end]
        else:
            method = declaration(normalized, marker)
        # Remove the corresponding helper documentation and implementation.
        start = normalized.index(method)
        if marker.endswith("withStagedDescriptor<T>("):
            comment = "    /// Finish the copy in a private directory before moving it into the import path.\n"
            assert normalized[start - len(comment):start] == comment
            normalized = normalized[:start - len(comment)] + normalized[start:]
        normalized = normalized.replace(method + "\n\n", "", 1)
    assert normalized == previous, "Writer changed outside preference preservation/staging fixes"
    return previous


def main():
    repo = Path(__file__).resolve().parents[1]
    verify_source_changes(repo)
    writer = (repo / "lara/EagleServices/Wallpapers/EaglePosterBoardWriter.swift").read_text()
    fixture = (repo / "scripts/verify_posterboard_safety.swift").read_text()
    with tempfile.TemporaryDirectory(prefix="eagle-poster-safety-") as directory:
        work = Path(directory)
        code = work / "Checks.swift"
        code.write_text(writer + "\n" + fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
            "-default-isolation", "MainActor", "-warnings-as-errors",
            str(repo / "lara/EagleCore/Localization/EagleLocalization.swift"),
            str(repo / "lara/EagleCore/Wallpapers/EagleAnimatedWallpaperError.swift"),
            str(code), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=20)


if __name__ == "__main__":
    main()
