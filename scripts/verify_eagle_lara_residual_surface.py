#!/usr/bin/env python3
"""Keep Eagle's audited Lara literals limited to migration and attribution.

This inventory is deliberately exact. Removing a legacy read needs its own
verified migration; adding a Lara path or key needs an explicit review. It does
not prove independent authorship or detect dynamically constructed strings.
"""

from collections import Counter
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]
SOURCE_SUFFIXES = {".swift", ".m", ".mm", ".h", ".c", ".cc", ".cpp", ".cxx"}
STRING_LITERAL = re.compile(r'@?"(?:[^"\\]|\\.)*"')
LARA_NAME = re.compile(r"(?<![A-Za-z0-9])lara", re.I)

# Historical keys, on-device backups, previous logs and truthful credits.
# The existing app ID is pinned separately by verify_no_lara_runtime_dependency.
EXPECTED = {
    "EagleSources/EagleAdapters/Diagnostics/EagleLogFiles.swift": (
        "lara.log", "lara.previous.log", "lara.previous.2.log",
    ),
    "EagleSources/EagleAdapters/Fonts/EagleBundledFontCatalog.swift": ("larafonts",),
    "EagleSources/EagleAdapters/IconThemes/EagleIconThemePreferences.swift": (
        "lara.iconThemes.selectedThemes", "lara.iconThemes.iconOverrides",
    ),
    "EagleSources/EagleAdapters/Preferences/EagleEnginePreferences.m": (
        "lara.", "lara.offset.",
    ),
    "EagleSources/EagleAdapters/Preferences/EagleUtilityPreferences.swift": (
        "lara.sbx.issuedToken", "lara.iconThemes.pendingFixup",
    ),
    "EagleSources/EagleAdapters/Styles/EagleActiveStyleStorage.swift": (
        "lara.completeStyles.activePack", "lara.completeStyles.activeName",
        "lara.completeStyles.activeVisualPack",
    ),
    "EagleSources/EagleAdapters/Styles/EagleCompositionStore.swift": ("LaraMatches",),
    "EagleSources/EagleAdapters/Styles/EagleStyleRecoveryStorage.swift": ("LaraCompleteStyles",),
    "EagleSources/EagleAdapters/Styles/EagleStyleResourceCache.swift": ("LaraCompleteStyles",),
    "EagleSources/EagleAdapters/Styles/EagleStyleWallpaperPathStorage.swift": (
        "lara.completeStyles.wallpaperPaths",
    ),
    "EagleSources/EagleCore/Localization/EagleLocalization.swift": ("lara.interfaceLanguage",),
    "EagleSources/EagleCore/Passcode/EaglePasscodeBackupLocations.swift": (
        "/var/mobile/.DO-NOT-DELETE-lara/PasscodeThemes",
    ),
    "EagleSources/EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift": (
        "LaraCompleteStyles",
    ),
    "EagleSources/EagleServices/Diagnostics/EagleDiagnosticLogger.swift": ("lara[",),
    "EagleSources/classes/tweaks/darkboard/IconThemeManager.swift": (
        "/var/mobile/.DO-NOT-DELETE-lara/IconThemes",
    ),
    "EagleSources/views/app/settings/CreditsView.swift": (
        "Lead developer of Lara", "Desarrollador principal de Lara",
    ),
    "EagleSources/config/EagleChineseText.swift": (
        "Lead developer of Lara", "Lara 的主要开发者",
    ),
    "EagleSources/config/EagleRussianText.swift": (
        "Lead developer of Lara", "Главный разработчик Lara",
    ),
    "EagleSources/config/EagleVietnameseText.swift": (
        "Lead developer of Lara", "Nhà phát triển chính của Lara",
    ),
}


def lara_literals(source: str) -> Counter[str]:
    return Counter(
        literal.removeprefix('@')[1:-1]
        for literal in STRING_LITERAL.findall(source)
        if LARA_NAME.search(literal)
    )


def inventory(root: Path) -> dict[str, Counter[str]]:
    observed = {}
    for path in (root / "EagleSources").rglob("*"):
        if path.suffix not in SOURCE_SUFFIXES or not path.is_file():
            continue
        literals = lara_literals(path.read_text(errors="replace"))
        if literals:
            observed[str(path.relative_to(root))] = literals
    return observed


def compare(observed: dict[str, Counter[str]]) -> None:
    expected = {path: Counter(values) for path, values in EXPECTED.items()}
    if observed != expected:
        unknown = {path: list((values - expected.get(path, Counter())).elements())
                   for path, values in observed.items() if values - expected.get(path, Counter())}
        missing = {path: list((values - observed.get(path, Counter())).elements())
                   for path, values in expected.items() if values - observed.get(path, Counter())}
        raise AssertionError(f"Lara literal inventory changed; review before adding/removing legacy surface: "
                             f"unexpected={unknown}, missing={missing}")


def self_test() -> None:
    assert lara_literals('let key = "lara.new"\nlet note = "Eagle"') == Counter({"lara.new": 1})
    assert lara_literals('id value = @"lara.extra";') == Counter({"lara.extra": 1})
    assert not lara_literals('#pragma clang diagnostic ignored "-Wdeprecated-declarations"')
    assert not lara_literals('let value = "Eagle"')
    baseline = {path: Counter(values) for path, values in EXPECTED.items()}
    compare(baseline)
    added = {path: values.copy() for path, values in baseline.items()}
    added["EagleSources/New.swift"] = Counter({"lara.new": 1})
    try:
        compare(added)
    except AssertionError as error:
        assert "lara.new" in str(error)
    else:
        raise AssertionError("New Lara literal was admitted")
    removed = {path: values.copy() for path, values in baseline.items()}
    removed["EagleSources/EagleCore/Localization/EagleLocalization.swift"].clear()
    try:
        compare(removed)
    except AssertionError as error:
        assert "lara.interfaceLanguage" in str(error)
    else:
        raise AssertionError("Legacy read removal was admitted without review")


if __name__ == "__main__":
    self_test()
    actual = inventory(ROOT)
    compare(actual)
    print(f"PASS: {sum(sum(values.values()) for values in actual.values())} audited Lara literals in "
          f"{len(actual)} production source files; no new residual surface")
