#!/usr/bin/env python3
"""Verify the icon cache and live-session bindings without pinning unrelated UI code."""
from pathlib import Path
import re
import subprocess

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def expected_bounded_archive_copy(source):
    old = "            try Data(contentsOf: workingURL).write(to: archivePath)"
    new = "            try EagleThemeArchiveExtractor.copyArchive(at: workingURL, to: archivePath)"
    assert source.count(old) == 1, "Historical icon import copy changed"
    source = source.replace(old, new, 1)
    for old, new in (
        (
            "guard let data = try? Data(contentsOf: icon), UIImage(data: data) != nil else {",
            "guard let data = EagleIconThemeImagePolicy.validatedPNGData(at: icon),\n"
            "                  UIImage(data: data) != nil else {",
        ),
        (
            "let data = try? Data(contentsOf: url),\n                  UIImage(data: data) != nil else {",
            "let data = EagleIconThemeImagePolicy.validatedPNGData(at: url),\n"
            "                  UIImage(data: data) != nil else {",
        ),
    ):
        assert source.count(old) == 1, "Historical icon image validation changed"
        source = source.replace(old, new, 1)
    old_single = ("guard !bundleID.isEmpty,\n"
                  "              let image = UIImage(data: data),\n"
                  "              let pngData = image.pngData() else {")
    new_single = ("guard !bundleID.isEmpty,\n"
                  "              let pngData = EagleSingleIconArtwork.normalizedPNG(data: data) else {")
    assert source.count(old_single) == 1, "Historical single-icon import changed"
    source = source.replace(old_single, new_single, 1)
    return source


