#!/usr/bin/env python3
"""Exercise production icon-theme directory publication and importer ordering."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
manager = (root / app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")).read_text()
start = manager.index("    private func installThemeIcons(")
end = manager.index("    func removeTheme(", start)
method = manager[start:end]
assert method.index("let staging =") < method.index("for icon in sourceIcons")
assert method.index("try data.write(to: destination") < method.index("EagleIconThemeDirectoryPublisher.publish(")
assert "try? fm.removeItem(at: themeURL)" not in method
refresh_start = manager.index("    func refreshThemes()")
refresh_end = manager.index("    func refreshApps(", refresh_start)
refresh = manager[refresh_start:refresh_end]
assert refresh.index("EagleIconThemeDirectoryPublisher.recoverInterrupted(") < \
    refresh.index("EagleIconThemeCatalog.load(")
assert "themes.map(\\.name) + Array(pendingRecovery)" in refresh

with tempfile.TemporaryDirectory(prefix="eagle-icon-theme-publisher-") as folder:
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(root / app_source_path("EagleAdapters/IconThemes/EagleIconThemeDirectoryPublisher.swift")),
        str(root / "scripts/verify_icon_theme_directory_publisher.swift"), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=20)
