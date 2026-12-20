#!/usr/bin/env python3
"""Mutate production collection logic and prove the 480-case fixture rejects it."""
from pathlib import Path
import subprocess
import sys
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
production = (repo / app_source_path("EagleCore/Wallpapers/EagleWallpaperCollection.swift")).read_text()
mutations = {
    "compatible iOS": ("var items = wallpapers.filter(\\.isCompatibleWithCurrentIOS)", "var items = wallpapers"),
    "listed gallery": ("items = items.filter(\\.listed)", "items = items.filter { _ in true }"),
    "favorites": ("if showsFavoritesOnly {", "if false && showsFavoritesOnly {"),
    "case-insensitive search": ("let query = searchText.lowercased()", "let query = searchText"),
    "sort before search": ("items = sort(items)", "if searchText.isEmpty { items = sort(items) }"),
    "author search": ("$0.authorLine.lowercased().contains(query)", "false"),
}

with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-collection-mutations-") as directory:
    work = Path(directory)
    for name, (needle, replacement) in mutations.items():
        assert production.count(needle) == 1, f"Mutation target changed: {name}"
        mutant = work / (name.replace(" ", "-") + ".swift")
        mutant.write_text(production.replace(needle, replacement, 1))
        result = subprocess.run(
            [sys.executable, str(repo / "scripts/verify_wallpaper_collection.py"),
             "--source", str(mutant)],
            cwd=repo, capture_output=True, text=True, timeout=90,
        )
        assert "COMPILED: wallpaper collection behavior fixture" in result.stdout, (
            f"Mutation {name} failed compilation instead of the behavior check: {result.stderr}"
        )
        assert result.returncode != 0 and "Precondition failed" in result.stderr, (
            f"Behavior fixture accepted mutation {name}: {result.stdout}\n{result.stderr}"
        )
        print(f"PASS: rejected {name}")
