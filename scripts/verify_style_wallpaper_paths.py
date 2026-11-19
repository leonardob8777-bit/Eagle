#!/usr/bin/env python3
"""Verify wallpaper path migration against frozen helpers with isolated defaults."""
from pathlib import Path
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    source = subprocess.check_output([
        "git", "show", "37e9bb7:EagleSources/views/styles/CompleteStylesView.swift",
    ], cwd=root, text=True)
    reference = '''import Foundation

@MainActor final class ReferenceWallpaperPaths {
    let defaults: UserDefaults
    private let wallpaperPathsKey = "lara.completeStyles.wallpaperPaths"
    init(defaults: UserDefaults) { self.defaults = defaults }
    func load() -> [String] { defaults.stringArray(forKey: wallpaperPathsKey) ?? [] }
'''
    for marker in ("    private func rememberWallpaperPaths(", "    private func forgetWallpaperPaths("):
        method = declaration(source, marker)
        assert method.count("UserDefaults.standard") == 2
        reference += method.replace("private func", "func", 1).replace("UserDefaults.standard", "defaults") + "\n"
    reference += "}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-style-wallpaper-paths-") as directory:
        work = Path(directory)
        frozen = work / "Reference.swift"
        frozen.write_text(reference)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(root / app_source_path("EagleAdapters/Styles/EagleStyleWallpaperPathStorage.swift")),
            str(root / "scripts/verify_style_wallpaper_paths.swift"), str(frozen), "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=60)
        suite = "eagle.style-wallpaper-paths.fixture.process." + uuid.uuid4().hex
        try:
            for stage in ("migrate", "remember-and-forget", "clear", "reload-empty"):
                subprocess.run([str(binary), stage, suite], check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", suite], check=True, timeout=30)


if __name__ == "__main__":
    main()
