#!/usr/bin/env python3
"""Exercise the real Collections passcode ZIP reader with bounded archives."""
from pathlib import Path
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / app_source_path("views/styles/CompleteStylesView.swift")).read_text()


def declaration(marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        assert end < len(source), "Unbalanced production declaration"
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def package(path, directory_count=0, oversized_image=False, padding=False):
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for digit in range(10):
            if oversized_image and digit == 5:
                with archive.open(f"{digit}.png", "w") as output:
                    output.write(bytes(1024 * 1024) * 8)
                    output.write(b"x")
            else:
                archive.writestr(f"{digit}.png", f"digit-{digit}".encode())
        for index in range(directory_count):
            archive.writestr(f"unused-{index:04d}/", b"")
        if padding:
            with archive.open("unused-padding.bin", "w") as output:
                chunk = bytes(1024 * 1024)
                for _ in range(129):
                    output.write(chunk)


swift = """import Foundation
enum CompleteStyleEngineError: Error {
    case incompletePasscode, passcodePackageTooLarge
}
enum CurrentArchiveDiagnostics {
    static let log: @Sendable (String) -> Void = { _ in }
}
enum Engine {
    static let maximumPasscodeImageBytes = 8 * 1024 * 1024
""" + declaration("static func images(from data: Data)") + "\n" + declaration(
    "private static func digit(in lower: String)"
) + "\n}\n" + (ROOT / "scripts/verify_complete_style_passcode_zip_bounds.swift").read_text()

with tempfile.TemporaryDirectory(prefix="eagle-style-passcode-zip-") as scratch:
    work = Path(scratch)
    packages = {
        name: work / f"{name}.passthm" for name in
        ("valid", "at-limit", "over-limit", "large-image", "large-expanded")
    }
    package(packages["valid"])
    package(packages["at-limit"], directory_count=4086)
    package(packages["over-limit"], directory_count=4087)
    package(packages["large-image"], oversized_image=True)
    package(packages["large-expanded"], padding=True)
    fixture = work / "fixture.swift"
    fixture.write_text(swift)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(ROOT / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")),
        str(ROOT / app_source_path("EagleCore/Passcode/EaglePasscodeDigitFilename.swift")),
        str(fixture), "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary), *(str(value) for value in packages.values())],
                   check=True, timeout=45)
