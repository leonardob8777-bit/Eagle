#!/usr/bin/env python3
"""Exercise production logger/native writers with one diagnostic sink.

Only the app-global logger path and C test hooks are projected into a
disposable process. No Prepare exploit or device operation is linked.
"""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration
from lab_diagnostic_single_sink_candidate import projected_bridge, once

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources"
LOGGER = SOURCE / "EagleServices/Diagnostics/EagleDiagnosticLogger.swift"
SINK = SOURCE / "EagleServices/Diagnostics/EagleDiagnosticSink.c"
SINK_HEADER = SOURCE / "EagleServices/Diagnostics/EagleDiagnosticSink.h"
FILES = SOURCE / "EagleAdapters/Diagnostics/EagleLogFiles.swift"
BRIDGE = SOURCE / "classes/Logger.swift"
BOOT_HASH = SOURCE / "funcs/getbmhash.swift"
PREFERENCES = SOURCE / "EagleCore/Preferences/EaglePreferenceKeys.swift"
DS = SOURCE / "kexploit/darksword.m"
UTILS = SOURCE / "kexploit/utils.m"
MANAGER = SOURCE / "classes/EagleAccessManager.swift"
VIEW = SOURCE / "views/app/LogsView.swift"
FIXTURE = ROOT / "scripts/fixtures/DiagnosticSingleSinkCycle.swift"
STRESS = ROOT / "scripts/fixtures/DiagnosticSingleSinkStress.c"


def native_unit() -> str:
    ds = DS.read_text()
    utils = UTILS.read_text()
    assert "EagleOpenNativeLogFile" not in ds + utils
    assert "eagle_diagnostic_sink_append" in ds + utils
    assert "globallogger.presentNativeLog(batch)" in MANAGER.read_text()
    assert "globallogger.log(batch)" not in MANAGER.read_text()
    view = VIEW.read_text()
    assert "ShareLink(item: logsURL)" not in view
    assert "logger.makeShareSnapshot()" in view
    pe_write = declaration(ds, "static int pe_log_file_write(const char *message) {")
    pe = declaration(ds, "static void pe_log(const char *fmt, ...) {")
    utils_write = declaration(utils, "static void utils_log_file(const char *fmt, ...) {")
    return f'''#import <Foundation/Foundation.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "{SINK_HEADER}"

typedef void (*ds_log_callback_t)(const char *);
static ds_log_callback_t g_log_callback;
extern void fixture_swift_callback(const char *message);

{pe_write}
{pe}
{utils_write}

void fixture_native_configure(const char *directory) {{
    (void)directory;
    g_log_callback = fixture_swift_callback;
}}
void fixture_native_ds(const char *message) {{ pe_log("%s", message); }}
void fixture_native_utils(const char *message) {{ utils_log_file("%s", message); }}
'''


def sink_bindings() -> str:
    return '''import Foundation
@_silgen_name("eagle_diagnostic_sink_claim")
nonisolated func eagle_diagnostic_sink_claim(_ owner: UInt64) -> Int32
@_silgen_name("eagle_diagnostic_sink_install")
nonisolated func eagle_diagnostic_sink_install(_ fd: Int32, _ owner: UInt64,
                                               _ reset: Int32,
                                               _ path: UnsafePointer<CChar>) -> Int32
@_silgen_name("eagle_diagnostic_sink_append")
nonisolated func eagle_diagnostic_sink_append(_ bytes: UnsafeRawPointer, _ count: Int,
                                              _ sync: Int32) -> Int32
@_silgen_name("eagle_diagnostic_sink_clear")
nonisolated func eagle_diagnostic_sink_clear() -> Int32
@_silgen_name("eagle_diagnostic_sink_sync")
nonisolated func eagle_diagnostic_sink_sync() -> Int32
@_silgen_name("eagle_diagnostic_sink_state")
nonisolated func eagle_diagnostic_sink_state() -> Int32
@_silgen_name("eagle_diagnostic_sink_snapshot_to_fd")
nonisolated func eagle_diagnostic_sink_snapshot_to_fd(
    _ owner: UInt64, _ path: UnsafePointer<CChar>, _ destination: Int32,
    _ maximumBytes: Int
) -> Int32
'''


