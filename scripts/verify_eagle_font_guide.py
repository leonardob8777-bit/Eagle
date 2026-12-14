#!/usr/bin/env python3
"""Verify the local repository guide against the real decoder, without downloads."""
from pathlib import Path
import json
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from eagle_font_catalog_deltas import (
    assert_catalog_store_boundary, project_bounded_import_view, project_catalog_view, project_catalog_store,
)


def main():
    root = Path(__file__).resolve().parents[1]
    view_path = app_source_path("views/tweaks/FontPicker.swift")
    previous = subprocess.check_output(["git", "show", f"8c5b54a:{view_path}"], cwd=root, text=True)
    current = (root / view_path).read_text()
    expected = project_bounded_import_view(project_catalog_view(previous))
    assert current == expected, "Font screen changed outside the guide and validation guards"
    store_path = app_source_path("EagleServices/Fonts/EagleFontRepositoryStore.swift")
    frozen = subprocess.check_output(["git", "show", f"8c5b54a:{store_path}"], cwd=root, text=True)
    assert_catalog_store_boundary((root / store_path).read_text(), project_catalog_store(frozen))

    guide_path = root / app_source_path("other/EagleFontRepositoryGuide.txt")
    guide = guide_path.read_text()
    assert "lara" not in guide.lower()
    for requirement in (
        "public HTTPS", "required strings", "already prepared and validated",
        ".ttc filename", "does not convert or patch", "may be empty or omitted",
    ):
        assert requirement in guide, requirement
    assert "Keep repo_name stable" in guide and "placeholders" in guide
    assert 'localurl.pathExtension.lowercased() == "ttc"' in current
    start = guide.index("{\n")
    end = guide.index("\n}\n", start) + 2
    example = guide[start:end]
    data = json.loads(example)
    assert data["repo_name"] and data["repo_author"] and len(data["fonts"]) == len(data["emojis"]) == 1
    assert all(asset["url"].startswith("https://example.com/") for key in ("fonts", "emojis") for asset in data[key])

    with tempfile.TemporaryDirectory(prefix="eagle-font-guide-") as directory:
        work = Path(directory)
        catalog = work / "Example.json"; catalog.write_text(example)
        source = work / "Checks.swift"
        source.write_text('''import Foundation
@main struct Checks {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let value = try JSONDecoder().decode(EagleFontRepoData.self, from: data)
        precondition(value.name == "My Eagle Fonts" && value.author == "Your name")
        precondition(value.fonts.count == 1 && value.emojis.count == 1)
        precondition(value.fonts[0].format == "truetype")
        precondition(value.emojis[0].format == "truetypecollection")
        precondition(URL(string: value.emojis[0].url)?.pathExtension == "ttc")
        print("PASS: complete local guide example decodes with Eagle's actual catalog model")
    }
}
''')
        executable = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(root / app_source_path("EagleCore/Fonts/EagleFontRepositorySettings.swift")),
            str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(root / app_source_path("EagleAdapters/Fonts/EagleFontRepositoryTransport.swift")),
            str(root / app_source_path("EagleAdapters/Fonts/EagleBundledFontCatalog.swift")),
            str(root / app_source_path("EagleServices/Fonts/EagleFontRepositoryStore.swift")),
            str(source), "-o", str(executable),
        ], check=True, timeout=90)
        subprocess.run([str(executable), str(catalog)], check=True, timeout=30)
    print("PASS: guide, font catalog/cache/validation boundaries and decoder; prior native writes preserved")


if __name__ == "__main__":
    main()
