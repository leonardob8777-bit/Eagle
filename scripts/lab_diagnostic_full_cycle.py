#!/usr/bin/env python3
"""Run the pre-single-owner Swift logger and native writers in one process.

This historical counterexample is frozen at 444f04bb; the current product
uses verify_eagle_diagnostic_single_owner.py. No access engine is run.
"""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration
from lab_diagnostic_single_sink_candidate import baseline_source


ROOT = Path(__file__).resolve().parents[1]
LOGGER = ROOT / "EagleSources/EagleServices/Diagnostics/EagleDiagnosticLogger.swift"
FILES = ROOT / "EagleSources/EagleAdapters/Diagnostics/EagleLogFiles.swift"
SWIFT = ROOT / "scripts/fixtures/DiagnosticFullCycle.swift"
DS = ROOT / "EagleSources/kexploit/darksword.m"
UTILS = ROOT / "EagleSources/kexploit/utils.m"
HEADER = ROOT / "EagleSources/EagleServices/Diagnostics/EagleNativeLogNames.h"
PREPARE = ROOT / "EagleSources/EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift"
COORDINATOR = ROOT / "EagleSources/EagleAdapters/Access/EaglePrepareRunCoordinator.swift"
MANAGER = ROOT / "EagleSources/classes/EagleAccessManager.swift"


def native_unit() -> str:
    ds = baseline_source(DS)
    utils = baseline_source(UTILS)
    helpers = "\n\n".join((
        declaration(ds, "static int pe_log_file_fd(void) {"),
        declaration(ds, "static void pe_log_file_write(const char *message) {"),
        declaration(ds, "static void pe_log(const char *fmt, ...) {"),
        declaration(utils, "static void utils_log_file(const char *fmt, ...) {"),
    ))
    assert "pe_log_file_write(buf);" in helpers
    assert "g_log_callback(buf)" in helpers
    assert 'EagleDarkSwordCallbackSink.shared.emitLog("(ds) \\(message)")' in PREPARE.read_text()
    assert "host?.enqueueDSLog(message)" in COORDINATOR.read_text()
    assert "globallogger.log(batch)" in baseline_source(MANAGER)
    return f'''#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef void (*ds_log_callback_t)(const char *);
static ds_log_callback_t g_log_callback;
static NSString *fixture_directory;
extern void fixture_swift_callback(const char *message);

static NSArray<NSString *> *fixture_paths(NSSearchPathDirectory directory,
                                           NSSearchPathDomainMask domains, BOOL expand) {{
    (void)directory; (void)domains; (void)expand;
    return @[fixture_directory];
}}

#import "{HEADER}"
#define NSSearchPathForDirectoriesInDomains fixture_paths
{helpers}
#undef NSSearchPathForDirectoriesInDomains

void fixture_native_configure(const char *directory) {{
    fixture_directory = [NSString stringWithUTF8String:directory];
    g_log_callback = fixture_swift_callback;
}}

void fixture_native_ds(const char *message) {{ pe_log("%s", message); }}
void fixture_native_utils(const char *message) {{ utils_log_file("%s", message); }}
'''


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-diagnostic-full-cycle-") as temp:
        root = Path(temp)
        objc = root / "native.m"
        obj = root / "native.o"
        binary = root / "full-cycle"
        historical_logger = root / "HistoricalDiagnosticLogger.swift"
        historical_logger.write_text(baseline_source(LOGGER))
        objc.write_text(native_unit())
        subprocess.run([
            "xcrun", "clang", "-x", "objective-c", "-std=gnu11", "-Wall",
            "-Wextra", "-Werror", "-c", str(objc), "-o", str(obj),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-warnings-as-errors",
            "-parse-as-library", str(FILES), str(historical_logger), str(SWIFT), str(obj),
            "-framework", "Foundation", "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=90)
        for mode in ("baseline", "ui-only", "late-open"):
            directory = root / mode
            directory.mkdir()
            result = subprocess.run([str(binary), mode, str(directory)], cwd=ROOT,
                                    capture_output=True, text=True, timeout=30)
            if result.returncode != 0:
                print(result.stdout, result.stderr)
                for log in directory.glob("*.log"):
                    print(log.name, repr(log.read_text()))
                raise AssertionError((mode, result.returncode))
            print(result.stdout, end="")
    print("PASS: real Swift logger/native helper cycle; UI-only avoids duplicates but late open still splits")


if __name__ == "__main__":
    main()
