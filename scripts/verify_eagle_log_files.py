#!/usr/bin/env python3
"""Exercise shared log paths and file-only native writers in temporary storage.

The native fixture extracts only the three append helpers. It never compiles
or executes an access engine, and redirects directory discovery to scratch.
"""
from pathlib import Path
from hashlib import sha256
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_eagle_engine_preferences import verify_sources as verify_engine_preference_sources

REFERENCE = "a76dde3"
NATIVE_BASELINES = {"utils.m": "a9146bb5", "darksword.m": "081a4c87"}
PRE_RETRY_REVIEW = "e00e3e2b"
POST_RETRY_REVIEW = "f9a89c8a"
SINGLE_OWNER_BASE = "444f04bbe1939acc37c66e22478c78e457bc2e91"
PATHS = app_source_path("EagleAdapters/Diagnostics/EagleLogFiles.swift")
LOGGER = app_source_path("EagleServices/Diagnostics/EagleDiagnosticLogger.swift")
HEADER = app_source_path("EagleServices/Diagnostics/EagleNativeLogNames.h")


def once(source, old, new):
    assert source.count(old) == 1, "Log fixture source boundary changed: " + old[:100]
    return source.replace(old, new, 1)


def verify_sources(root):
    # Verify the original log-path cut, the intermediate safety changes, and
    # the current native files against their reviewed retry commit.
    verify_engine_preference_sources(root)
    header = (root / HEADER).read_text()
    paths = (root / PATHS).read_text()
    native_name = re.search(r'^#define EAGLE_CURRENT_LOG_FILENAME @"([^"]+)"$', header, re.M)
    swift_name = re.search(r'    static let currentFilename = "([^"]+)"', paths)
    assert native_name and swift_name and native_name[1] == swift_name[1] == "eagle.log"
    assert all(token in header for token in (
        "EagleOpenNativeLogFile", "O_NOFOLLOW", "O_NONBLOCK", "O_CLOEXEC",
        "O_CREAT | O_EXCL", "S_ISREG(status.st_mode)", "status.st_nlink != 1",
    ))
    sources = {}
    include = '#import "../EagleServices/Diagnostics/EagleNativeLogNames.h"\n'
    for filename, first_include in (("utils.m", '#import "utils.h"\n'),
                                    ("darksword.m", '#include "darksword.h"\n')):
        path = app_source_path("kexploit/" + filename)
        previous = subprocess.check_output(["git", "show", f"{REFERENCE}:{path}"], cwd=root, text=True)
        expected = once(previous, first_include, first_include + include)
        expected = once(expected, 'stringByAppendingPathComponent:@"lara.log"',
                        'stringByAppendingPathComponent:EAGLE_CURRENT_LOG_FILENAME')
        frozen_log_cut = subprocess.check_output(
            ["git", "show", f"8c5b54a:{path}"], cwd=root, text=True
        )
        assert frozen_log_cut == expected, "Frozen native log-path cut changed: " + filename
        current = (root / path).read_text()
        pre_retry = subprocess.check_output(
            ["git", "show", f"{PRE_RETRY_REVIEW}:{path}"], cwd=root, text=True
        )
        reviewed = subprocess.check_output(
            ["git", "show", f"{NATIVE_BASELINES[filename]}:{path}"], cwd=root, text=True
        )
        if filename == "utils.m":
            # Preserve the whole historical file. Only the reviewed ASLR helper,
            # two functions, and their now-unused fixed-offset constant may
            # differ. Every replacement body remains hash-pinned.
            reviewed = once(reviewed, "static const uint32_t PROC_PFLAG_OFFSET = 0x454;\n", "")
            offset_helper = declaration(pre_retry, "static bool aslr_validated_pflag_offset(uint32_t *offset) {")
            assert sha256(offset_helper.encode()).hexdigest() == (
                "b1a3cec8eca65bfd6b720ea3c0b3782bdad2b3307d4e218543ff20f30789b02f"
            )
            reviewed = once(reviewed, "bool aslrstate;\n", "bool aslrstate;\n\n" + offset_helper + "\n")
            for old_signature, new_signature, digest in (
                ("void getaslrstate(void) {", "bool getaslrstate(void) {",
                 "9bf04f5f07973d5f599bca2d82e2c4c42997fb3096552322e62e01938dfa8dba"),
                ("int toggleaslr(void) {", "int toggleaslr(void) {",
                 "48a3e1dd44f0afba3a821d48b7782cf355c794742332dbcb41e30c66863ffaa4"),
            ):
                new_body = declaration(pre_retry, new_signature)
                assert sha256(new_body.encode()).hexdigest() == digest, new_signature
                reviewed = once(reviewed, declaration(reviewed, old_signature), new_body)
        if filename == "darksword.m":
            allocation = "    default_file_content = calloc(1, target_file_size);\n"
            guard = (
                "    if (!default_file_content) {\n"
                "        pe_log(\"failed to allocate default file content\");\n"
                "        ds_progresssafe(0.99);\n"
                "        return -1;\n"
                "    }\n"
            )
            reviewed = once(reviewed, allocation, allocation + guard)
            # Preserve the entire historical native-file freeze. The checked
            # read is an additive safety path; only its exact reviewed bodies
            # and the legacy oversize mutex-order repair may differ.
            oversize_before = (
                "    pthread_mutex_lock(&krwLock);\n"
                "    if (size > EARLY_KRW_LENGTH) { pe_log(\"error: size > EARLY_KRW_LENGTH\"); return; }\n"
            )
            oversize_after = (
                "    if (size > EARLY_KRW_LENGTH) { pe_log(\"error: size > EARLY_KRW_LENGTH\"); return; }\n"
                "    pthread_mutex_lock(&krwLock);\n"
            )
            reviewed = once(reviewed, oversize_before, oversize_after)
            checked_internal = '''// This additive read path reports syscall and length failures without changing
// the legacy DarkSword API. It owns the same mutex as early_kread so target
// selection and the data read cannot cross another KRW operation.
static bool early_kread_checked(uint64_t where, void *out, uint64_t size) {
    if (!out || size == 0 || size > EARLY_KRW_LENGTH || !g_ds_ready ||
        where > UINT64_MAX - (size - 1) ||
        !ds_isvalid(where) || !ds_isvalid(where + size - 1)) return false;

    uint8_t target[EARLY_KRW_LENGTH] = {0};
    uint8_t scratch[EARLY_KRW_LENGTH] = {0};
    memcpy(target, &where, sizeof(where));
    bool complete = false;

    if (pthread_mutex_lock(&krwLock) != 0) return false;
    int selected = setsockopt(control_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                              target, (socklen_t)EARLY_KRW_LENGTH);
    if (selected == 0) {
        socklen_t read_length = (socklen_t)size;
        int read_result = getsockopt(rw_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                                     scratch, &read_length);
        if (read_result == 0 && read_length == (socklen_t)size) {
            complete = true;
        }
    }
    if (pthread_mutex_unlock(&krwLock) != 0) return false;
    if (complete) memcpy(out, scratch, (size_t)size);
    return complete;
}

'''
            reviewed = once(reviewed, "static uint64_t early_kread64(uint64_t where) {",
                            checked_internal + "static uint64_t early_kread64(uint64_t where) {")
            checked_public = '''bool ds_kread_checked(uint64_t address, void *out, uint64_t size) {
    return early_kread_checked(address, out, size);
}

bool ds_kread64_checked(uint64_t address, uint64_t *out) {
    if (!out) return false;
    uint64_t value = 0;
    if (!early_kread_checked(address, &value, sizeof(value))) return false;
    *out = value;
    return true;
}

'''
            reviewed = once(reviewed, "uint32_t ds_kread32(uint64_t address) {",
                            checked_public + "uint32_t ds_kread32(uint64_t address) {")
            checked_compare_write = '''bool ds_kwrite32_checked_compare(uint64_t address, uint32_t expected, uint32_t desired) {
    if (!g_ds_ready || control_socket < 0 || rw_socket < 0 ||
        (address & (sizeof(uint32_t) - 1)) != 0 ||
        address > UINT64_MAX - (EARLY_KRW_LENGTH - 1) ||
        !ds_isvalid(address) || !ds_isvalid(address + EARLY_KRW_LENGTH - 1)) {
        return false;
    }

    uint8_t target[EARLY_KRW_LENGTH] = {0};
    uint8_t block[EARLY_KRW_LENGTH] = {0};
    uint8_t readback[sizeof(uint32_t)] = {0};
    memcpy(target, &address, sizeof(address));
    if (pthread_mutex_lock(&krwLock) != 0) return false;

    bool success = false;
    do {
        if (setsockopt(control_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                       target, (socklen_t)EARLY_KRW_LENGTH) != 0) break;
        socklen_t blockLength = (socklen_t)EARLY_KRW_LENGTH;
        if (getsockopt(rw_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                       block, &blockLength) != 0 ||
            blockLength != (socklen_t)EARLY_KRW_LENGTH) break;

        uint32_t observed = 0;
        memcpy(&observed, block, sizeof(observed));
        if (observed != expected) break;
        if (observed != desired) {
            memcpy(block, &desired, sizeof(desired));
            if (setsockopt(rw_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                           block, (socklen_t)EARLY_KRW_LENGTH) != 0) break;
        }

        if (setsockopt(control_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                       target, (socklen_t)EARLY_KRW_LENGTH) != 0) break;
        socklen_t readbackLength = (socklen_t)sizeof(readback);
        if (getsockopt(rw_socket, IPPROTO_ICMPV6, ICMP6_FILTER,
                       readback, &readbackLength) != 0 ||
            readbackLength != (socklen_t)sizeof(readback)) break;
        uint32_t verified = 0;
        memcpy(&verified, readback, sizeof(verified));
        success = verified == desired;
    } while (false);

    if (pthread_mutex_unlock(&krwLock) != 0) return false;
    return success;
}

'''
            reviewed = once(reviewed, "void ds_kwrite16(uint64_t addr, uint16_t val) {",
                            checked_compare_write + "void ds_kwrite16(uint64_t addr, uint16_t val) {")
            checked_compare_write64 = declaration(
                pre_retry,
                "bool ds_kwrite64_checked_compare(uint64_t address, uint64_t expected, uint64_t desired) {",
            )
            assert sha256(checked_compare_write64.encode()).hexdigest() == (
                "f05884e79bc856f3497387872f77e0b29b30625211630e15f43f34625aca0a83"
            )
            reviewed = once(reviewed, "void ds_kwrite16(uint64_t addr, uint16_t val) {",
                            checked_compare_write64 + "\n\nvoid ds_kwrite16(uint64_t addr, uint16_t val) {")
        assert pre_retry == reviewed, "Historical native log source changed: " + filename
        post_retry = subprocess.check_output(
            ["git", "show", f"{POST_RETRY_REVIEW}:{path}"], cwd=root, text=True
        )
        old_reset = "ds_prepare_reset_process_lookup_cache"
        if old_reset in post_retry:
            assert post_retry.count(old_reset) == 1
            post_retry = post_retry.replace(old_reset, "eagle_darksword_reset_process_lookup_cache")
        if filename == "utils.m":
            failed_start = (
                "    if (xpf_start_with_kernel_path(kcpath.UTF8String) != 0) {\n"
                "        printf(\"xpf start error: %s\\n\", xpf_get_error());\n"
            )
            reviewed_failed_close = (
                "        // libxpf can return after open/mmap without releasing its global state.\n"
                "        xpf_stop();\n"
            )
            post_retry = once(post_retry, failed_start, failed_start + reviewed_failed_close)
            startup_probe = "    uint64_t t1sz_boot = xpf_gett1szboot();\n"
            reviewed_close = (
                "    // This startup probe only needs the resolved value. Release XPF's global\n"
                "    // file descriptor, mapping and decompressed image before a later offset\n"
                "    // resolution initializes XPF again.\n"
                "    xpf_stop();\n"
            )
            post_retry = once(post_retry, startup_probe, startup_probe + reviewed_close)
        if filename == "darksword.m":
            # Readiness now follows both process and task validation in the
            # recovery and fresh primitive routes. Pin that complete native
            # function before permitting this reviewed delta to the freeze.
            reviewed_pe = declaration(current, "static int pe(void) {")
            assert sha256(reviewed_pe.encode()).hexdigest() == (
                "18ca75a3b2750fc66d30d554ab792e5971145ecfa4edd9c0c935d88ee0009d05"
            )
            post_retry = once(
                post_retry, declaration(post_retry, "static int pe(void) {"),
                reviewed_pe,
            )
            # Reviewed retry progress resets live in the native file as well.
            # Pin the complete callback, scan and attempt bodies before
            # advancing this whole-file log safety freeze.
            post_retry = once(
                post_retry, "static ds_progress_callback_t g_progress_callback = NULL;\n",
                "static ds_progress_callback_t g_progress_callback = NULL;\n"
                "static double g_max_progress = 0.0;\n",
            )
            for signature, digest in (
                ("static void ds_progress(double progress) {",
                 "0c2033fb4aacbd142ee569932da7f601a29640931206cc8dc3219a14d63f5c37"),
                ("static int64_t find_and_corrupt_socket(",
                 "a440b035f2e885bc54b8af144028ccbd51721f4eb004dfc1877e5f7b13aceb14"),
                ("int ds_run(void) {",
                 "837b8d61abe0b4e3b6884e9f4b2504bcfbd9bae69d7b3658ff3006575dc2d930"),
            ):
                reviewed_body = declaration(current, signature)
                assert sha256(reviewed_body.encode()).hexdigest() == digest, signature
                post_retry = once(post_retry, declaration(post_retry, signature), reviewed_body)
        # The access engine remains frozen except for the reviewed writer
        # exchange. The new methods are also executed in the separate
        # single-owner cycle, including replacement, clear and fault cases.
        historical = subprocess.check_output(
            ["git", "show", f"{SINGLE_OWNER_BASE}:{path}"], cwd=root, text=True
        )
        assert historical == post_retry, "Historical native review chain drifted: " + filename
        updated = once(
            post_retry,
            '#import "../EagleServices/Diagnostics/EagleNativeLogNames.h"',
            '#import "../EagleServices/Diagnostics/EagleDiagnosticSink.h"',
        )
        if filename == "utils.m":
            signature = "static void utils_log_file(const char *fmt, ...) {"
            method = declaration(current, signature)
            assert sha256(method.encode()).hexdigest() == (
                "c91b07f1922ab122864d92e08f742b9d8d661b2bdc8a8421998ba42b640c863a"
            ), "New utils writer changed without review"
            updated = once(updated, declaration(updated, signature), method)
        else:
            old_fd = declaration(updated, "static int pe_log_file_fd(void) {")
            updated = once(updated, old_fd + "\n\n", "")
            for old_signature, new_signature, digest in (
                ("static void pe_log_file_write(const char *message) {",
                 "static int pe_log_file_write(const char *message) {",
                 "5fa58ef563799ae83f4962f0eeff16b1b7af481cc2c5cbfd95374d8fd7dad485"),
                ("static void pe_log(const char *fmt, ...) {",
                 "static void pe_log(const char *fmt, ...) {",
                 "3cad21288bd246cb1a648beea43df176f685bc704d50a5c5735d57b8d5b7e466"),
            ):
                method = declaration(current, new_signature)
                assert sha256(method.encode()).hexdigest() == digest, new_signature
                updated = once(updated, declaration(updated, old_signature), method)
        assert current == updated, "Native logic changed beyond the reviewed writer exchange: " + filename
        sources[filename] = current
    view = (root / app_source_path("views/app/LogsView.swift")).read_text()
    assert "logger.makeShareSnapshot()" in view and "ShareLink(item: logsURL)" not in view
    assert "EagleLogShareExport" in view and "deinit" in view and "lara.log" not in view
    report = (root / app_source_path("classes/EaglePrepareDiagnostics.swift")).read_text()
    writer = declaration(report, "    nonisolated private static func writeReport(")
    for snippet in (
        "let files = EagleLogFiles(directory: documents)", "let source = files.current",
        "let previousSessions = files.previousSessions()",
        "previousSessions.first.map { readTail($0, maximumBytes: 256 * 1024) }",
        "previousSessions.dropFirst().first.map { readTail($0, maximumBytes: 256 * 1024) }",
    ):
        assert snippet in writer, "Prepare report no longer uses shared log selection: " + snippet
    assert "lara.log" not in writer
    return sources, report


