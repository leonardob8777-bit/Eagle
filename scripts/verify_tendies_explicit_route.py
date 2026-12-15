#!/usr/bin/env python3
"""Guard explicit PosterBoard routing at every production Tendies install call."""

import re
import subprocess
import sys
from pathlib import Path

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
SOURCE_ROOT = ROOT / "EagleSources"
INSTALLER = SOURCE_ROOT / "EagleServices/Wallpapers/EagleTendiesInstaller.swift"
STYLES = app_source_path("views/styles/CompleteStylesView.swift")
GALLERY = app_source_path("EagleServices/Wallpapers/EagleWallpaperGalleryStore.swift")
CALL = re.compile(r"\bTendiesInstaller\.install\(")


def install_calls(source: str) -> list[str]:
    """Extract call arguments, including nested adapter constructors."""
    result = []
    for match in CALL.finditer(source):
        start = match.end()
        depth = 1
        for offset in range(start, len(source)):
            if source[offset] == "(":
                depth += 1
            elif source[offset] == ")":
                depth -= 1
                if depth == 0:
                    result.append(source[start:offset].strip())
                    break
        else:
            raise AssertionError("Unclosed TendiesInstaller.install call")
    return result


def main() -> None:
    installer = INSTALLER.read_text()
    assert re.search(
        r"static func install\(\s*data: Data,\s*engine: any EaglePosterBoardAccess\s*\)",
        installer,
    ), "TendiesInstaller.install must require an explicit engine"

    actual = {
        path.relative_to(ROOT).as_posix(): install_calls(path.read_text())
        for path in SOURCE_ROOT.rglob("*.swift")
    }
    actual = {path: calls for path, calls in actual.items() if calls}
    assert actual == {
        STYLES: [
            "data: first.data, engine: EagleDarkSwordPosterBoardAccess()",
            "data: refreshed.data, engine: EagleDarkSwordPosterBoardAccess()",
        ],
        GALLERY: ["data: data, engine: engine"],
    }, f"Unexpected Tendies installer routes: {actual}"

    gallery = (ROOT / GALLERY).read_text()
    assert "let engine = EaglePosterBoardAccesses.selected" in gallery

    # Exercise the production installer with injected recording adapters,
    # including access denial, rollback, and malformed package fixtures.
    subprocess.run(
        [sys.executable, str(ROOT / "scripts/verify_tendies_installer.py")],
        check=True,
        timeout=120,
    )
    print("PASS: Styles selects DarkSword explicitly; Gallery retains selected route")


if __name__ == "__main__":
    main()
