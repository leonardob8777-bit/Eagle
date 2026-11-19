#!/usr/bin/env python3
"""Verify owned localization, retired aliases and late Gallery language reads.

Runtime checks use temporary macOS bundles and volatile defaults only. They do
not install an app, access a device, change persisted preferences or use network.
"""
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import uuid

from eagle_project_paths import APP_SOURCE_DIRECTORY, app_source_path
from verify_eagle_core_module_build import declaration

PUBLIC_COMMIT = "823ab22c60ac6289314577034085784b8fdc24a4"
LEGACY_PATH = "lara/config/LaraLanguage.swift"
OWNED_PATH = app_source_path("EagleCore/Localization/EagleLocalization.swift")
BRIDGE_PATH = app_source_path("config/EagleLocalizationCompatibility.swift")
EXPECTED_CALLBACK = '''catalogFailureMessage: {
            EagleLocalization.text(
                en: "The online collection could not be loaded.",
                es: "No se pudo cargar la colección en línea."
            )
        }'''


# Simplified Chinese (16 Oct, requested): exactly these additions are accepted on top of the public
# behavior; everything else must still match it.
CHINESE_EDITS = [
    ('    case spanish = "es"\n    case chinese = "zh-Hans"\n', '    case spanish = "es"\n'),
    ('        case .spanish: return "Español"\n        case .chinese: return "简体中文"\n', '        case .spanish: return "Español"\n'),
    ('        case .spanish: return "ES"\n        case .chinese: return "中文"\n', '        case .spanish: return "ES"\n'),
    ('''    /// Chinese text for an English string, installed by the app at launch (the table lives outside
    /// the core module). Until then, Chinese falls back to English.
    nonisolated(unsafe) static var chineseText: (String) -> String = { $0 }

    static func text(en: String, es: String) -> String {
        switch language {
        case .spanish: return es
        case .chinese: return chineseText(en)
        case .english: return en
        }
    }''', '''    static func text(en: String, es: String) -> String {
        language == .spanish ? es : en
    }'''),
]


def without_chinese(source):
    for line in ('    case russian = "ru"\n', '    case vietnamese = "vi"\n',
                 '        case .russian: return "Русский"\n', '        case .vietnamese: return "Tiếng Việt"\n',
                 '        case .russian: return "RU"\n', '        case .vietnamese: return "VI"\n',
                 '    /// Russian and Vietnamese, installed the same way.\n',
                 '    nonisolated(unsafe) static var russianText: (String) -> String = { $0 }\n',
                 '    nonisolated(unsafe) static var vietnameseText: (String) -> String = { $0 }\n',
                 '        case .russian: return russianText(en)\n', '        case .vietnamese: return vietnameseText(en)\n'):
        assert source.count(line) == 1, line
        source = source.replace(line, '')
    for added, original in CHINESE_EDITS:
        assert source.count(added) == 1, "Chinese localization edit changed: " + added[:60]
        source = source.replace(added, original)
    return source


def rename_types(source, language, localization):
    assert source.count("LaraLanguage") == 4, "Public language references changed"
    assert source.count("LaraL10n") == 1, "Public localization declaration changed"
    return source.replace("LaraLanguage", language).replace("LaraL10n", localization)


def project_previous_storage(source, previous):
    """Allow only the counted preference migration in the frozen comparison.

    The runtime checks below compile the current, unprojected source. The
    isolated migration verifier exercises the added resolver and bootstrap.
    """
    current_storage = '''    static let storageKey = "eagle.interfaceLanguage"
    private static let legacyStorageKey = "lara.interfaceLanguage"

    static func resolve(defaults: UserDefaults) -> Self {
        let key = defaults.object(forKey: storageKey) == nil ? legacyStorageKey : storageKey
        return defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .english
    }

    static func migratePreference(defaults: UserDefaults) {
        guard defaults.object(forKey: storageKey) == nil else { return }
        let rawValue = defaults.string(forKey: legacyStorageKey) ?? Self.english.rawValue
        defaults.set(rawValue, forKey: storageKey)
    }'''
    assert source.count(current_storage) == 1, "Language migration boundary changed"
    source = source.replace(current_storage, '    static let storageKey = "lara.interfaceLanguage"', 1)
    current_language = '''    static var language: EagleLanguage {
        EagleLanguage.resolve(defaults: .standard)
    }'''
    assert source.count(current_language) == 1, "Localization stopped using the preference resolver"
    return source.replace(current_language, declaration(previous, "    static var language:"), 1)