def native_unit(root, sources):
    prelude = r'''#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>
'''
    prelude += r'''
static NSString *fixture_directory;
static int fixture_fds[2] = {-1, -1};
static int fixture_count;
static int fixture_attempts;
static NSArray<NSString *> *fixture_paths(NSSearchPathDirectory directory, NSSearchPathDomainMask domains, BOOL expand) {
    (void)directory; (void)domains; (void)expand;
    return fixture_directory ? @[fixture_directory] : @[];
}
static int fixture_open(const char *path, int flags, ...) {
    fixture_attempts++;
    int fd;
    if (flags & O_CREAT) {
        va_list arguments;
        va_start(arguments, flags);
        mode_t mode = (mode_t)va_arg(arguments, int);
        va_end(arguments);
        fd = open(path, flags, mode);
    } else {
        fd = open(path, flags);
    }
    if (fd >= 0 && fixture_count < 2) fixture_fds[fixture_count++] = fd;
    return fd;
}
#define open fixture_open
'''
    prelude += '#import "' + str(root / HEADER) + '"\n'
    prelude += r'''
#undef open
#define NSSearchPathForDirectoriesInDomains fixture_paths
'''
    helpers = "\n\n".join((
        declaration(sources["utils.m"], "static void utils_log_file(const char *fmt, ...) {"),
        declaration(sources["darksword.m"], "static int pe_log_file_fd(void) {"),
        declaration(sources["darksword.m"], "static void pe_log_file_write(const char *message) {"),
    ))
    assert all(name not in helpers for name in ("ds_run", "ds_kread", "ds_kwrite", "RemoteCall", "utils_init"))
    wrappers = r'''
#undef open
#undef NSSearchPathForDirectoriesInDomains
void fixture_native_configure(const char *path) { fixture_directory = [NSString stringWithUTF8String:path]; }
void fixture_native_utils(const char *message) { utils_log_file("%s", message); }
void fixture_native_ds(const char *message) { pe_log_file_write(message); }
int fixture_native_fd_count(void) { return fixture_count; }
int fixture_native_attempt_count(void) { return fixture_attempts; }
uint64_t fixture_native_inode(int index) {
    struct stat info;
    return index >= 0 && index < fixture_count && fstat(fixture_fds[index], &info) == 0 ? (uint64_t)info.st_ino : 0;
}
int fixture_native_flags(int index) { return index >= 0 && index < fixture_count ? fcntl(fixture_fds[index], F_GETFL) : -1; }
'''
    return prelude + helpers + wrappers