def verify_icon_metadata_cache_migration(root):
    historical_paths = {
        "caller": "lara/classes/tweaks/darkboard/IconThemeManager.swift",
        "contract": "lara/EagleCore/Access/EagleLiveIconAccess.swift",
        "adapter": "lara/EagleAdapters/Access/EagleDarkSwordLiveIconAccess.swift",
    }
    paths = {
        "caller": app_source_path("classes/tweaks/darkboard/IconThemeManager.swift"),
        "contract": app_source_path("EagleCore/Access/EagleLiveIconAccess.swift"),
        "adapter": app_source_path("EagleAdapters/Access/EagleDarkSwordLiveIconAccess.swift"),
    }
    previous = {
        key: subprocess.check_output(["git", "show", "1b52ae5:" + path], cwd=root, text=True)
        for key, path in historical_paths.items()
    }
    expected = previous["caller"]
    helper = "private func clearIconCache() { LaraClearIconCache() }\n"
    assert expected.count(helper) == 1
    expected = expected.replace(helper, "", 1)
    field = "    private let liveIcons = EagleLiveIconServices.live\n"
    assert expected.count(field) == 1
    expected = expected.replace(field, field + "    private let iconCache = EagleIconCacheServices.live\n", 1)
    for old, new, count in (
        ("clearIconCache()", "iconCache.requestInvalidation()", 1),
        ("process.pid", "self.liveIcons.sessionPID(session: process)", 1),
        ("process.creatingExtraThread", "self.liveIcons.hasExtraThread(session: process)", 2),
        ("process.isHealthy", "self.liveIcons.isHealthy(session: process)", 1),
        ("process.lastCallTimedOut", "self.liveIcons.didTimeOut(session: process)", 1),
        ("process.lastError", "self.liveIcons.lastError(session: process)", 1),
    ):
        assert expected.count(old) == count, old
        expected = expected.replace(old, new)
    refresh_themes = declaration(expected, "    func refreshThemes(")
    expected = expected.replace(refresh_themes, r'''    func refreshThemes() {
        createDirectoriesIfNeeded()
        themes = EagleIconThemeCatalog.load(in: rawThemesDir, fileManager: fm).map {
            LaraIconTheme(name: $0.name, iconCount: $0.iconCount)
        }
        selectedThemeNames = EagleIconThemeCatalog.retainedSelection(
            selectedThemeNames, availableNames: themes.map(\.name)
        )
        saveSelection()
    }''', 1)
    for old, new in (
        ('    static let storageKey = "eagle.iconThemes.shape"\n\n', ""),
        ("UserDefaults.standard.set(selectedIconShape.rawValue, forKey: EagleIconShape.storageKey)",
         "preferences.shapeRawValue = selectedIconShape.rawValue"),
        ('''    private let selectedThemesKey = "lara.iconThemes.selectedThemes"
    private let iconOverridesKey = "lara.iconThemes.iconOverrides"''',
         "    private let preferences = EagleIconThemePreferences()"),
        ("UserDefaults.standard.stringArray(forKey: selectedThemesKey) ?? []", "preferences.selectedThemeNames"),
        ('''EagleIconShape(
            rawValue: UserDefaults.standard.string(forKey: EagleIconShape.storageKey) ?? ""
        ) ?? .original''', "EagleIconShape(rawValue: preferences.shapeRawValue) ?? .original"),
        ("UserDefaults.standard.dictionary(forKey: iconOverridesKey) as? [String: String] ?? [:]",
         "preferences.iconOverrides"),
        ("UserDefaults.standard.set(newValue, forKey: iconOverridesKey)", "preferences.iconOverrides = newValue"),
        ("UserDefaults.standard.set(selectedThemeNames, forKey: selectedThemesKey)",
         "preferences.selectedThemeNames = selectedThemeNames"),
    ):
        assert expected.count(old) == 1, old
        expected = expected.replace(old, new, 1)
    expected = re.sub(
        r"\bLara(IconTheme|ThemedIcon|ThemedApp|AppIconChange)\b",
        r"Eagle\1",
        expected,
    )
    expected = re.sub(r"\bLaraL10n\b", "EagleLocalization", expected)
    for old, new in (
        ('    private let pendingFixupKey = "lara.iconThemes.pendingFixup"',
         "    private let pendingFixupKey = EagleUtilityPreferences.pendingIconFixupKey"),
        ("    private init() {\n", "    private init() {\n        EagleUtilityPreferences.migratePendingIconFixup(defaults: .standard)\n"),
    ):
        assert expected.count(old) == 1, old
        expected = expected.replace(old, new, 1)
    expected = expected_bounded_archive_copy(expected)
    current = (root / paths["caller"]).read_text()
    checked_backup = '''    func backUpPNGIcons() throws {
        try iconBackups.backup(names: pngIconPaths, bundleURL: bundleURL)
    }'''
    historical_backup = '''    func backUpPNGIcons() {
        iconBackups.backup(names: pngIconPaths, bundleURL: bundleURL)
    }'''
    assert current.count(checked_backup) == 1
    assert current.count("try change.app.backUpPNGIcons()") == 1
    current = current.replace(checked_backup, historical_backup, 1)
    current = current.replace("try change.app.backUpPNGIcons()", "change.app.backUpPNGIcons()", 1)
    # Theme import and icon recovery have their own focused fixtures. Keep this
    # check scoped to the metadata/cache boundary so those fixes do not make a
    # native-contract test stale.
    assert current.count("private let iconCache = EagleIconCacheServices.live") == 1
    apply = declaration(current, "    func applyThemes(")
    assert apply.count("iconCache.requestInvalidation()") == 1
    assert apply.index("for (index, change) in changes.enumerated()") < \
        apply.index("iconCache.requestInvalidation()") < \
        apply.index("return EagleIconApplyResult(")
    assert "LaraClearIconCache()" not in current and "EagleClearIconCache()" not in current
    assert declaration(current, "    func applyLiveIcons(") == \
        declaration(expected, "    func applyLiveIcons("), \
        "Live-icon session caller changed outside this verified migration"

    getters = (
        ("sessionPID", "Int32", "pid"),
        ("hasExtraThread", "Bool", "creatingExtraThread"),
        ("isHealthy", "Bool", "isHealthy"),
        ("didTimeOut", "Bool", "lastCallTimedOut"),
        ("lastError", "String?", "lastError"),
    )
    contract_addition = "".join(f"    func {name}(session: Session) -> {result}\n" for name, result, _ in getters)
    adapter_addition = "".join(
        f"    func {name}(session: RemoteCall) -> {result} {{\n        session.{property_name}\n    }}\n\n"
        for name, result, property_name in getters
    )
    marker = "    func applyShape("
    for key, addition in (("contract", contract_addition), ("adapter", adapter_addition)):
        assert previous[key].count(marker) == 1
        assert (root / paths[key]).read_text() == previous[key].replace(marker, addition + marker, 1), \
            "Session metadata gained a snapshot, cache, conversion or extra native operation: " + key

    assert (root / app_source_path("EagleCore/Access/EagleIconCacheAccess.swift")).read_text() == '''/// Requests cache invalidation without claiming that the service completed it.
nonisolated protocol EagleIconCacheAccess: Sendable {
    func requestInvalidation()
}
''', "Cache interface gained session, response or execution policy"
    assert (root / app_source_path("EagleAdapters/Access/EagleSystemIconCacheAccess.swift")).read_text() == '''/// Preserves the existing asynchronous IconServices request and its reply logging.
nonisolated struct EagleSystemIconCacheAccess: EagleIconCacheAccess {
    func requestInvalidation() {
        EagleClearIconCache()
    }
}
''', "Cache adapter changed scheduling or the native request"
    assert (root / app_source_path("EagleServices/IconThemes/EagleIconCacheServices.swift")).read_text() == '''/// Cache requests remain available independently of the RemoteCall build option.
nonisolated enum EagleIconCacheServices {
    static let live: any EagleIconCacheAccess = EagleSystemIconCacheAccess()
}
''', "Cache selection gained a session or build-option requirement"
    native_path = app_source_path("classes/tweaks/darkboard/IconCacheClearer.m")
    native_before = subprocess.check_output(["git", "show", "1b52ae5:lara/classes/tweaks/darkboard/IconCacheClearer.m"], cwd=root, text=True)
    old_declaration = "void LaraClearIconCache(void) {"
    new_declaration = "void EagleClearIconCache(void) {"
    assert native_before.count(old_declaration) == 1
    assert (root / native_path).read_text() == native_before.replace(old_declaration, new_declaration, 1), \
        "Native XPC cache request or reply handling changed outside the entry-point rename"
    previous["caller"] = expected_bounded_archive_copy(previous["caller"])
    return previous


if __name__ == "__main__":
    verify_icon_metadata_cache_migration(Path(__file__).resolve().parents[1])
    print("PASS: live-session caller, icon cache request position and native XPC body unchanged")
