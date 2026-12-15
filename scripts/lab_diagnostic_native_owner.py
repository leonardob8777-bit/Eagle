#!/usr/bin/env python3
"""Characterize the pre-single-owner native FDs and Swift callback echo.

This runs the frozen 444f04bb helpers in a disposable Objective-C process.
The current product is checked by verify_eagle_diagnostic_single_owner.py.
It never initializes DarkSword, Prepare, RemoteCall, or device resources.
"""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration
from lab_diagnostic_single_sink_candidate import baseline_source


ROOT = Path(__file__).resolve().parents[1]
DS = ROOT / "EagleSources/kexploit/darksword.m"
UTILS = ROOT / "EagleSources/kexploit/utils.m"
HEADER = ROOT / "EagleSources/EagleServices/Diagnostics/EagleNativeLogNames.h"
PREPARE = ROOT / "EagleSources/EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift"
MANAGER = ROOT / "EagleSources/classes/EagleAccessManager.swift"


def native_unit() -> str:
    ds = baseline_source(DS)
    utils = baseline_source(UTILS)
    prepare = PREPARE.read_text()
    manager = baseline_source(MANAGER)
    # Confirm that the test still models the production delivery chain:
    # native file write, callback to Prepare, then globallogger's file write.
    pe = declaration(ds, "static void pe_log(const char *fmt, ...) {")
    assert pe.index("pe_log_file_write(buf);") < pe.index("g_log_callback(buf)")
    assert 'EagleDarkSwordCallbackSink.shared.emitLog("(ds) \\(message)")' in prepare
    assert "host?.enqueueDSLog(message)" in (
        ROOT / "EagleSources/EagleAdapters/Access/EaglePrepareRunCoordinator.swift"
    ).read_text()
    assert "globallogger.log(batch)" in manager
    helpers = "\n\n".join((
        declaration(ds, "static int pe_log_file_fd(void) {"),
        declaration(ds, "static void pe_log_file_write(const char *message) {"),
        pe,
        declaration(utils, "static void utils_log_file(const char *fmt, ...) {"),
    ))
    return f'''#import <Foundation/Foundation.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef void (*ds_log_callback_t)(const char *);
static ds_log_callback_t g_log_callback;
static NSString *fixture_directory;
static int swift_file_fd = -1;

static NSArray<NSString *> *fixture_paths(NSSearchPathDirectory directory,
                                           NSSearchPathDomainMask domains, BOOL expand) {{
    (void)directory; (void)domains; (void)expand;
    return @[fixture_directory];
}}

#import "{HEADER}"
#define NSSearchPathForDirectoriesInDomains fixture_paths
{helpers}
#undef NSSearchPathForDirectoriesInDomains

static void fixture_swift_callback(const char *message) {{
    char line[1200];
    int length = snprintf(line, sizeof(line), "(ds) %s\\n", message);
    if (length > 0 && length < (int)sizeof(line))
        (void)write(swift_file_fd, line, (size_t)length);
}}

int main(int argc, char **argv) {{
    if (argc != 3) return 64;
    @autoreleasepool {{
        fixture_directory = [NSString stringWithUTF8String:argv[2]];
        NSString *current = [fixture_directory stringByAppendingPathComponent:EAGLE_CURRENT_LOG_FILENAME];
        swift_file_fd = open(current.fileSystemRepresentation, O_WRONLY | O_APPEND | O_NOFOLLOW);
        if (swift_file_fd < 0) return 65;
        g_log_callback = fixture_swift_callback;
        if (strcmp(argv[1], "replaced") == 0) {{
            NSString *old = [fixture_directory stringByAppendingPathComponent:@"old.log"];
            if (rename(current.fileSystemRepresentation, old.fileSystemRepresentation) != 0) return 66;
            int replacement = open(current.fileSystemRepresentation,
                                   O_WRONLY | O_CREAT | O_EXCL, 0600);
            if (replacement < 0) return 67;
            if (write(replacement, "replacement\\n", 12) != 12) return 68;
            close(replacement);
        }}
        pe_log("native-line");
        utils_log_file("utils-line");
        if (fsync(swift_file_fd) != 0) return 69;
        if (close(swift_file_fd) != 0) return 70;
    }}
    return 0;
}}
'''


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-native-owner-") as temp:
        root = Path(temp)
        source = root / "native-owner.m"
        binary = root / "native-owner"
        source.write_text(native_unit())
        subprocess.run([
            "xcrun", "clang", "-x", "objective-c", "-std=gnu11",
            "-Wall", "-Wextra", "-Werror", "-framework", "Foundation",
            str(source), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)

        normal = root / "normal"
        normal.mkdir()
        (normal / "eagle.log").write_text("swift-owned\n")
        subprocess.run([str(binary), "normal", str(normal)], check=True, timeout=10)
        lines = (normal / "eagle.log").read_text().splitlines()
        assert lines.count("(ds) native-line") == 2, lines
        assert lines.count("(utils) utils-line") == 1, lines

        replaced = root / "replaced"
        replaced.mkdir()
        (replaced / "eagle.log").write_text("swift-owned\n")
        subprocess.run([str(binary), "replaced", str(replaced)], check=True, timeout=10)
        old_lines = (replaced / "old.log").read_text().splitlines()
        new_lines = (replaced / "eagle.log").read_text().splitlines()
        assert old_lines == ["swift-owned", "(ds) native-line"], old_lines
        assert new_lines == ["replacement", "(ds) native-line", "(utils) utils-line"], new_lines

    print("PASS: extracted native helpers duplicate callback output and split on late pathname replacement")


if __name__ == "__main__":
    main()
