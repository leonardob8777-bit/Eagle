#!/usr/bin/env python3
"""Check owned diagnostics against the public logger in temporary directories.

Only fixture subprocess stdout/stderr and temporary log files are captured.
No app is installed; the app global logger and Prepare are never initialized.
The service keeps the existing app's Swift 5 concurrency mode. The separate
Core/adapter module gate retains its stronger strict-concurrency requirements.
"""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_project_membership import inspect_membership, load_project
from verify_eagle_log_history import verify_manager_sources

INTEGRATION_REFERENCE = "fcdc40b"
LOGS_VIEW = app_source_path("views/app/LogsView.swift")
KEYS_PATH = app_source_path("EagleCore/Preferences/EaglePreferenceKeys.swift")
MIGRATION_PATH = app_source_path("EagleAdapters/Preferences/EaglePreferenceMigration.swift")

SEARCH_PATH = app_source_path("EagleCore/Diagnostics/EagleLogSearch.swift")

PUBLIC_COMMIT = "823ab22c60ac6289314577034085784b8fdc24a4"
PUBLIC_LOGGER_PATH = "lara/classes/Logger.swift"
LOGGER_BRIDGE_PATH = app_source_path("classes/Logger.swift")
OWNED_PATH = app_source_path("EagleServices/Diagnostics/EagleDiagnosticLogger.swift")
EXPECTED_BRIDGE = '''// Compatibility names for existing log consumers; implementation is Eagle-owned.
typealias Logger = EagleDiagnosticLogger

let globallogger = Logger()

extension EagleDiagnosticLogger {
    convenience init() {
        self.init(disableLogDividersKey: EaglePreferenceKeys.disableLogDividers)
    }
}
'''


def public_source(repo, path):
    return subprocess.run(
        ["git", "show", f"{PUBLIC_COMMIT}:{path}"], cwd=repo,
        check=True, capture_output=True, text=True, timeout=55,
    ).stdout


def projected_source(public, name):
    for old, new in (
        ("//  Logger.swift", f"//  {name}.swift"),
        ("let globallogger = Logger()\n\n", ""),
        ("class Logger: ObservableObject {", f"class {name}: ObservableObject {{"),
        ("    private let nobullshitkey = EaglePreferenceKeys.disableLogDividers",
         "    private let nobullshitkey: String\n    private let logDirectory: URL?"),
        ("    init() {\n        setuplogfile()\n    }",
         "    init(disableLogDividersKey: String, logDirectory: URL? = nil) {\n"
         "        self.nobullshitkey = disableLogDividersKey\n"
         "        self.logDirectory = logDirectory\n        setuplogfile()\n    }"),
        ("        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]",
         "        let docs = logDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]"),
    ):
        assert public.count(old) == 1, f"Public logger projection changed: {old}"
        public = public.replace(old, new)
    return public