def fixture_unit() -> str:
    source = FIXTURE.read_text()
    for old, new in (
        ("eagle_candidate_", "eagle_diagnostic_sink_"),
        ("logger.filePersistenceNotice", "logger.filePersistenceNotice"),
    ):
        source = source.replace(old, new)
    return source


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-product-single-owner-") as temporary:
        root = Path(temporary)
        bindings = root / "SinkBindings.swift"
        bridge = root / "ProjectedBridge.swift"
        fixture = root / "ProductSingleSinkCycle.swift"
        native = root / "ExtractedWriters.m"
        bindings.write_text(sink_bindings())
        bridge.write_text(projected_bridge())
        fixture.write_text(fixture_unit())
        native.write_text(native_unit())
        sink_object = root / "sink.o"
        native_object = root / "native.o"
        binary = root / "check"
        for source, output, language in (
            (SINK, sink_object, "c"), (native, native_object, "objective-c")
        ):
            subprocess.run([
                "xcrun", "clang", "-x", language, "-std=gnu11",
                "-DEAGLE_DIAGNOSTIC_TESTING", "-Wall", "-Wextra", "-Werror",
                "-c", str(source), "-o", str(output),
            ], cwd=ROOT, check=True, timeout=60)
        swift_sources = [FILES, LOGGER, bindings, bridge, BOOT_HASH, PREFERENCES, fixture]
        subprocess.run([
            "xcrun", "swiftc", "-DEAGLE_PRODUCT_SINK", "-swift-version", "5",
            "-default-isolation", "MainActor",
            "-warnings-as-errors", "-parse-as-library", *map(str, swift_sources),
            str(native_object), str(sink_object), "-framework", "Foundation",
            "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=90)
        for mode in ("pre-owner", "bridge", "normal", "shared-writers",
                     "invalid-current-directory", "invalid-current-permission",
                     "startup-present-swapped", "startup-absent-swapped",
                     "install-retry", "install-retry-replaced", "install-retry-bounded",
                     "replaced", "replaced-state",
                     "hardlink", "fault",
                     "snapshot-normal", "snapshot-replaced", "snapshot-symlink",
                     "snapshot-fifo", "snapshot-hardlink", "snapshot-pending",
                     "snapshot-large", "snapshot-fault", "snapshot-concurrent",
                     "snapshot-replaced-during",
                     "recovered", "recovered-clear", "recovery-fault", "overflow",
                     "second-owner", "pending-second-owner"):
            directory = root / mode
            directory.mkdir()
            result = subprocess.run([str(binary), mode, str(directory)], cwd=ROOT,
                                    capture_output=True, text=True, timeout=30)
            if result.returncode != 0:
                print(result.stdout, result.stderr)
                raise AssertionError((mode, result.returncode))
            print(result.stdout, end="")
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True, timeout=30
        ).strip()
        subprocess.run([
            "xcrun", "swiftc", "-DEAGLE_PRODUCT_SINK", "-target", "arm64e-apple-ios16.0", "-sdk", sdk,
            "-swift-version", "5", "-default-isolation", "MainActor",
            "-warnings-as-errors", "-parse-as-library", "-typecheck",
            *map(str, swift_sources),
        ], cwd=ROOT, check=True, timeout=90)
        for source, output, language in (
            (SINK, root / "sink-arm64e.o", "c"),
            (native, root / "native-arm64e.o", "objective-c"),
        ):
            subprocess.run([
                "xcrun", "--sdk", "iphoneos", "clang", "-arch", "arm64e",
                "-miphoneos-version-min=16.0", "-x", language, "-std=gnu11",
                "-Wall", "-Wextra", "-Werror", "-c", str(source), "-o", str(output),
            ], cwd=ROOT, check=True, timeout=60)
        print("PASS: production logger, native writers, worker bridge and single sink on macOS and iOS arm64e")


if __name__ == "__main__":
    main()
