#!/usr/bin/env python3
"""Check preference readback never claims unverified visible iOS 26/27 effects."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
notice = root / app_source_path("EagleCore/Features/EagleSystemIslandSuppressionNotice.swift")
view = (root / app_source_path("views/new/HideDockIslandView.swift")).read_text()
setter = view.split("private func updateSystemIslandSuppression(_ enabled: Bool)", 1)[1].split(
    "private func plistBoolean", 1
)[0]
message_position = setter.index("EagleSystemIslandSuppressionNotice.text(")
assert setter.index("systemIslandSuppressed = enabled") < message_position < setter.index(
    "notice = HideSurfacesNotice(", message_position
)
assert "en: message.en" in setter and "es: message.es" in setter

source = notice.read_text()
for key in (
    "The system Island suppression preference was saved and read back. Its visible effect on iOS 26 is unverified. Respring, then manually restart your iPhone to check. Your Aura profile is unchanged.",
    "The system Island suppression setting is off according to Eagle's readback. Whether the Island reappears on iOS 26 is unverified. Respring, then manually restart your iPhone to check. Your Aura profile is unchanged.",
):
    assert key in source
    for language in ("EagleChineseText.swift", "EagleRussianText.swift", "EagleVietnameseText.swift"):
        assert f'"{key}": "' in (root / app_source_path("config/" + language)).read_text(), language

fixture = r'''
import Foundation

@main struct Test {
    static func main() {
        let ios17 = OperatingSystemVersion(majorVersion: 17, minorVersion: 7, patchVersion: 0)
        let ios18 = OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)
        let ios26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        let ios2601 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1)
        let oldEnable = "The system Island will be hidden after a respring. To complete the change, manually restart your iPhone once more after the respring. Your Aura profile is unchanged."
        let oldRestore = "The system Island will return after a respring. To complete the change, manually restart your iPhone once more after the respring. Your Aura profile is unchanged."
        for version in [ios17, ios18] {
            precondition(EagleSystemIslandSuppressionNotice.text(enabled: true, version: version).en == oldEnable)
            precondition(EagleSystemIslandSuppressionNotice.text(enabled: false, version: version).en == oldRestore)
        }
        for version in [ios26, ios2601] {
            let enabled = EagleSystemIslandSuppressionNotice.text(enabled: true, version: version)
            let restored = EagleSystemIslandSuppressionNotice.text(enabled: false, version: version)
            precondition(enabled.en.contains("saved and read back") && enabled.en.contains("unverified"))
            precondition(restored.en.contains("off according to Eagle's readback") && restored.en.contains("unverified"))
            precondition(enabled.es.contains("se leyó de nuevo") && enabled.es.contains("no se ha comprobado"))
            precondition(restored.es.contains("desactivado según la lectura de Eagle") && restored.es.contains("No se ha comprobado"))
            precondition(enabled.en != oldEnable && restored.en != oldRestore)
        }
        for major in [27, 28] {
            for minor in [0, 2] {
                let version = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 1)
                let enabled = EagleSystemIslandSuppressionNotice.text(enabled: true, version: version)
                let restored = EagleSystemIslandSuppressionNotice.text(enabled: false, version: version)
                precondition(enabled.en.contains("saved and read back") && enabled.en.contains("has not been verified"))
                precondition(restored.en.contains("off according to readback") && restored.en.contains("has not been verified"))
                precondition(enabled.es.contains("se leyó de nuevo") && enabled.es.contains("no se ha verificado"))
                precondition(restored.es.contains("lectura posterior") && restored.es.contains("no se ha verificado"))
                precondition(enabled.en != oldEnable && restored.en != oldRestore)
            }
        }
        print("PASS: iOS 26/27+ Island notices distinguish preference readback from visible effect")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-island-notice-") as directory:
    fixture_path = Path(directory) / "Fixture.swift"
    binary = Path(directory) / "fixture"
    fixture_path.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors",
        str(notice), str(fixture_path), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=30)

print("PASS: Hide Island wiring and existing iOS 26 translations preserved")