def verify_sources(repo):
    public = public_source(repo, PUBLIC_LOGGER_PATH)
    owned = (repo / OWNED_PATH).read_text()
    assert owned == projected_source(public, "EagleDiagnosticLogger"), \
        "Logging, queues, filtering, capture, rotation or original attribution changed"
    assert (repo / LOGGER_BRIDGE_PATH).read_text() == EXPECTED_BRIDGE, \
        "Legacy logger alias, single global instance or default preference binding changed"
    assert all(name not in owned for name in (
        "laramgr", "EagleAccessManager", "RemoteCall", "DarkSword", "EaglePreferenceKeys", "globallogger",
    )), "Owned logger depends on app or native-access implementations"
    # The manager's history move is checked as a complete counted projection;
    # delivery, file consumers and lifecycle retain their existing connection.
    verify_manager_sources(repo)
    path = app_source_path("classes/EaglePrepareDiagnostics.swift")
    diagnostics = public_source(repo, "lara/classes/EaglePrepareDiagnostics.swift")
    assert diagnostics.count("LaraL10n.text(") == 4
    diagnostics = diagnostics.replace("LaraL10n.text(", "EagleLocalization.text(")
    assert (repo / path).read_text() == diagnostics, f"Unrelated consumer changed: {path}"
    from verify_eagle_core_module_build import declaration

    previous_preferences = public_source(repo, "lara/config/EaglePreferenceMigration.swift")
    migration_start = previous_preferences.index("enum EaglePreferenceMigration")
    assert (repo / KEYS_PATH).read_text() == previous_preferences[:migration_start].rstrip().replace(
        "enum EaglePreferenceKeys", "nonisolated enum EaglePreferenceKeys", 1
    ) + "\n"
    assert (repo / MIGRATION_PATH).read_text() == "import Foundation\n\n" + previous_preferences[migration_start:]

    expected_view = public_source(repo, "lara/views/app/LogsView.swift")
    old_filter = declaration(expected_view, "    private var filteredLogs:")
    expected_view = expected_view.replace(old_filter + "\n\n", "", 1)
    expected_view = expected_view.replace(
        "    var body: some View {\n",
        "    var body: some View {\n"
        "        let filteredLogs = EagleLogSearch.matches(in: logger.logs, query: searchText)\n\n",
        1,
    )
    expected_view = expected_view.replace("var logger: Logger", "var logger: EagleDiagnosticLogger")
    assert expected_view.count("//  lara\n") == 1
    expected_view = expected_view.replace("//  lara\n", "", 1)
    assert (repo / LOGS_VIEW).read_text() == expected_view.replace("LaraL10n", "EagleLocalization")

    app_path = app_source_path("EagleApp.swift")
    root = (repo / app_path).read_text()
    reference = subprocess.check_output(["git", "show", f"{INTEGRATION_REFERENCE}:lara/EagleApp.swift"], cwd=repo, text=True)
    for marker in ("    init()", "    private func handleScenePhase("):
        current_lifecycle = declaration(root, marker)
        if marker == "    init()":
            language_bootstrap = '''        EagleLanguage.migratePreference(defaults: .standard)
        _language = AppStorage(
            wrappedValue: EagleLanguage.resolve(defaults: .standard), EagleLanguage.storageKey
        )
'''
            assert current_lifecycle.count(language_bootstrap) == 1, "Language startup boundary changed"
            current_lifecycle = current_lifecycle.replace(language_bootstrap, "", 1)
        assert current_lifecycle == declaration(reference, marker), "Logger lifecycle changed"
    assert root.count("globallogger.capture()") == 2 and root.count("globallogger.flushToDisk()") == 1
    membership = inspect_membership(load_project(repo), repo)
    assert all(path in membership["source_paths"] for path in (OWNED_PATH, SEARCH_PATH))
    return public


def run(command, **kwargs):
    return subprocess.run(command, check=True, timeout=55, **kwargs)


def main():
    repo = Path(__file__).resolve().parents[1]
    public = verify_sources(repo)
    print("PASS: whole public logger parity, exact app bridge, logger lifecycle and log-view bindings", flush=True)
    with tempfile.TemporaryDirectory(prefix="eagle-diagnostic-logger-") as directory:
        work = Path(directory)
        reference = work / "PublicDiagnosticLogger.swift"
        reference.write_text(projected_source(public, "PublicDiagnosticLogger"))
        # Match the app's concurrency mode without changing its capture behavior.
        # Complete strict-concurrency checking of the inherited FileHandle
        # callback is a separate, still-unresolved baseline limitation.
        flags = ["-swift-version", "5", "-default-isolation", "MainActor", "-parse-as-library"]
        executable = work / "logger-checks"
        run([
            "xcrun", "--sdk", "macosx", "swiftc", *flags, str(repo / OWNED_PATH),
            str(repo / LOGGER_BRIDGE_PATH), str(repo / KEYS_PATH), str(repo / MIGRATION_PATH),
            str(reference), str(repo / SEARCH_PATH), str(repo / "scripts/verify_eagle_diagnostic_logger.swift"),
            "-o", str(executable),
        ])
        for mode in ("presentation", "rotation", "owned-capture", "public-capture"):
            fixture = work / mode
            fixture.mkdir()
            run([str(executable), mode, str(fixture)])

        sdk = run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], capture_output=True, text=True).stdout.strip()
        for name, optimization in (("Debug", "-Onone"), ("Release", "-O")):
            module = "EagleDiagnostics" + name
            output = work / ("lib" + module + ".a")
            run([
                "xcrun", "--sdk", "iphoneos", "swiftc", *flags, optimization,
                "-target", "arm64-apple-ios16.0", "-sdk", sdk, "-emit-module",
                "-emit-library", "-static", "-module-name", module,
                "-emit-module-path", str(work / (module + ".swiftmodule")),
                str(repo / OWNED_PATH), "-o", str(output),
            ])
            symbols = run(["xcrun", "nm", "-u", str(output)], capture_output=True, text=True).stdout
            assert all(name not in symbols for name in ("laramgr", "EagleAccessManager", "RemoteCall", "DarkSword", "EaglePreferenceKeys"))
            print(f"PASS: isolated {name} iOS diagnostic service, original Swift 5 concurrency mode", flush=True)
    print("PASS: temporary logs/fixtures removed; no device, IPA or app-global logger initialization", flush=True)


if __name__ == "__main__":
    main()