def report_unit(report):
    extracted = "import Foundation\n\nnonisolated enum FixturePrepareReport {\n"
    for marker in (
        "    nonisolated private static func writeReport(",
        "    nonisolated private static func readTail(",
        "    nonisolated private static func pruneReports(",
        "    nonisolated private static func redact(",
        "    nonisolated private static func filenameTimestamp(",
    ):
        block = declaration(report, marker)
        if "writeReport" in marker:
            original = '''        let documents = try manager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )'''
            block = once(block, original,
                         '        let documents = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)')
            staging = '''        let staging = try manager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )'''
            block = once(block, staging,
                         '        let staging = documents.appendingPathComponent("private-staging", isDirectory: true)\n'
                         '        try manager.createDirectory(at: staging, withIntermediateDirectories: true)')
            opened = '        defer { _ = Darwin.close(reportsFD) }'
            swap = r'''        // Fixture-only race: replace the visible path after its descriptor opens.
        if CommandLine.arguments[1] == "swapped-before-publish" {
            let moved = documents.appendingPathComponent("moved", isDirectory: true)
            let outside = documents.appendingPathComponent("outside", isDirectory: true)
            for index in 1...12 {
                let old = destinationFolder.appendingPathComponent(
                    "Eagle-Prepare-Diagnostic-old-\(index).txt"
                )
                try Data("old".utf8).write(to: old)
            }
            try manager.moveItem(at: destinationFolder, to: moved)
            try manager.createDirectory(at: outside, withIntermediateDirectories: false)
            try manager.createSymbolicLink(at: destinationFolder, withDestinationURL: outside)
        }'''
            block = once(block, opened, opened + "\n" + swap)
        if "filenameTimestamp" in marker:
            block = once(block, "Date()", "Date(timeIntervalSince1970: 0)")
        extracted += block.replace("nonisolated private static func", "nonisolated static func", 1) + "\n\n"
    extracted += "}\n"
    assert ".documentDirectory" not in extracted and "metadata()" not in extracted
    return extracted