def verify_sources(repo):
    public = subprocess.run(
        ["git", "show", f"{PUBLIC_COMMIT}:{LEGACY_PATH}"],
        cwd=repo, check=True, capture_output=True, text=True, timeout=55,
    ).stdout
    actual = (repo / OWNED_PATH).read_text()
    previous = rename_types(public, "EagleLanguage", "EagleLocalization")
    owned = project_previous_storage(without_chinese(actual), previous)
    assert owned == previous, \
        "Language metadata, text or bundle lookup differs outside the preference migration"
    assert not (repo / BRIDGE_PATH).exists(), "The obsolete text alias bridge returned"
    legacy_names = re.compile(r"\b(?:LaraLanguage|LaraL10n)\b")
    legacy_sources = [
        path.relative_to(repo) for path in sorted((repo / APP_SOURCE_DIRECTORY).rglob("*.swift"))
        if legacy_names.search(path.read_text(encoding="utf-8"))
    ]
    assert not legacy_sources, f"Legacy localization names in app sources: {legacy_sources}"
    bootstrap = (repo / app_source_path("config/EagleGalleryServices.swift")).read_text()
    callback = declaration(bootstrap, "catalogFailureMessage:")
    assert callback == EXPECTED_CALLBACK, "Gallery stopped reading the owned language lazily"
    assert actual.count('static let storageKey = "eagle.interfaceLanguage"') == 1
    assert actual.count('private static let legacyStorageKey = "lara.interfaceLanguage"') == 1
    assert [line for line in owned.splitlines() if line.startswith("import ")] == ["import Foundation"]
    assert "Lara" not in owned and owned.count("lara") == 1, \
        "Owned localization regained a legacy dependency (only the persisted key is retained)"
    return public, callback


def main():
    repo = Path(__file__).resolve().parents[1]
    public, callback = verify_sources(repo)
    print("PASS: public localization parity outside the counted preference migration, no legacy app aliases and direct Gallery connection", flush=True)
    with tempfile.TemporaryDirectory(prefix="eagle-localization-") as directory:
        work = Path(directory)
        reference = work / "PublicLocalization.swift"
        reference.write_text(rename_types(public, "PublicLanguage", "PublicLocalization"))
        connection = work / "GalleryMessage.swift"
        connection.write_text(
            "enum GalleryMessage {\n"
            "    @MainActor static let failure: @MainActor @Sendable () -> String = "
            + callback.split(":", 1)[1].strip() + "\n}\n"
        )
        executable = work / "LocalizationChecks"
        subprocess.run([
            "xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", "-swift-version", "5",
            "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
            str(repo / OWNED_PATH), str(reference), str(connection),
            str(repo / "scripts/verify_eagle_localization.swift"), "-o", str(executable),
        ], check=True, timeout=55)
        # Separate processes avoid Bundle resource caches masking the missing-bundle branch.
        for mode in ("resources", "missing"):
            bundle = work / f"{mode}.app/Contents"
            binary = bundle / "MacOS/LocalizationChecks"
            binary.parent.mkdir(parents=True)
            shutil.copy2(executable, binary)
            with (bundle / "Info.plist").open("wb") as output:
                plistlib.dump({
                    "CFBundleIdentifier": "test.eagle.localization." + uuid.uuid4().hex,
                    "CFBundleExecutable": "LocalizationChecks",
                    "CFBundlePackageType": "APPL",
                    "CFBundleDevelopmentRegion": "en",
                }, output)
            if mode == "resources":
                for language, translated in (("en", "Translated ✓"), ("es", "Must not be looked up")):
                    resources = bundle / "Resources" / (language + ".lproj")
                    resources.mkdir(parents=True)
                    (resources / "Localizable.strings").write_text(
                        '"Original key" = "' + translated + '";\n', encoding="utf-8"
                    )
            subprocess.run([str(binary), mode], check=True, timeout=55)
    print("PASS: temporary bundles removed; no persistent preference writes or device operations", flush=True)


if __name__ == "__main__":
    main()
