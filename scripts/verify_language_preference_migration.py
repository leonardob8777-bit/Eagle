#!/usr/bin/env python3
"""Check language migration and the real AppStorage bootstrap with isolated defaults."""
from pathlib import Path
import re
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    relative = app_source_path("EagleCore/Localization/EagleLocalization.swift")
    frozen = subprocess.check_output(["git", "show", f"6ccbc96:{relative}"], cwd=root, text=True)
    old_getter = declaration(frozen, "    static var language:")
    assert old_getter.count("UserDefaults.standard") == 1
    reference = frozen.split("nonisolated enum EagleLocalization {", 1)[0]
    reference += old_getter.replace("static var language: EagleLanguage {",
                                   "func referenceLanguage(defaults: UserDefaults) -> EagleLanguage {", 1)
    reference = reference.replace("UserDefaults.standard", "defaults").replace("EagleLanguage", "ReferenceLanguage")

    app = (root / app_source_path("EagleApp.swift")).read_text()
    wrapper = "    @AppStorage private var language: EagleLanguage"
    assert app.count(wrapper) == 1
    init_prefix = app.split("    init() {\n", 1)[1].split("        EaglePreferenceMigration.runIfNeeded()", 1)[0]
    language_start = "        EagleLanguage.migratePreference(defaults: .standard)\n"
    assert init_prefix.count(language_start) == 1
    bootstrap = init_prefix[init_prefix.index(language_start):]
    assert bootstrap.count(".standard") == 2 and bootstrap.count("AppStorage(") == 1
    assert bootstrap.index("migratePreference(") < bootstrap.index("_language = AppStorage(")
    assert bootstrap.count("EagleLanguage.storageKey") == 1
    bootstrap = bootstrap.replace(".standard", "defaults")
    bootstrap, count = re.subn(r"EagleLanguage\.storageKey(?=\s*\))",
                              "EagleLanguage.storageKey, store: defaults", bootstrap)
    assert count == 1 and ".standard" not in bootstrap
    harness = "import SwiftUI\n\n@MainActor struct AppLanguageBootstrap {\n" + wrapper + "\n"
    harness += "    init(defaults: UserDefaults) {\n" + bootstrap + "    }\n"
    harness += "    var firstRead: EagleLanguage { language }\n"
    harness += "    func select(_ value: EagleLanguage) { language = value }\n}\n"

    with tempfile.TemporaryDirectory(prefix="eagle-language-migration-") as directory:
        work = Path(directory)
        generated = work / "Bootstrap.swift"
        generated.write_text(harness + "\n" + reference)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
            "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
            str(root / relative), str(generated), str(root / "scripts/verify_language_preference_migration.swift"),
            "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=60)
        suite = "eagle.language-migration.fixture.process." + uuid.uuid4().hex
        try:
            for stage in ("migrate", "change", "reload"):
                subprocess.run([str(binary), stage, suite], check=True, timeout=30)
        finally:
            subprocess.run([str(binary), "cleanup", suite], check=True, timeout=30)


if __name__ == "__main__":
    main()