def main():
    root = Path(__file__).resolve().parents[1]
    sources, report = verify_sources(root)
    with tempfile.TemporaryDirectory(prefix="eagle-log-files-") as directory:
        work = Path(directory)
        # The report/history fixture predates the single-owner exchange. Keep
        # its old writer/logger pair frozen; the current runtime is executed
        # by verify_eagle_diagnostic_single_owner.py instead.
        historical_sources = {
            filename: subprocess.check_output(
                ["git", "show", f"{SINGLE_OWNER_BASE}:{app_source_path('kexploit/' + filename)}"],
                cwd=root, text=True,
            ) for filename in sources
        }
        native = work / "NativeLogHelpers.m"
        native.write_text(native_unit(root, historical_sources))
        native_object = work / "NativeLogHelpers.o"
        subprocess.run(["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
                        "-c", str(native), "-o", str(native_object)], check=True, timeout=60)
        report_source = work / "PrepareReport.swift"; report_source.write_text(report_unit(report))
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                        "-strict-concurrency=complete", "-warnings-as-errors", "-typecheck", str(root / PATHS)],
                       check=True, timeout=60)
        historical_logger = work / "HistoricalDiagnosticLogger.swift"
        historical_logger.write_text(subprocess.check_output(
            ["git", "show", f"{SINGLE_OWNER_BASE}:{LOGGER}"], cwd=root, text=True
        ))
        binary = work / "verify"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                        "-parse-as-library", str(root / PATHS), str(historical_logger), str(report_source),
                        str(root / "scripts/verify_eagle_log_files.swift"), str(native_object),
                        "-framework", "Foundation", "-o", str(binary)], check=True, timeout=120)
        for mode in ("paths", "shared-writers", "reports", "linked-report-folder",
                     "report-retention", "swapped-report-folder", "swapped-before-publish",
                     "invalid-current-directory", "invalid-current-permission"):
            scratch = work / mode; scratch.mkdir()
            subprocess.run([str(binary), mode, str(scratch)], check=True, timeout=60)
    print("PASS: whole-file native pin outside reviewed writer exchange; current sink has its own runtime gate; report/history paths preserved")


if __name__ == "__main__":
    main()
