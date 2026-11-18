#!/usr/bin/env python3
"""Compare extracted application names with da1fa69 using only temporary plists."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    reference = subprocess.check_output([
        "git", "show", "da1fa69:lara/views/fm/FileSystemHelpers.swift",
    ], cwd=root, text=True)
    cache = declaration(reference, "static func appnamecache(")
    name = declaration(reference, "static func bundleappname(")
    container = declaration(reference, "static func bundleidforcontainer(")
    expected = '''// Application display names and container identifiers extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleApplicationNames {
    '''
    expected += cache.replace("static func appnamecache()", 'static func cache(bundleDirectory: String = "/private/var/containers/Bundle/Application")', 1).replace('let bundlepath = "/private/var/containers/Bundle/Application"', 'let bundlepath = bundleDirectory', 1)
    expected += "\n\n    " + name.replace("bundleappname", "bundleName", 1)
    expected += "\n\n    " + container.replace("bundleidforcontainer", "containerIdentifier", 1) + "\n}\n"
    source = root / app_source_path("EagleAdapters/Files/EagleApplicationNames.swift")
    assert source.read_text() == expected, "Name precedence or original scan behavior changed"
    fixture = (root / "scripts/verify_application_names.swift").read_text()
    # Only the reference cache root is parameterized; all original read and
    # first-match handling remain unchanged for differential comparison.
    old_cache = cache.replace("static func appnamecache()", "static func appnamecache(bundleDirectory: String)", 1).replace('let bundlepath = "/private/var/containers/Bundle/Application"', "let bundlepath = bundleDirectory", 1)
    fixture += "\nnonisolated enum ReferenceApplicationNames {\n    " + old_cache + "\n\n    " + name + "\n\n    " + container + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-application-names-") as directory:
        work = Path(directory)
        code = work / "Fixture.swift"
        code.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(code), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=20)


if __name__ == "__main__":
    main()
