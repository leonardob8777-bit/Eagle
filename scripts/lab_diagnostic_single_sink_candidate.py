#!/usr/bin/env python3
"""Try one FD/lock against the pre-integration logger/native baseline.

This is a candidate projection. It does not replace Eagle's production logger
or run Prepare. The current product has a separate exact-source gate in
verify_eagle_diagnostic_single_owner.py; this historical lab remains pinned
to the reviewed source from which the candidate was developed.
"""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
BASELINE = "444f04bbe1939acc37c66e22478c78e457bc2e91"
LOGGER = ROOT / "EagleSources/EagleServices/Diagnostics/EagleDiagnosticLogger.swift"
BRIDGE = ROOT / "EagleSources/classes/Logger.swift"
BOOT_HASH = ROOT / "EagleSources/funcs/getbmhash.swift"
PREFERENCES = ROOT / "EagleSources/EagleCore/Preferences/EaglePreferenceKeys.swift"
FILES = ROOT / "EagleSources/EagleAdapters/Diagnostics/EagleLogFiles.swift"
DS = ROOT / "EagleSources/kexploit/darksword.m"
UTILS = ROOT / "EagleSources/kexploit/utils.m"
SINK = ROOT / "scripts/fixtures/EagleDiagnosticSingleSinkCandidate.c"
FIXTURE = ROOT / "scripts/fixtures/DiagnosticSingleSinkCycle.swift"
STRESS = ROOT / "scripts/fixtures/DiagnosticSingleSinkStress.c"


def once(source: str, old: str, new: str) -> str:
    assert source.count(old) == 1, f"projection drift: {old[:70]}"
    return source.replace(old, new, 1)


def baseline_source(path: Path) -> str:
    relative = path.relative_to(ROOT)
    return subprocess.check_output(
        ["git", "show", f"{BASELINE}:{relative}"], cwd=ROOT, text=True
    )


def replace_method(source: str, marker: str, updated: str) -> str:
    return once(source, declaration(source, marker), updated)


def projected_logger() -> str:
    source = baseline_source(LOGGER)
    declarations = '''@_silgen_name("eagle_candidate_claim")
nonisolated private func eagleCandidateClaim(_ owner: UInt64) -> Int32
@_silgen_name("eagle_candidate_install")
nonisolated private func eagleCandidateInstall(_ borrowedFD: Int32, _ owner: UInt64,
                                              _ resetForNewSession: Int32) -> Int32
@_silgen_name("eagle_candidate_append")
nonisolated private func eagleCandidateAppend(_ bytes: UnsafeRawPointer, _ length: Int,
                                              _ synchronize: Int32) -> Int32
@_silgen_name("eagle_candidate_clear")
nonisolated private func eagleCandidateClear() -> Int32
@_silgen_name("eagle_candidate_sync")
nonisolated private func eagleCandidateSync() -> Int32
@_silgen_name("eagle_candidate_state")
nonisolated private func eagleCandidateState() -> Int32

'''
    source = once(source, "import SwiftUI\n\n", "import SwiftUI\n\n" + declarations)
    source = once(source, "class EagleDiagnosticLogger: ObservableObject {\n",
                  '''class EagleDiagnosticLogger: ObservableObject {
    @Published private(set) var filePersistenceNotice: String?
    private let candidateOwnerToken = UInt64.random(in: 1...UInt64.max)
    nonisolated private let candidateOwnsSink: Bool

    private func refreshFilePersistenceNotice() {
        if !candidateOwnsSink {
            DispatchQueue.main.async {
                self.filePersistenceNotice = "Another logger owns the diagnostic file"
            }
            return
        }
        let notice: String?
        switch eagleCandidateState() {
        case 0: notice = nil
        case 1: notice = "Log file unavailable; diagnostics pending in memory"
        default: notice = "Log file failed; diagnostics may be incomplete"
        }
        DispatchQueue.main.async { self.filePersistenceNotice = notice }
    }

''')

    # The real worker entry point is nonisolated. Project only its existing
    # MainActor presentation block for native callbacks; keep log() intact.
    log = declaration(source, "    nonisolated func log(_ message: String)")
    start = log.index("        DispatchQueue.main.async {")
    end = log.index("\n\n        appendtofile([message])", start)
    presentation = log[start:end]
    source = once(source, "    nonisolated func log(_ message: String) {",
                  "    func presentNativeLog(_ message: String) {\n"
                  "        fileLock.lock()\n" + presentation + "\n"
                  "        fileLock.unlock()\n"
                  "        refreshFilePersistenceNotice()\n"
                  "    }\n\n"
                  "    nonisolated func log(_ message: String) {")

    source = once(source, "        self.logDirectory = logDirectory\n        setuplogfile()",
                  "        self.logDirectory = logDirectory\n"
                  "        candidateOwnsSink = eagleCandidateClaim(candidateOwnerToken) == 0\n"
                  "        if candidateOwnsSink { setuplogfile() }\n"
                  "        else { refreshFilePersistenceNotice() }")

    flush = declaration(source, "    func flushToDisk()")
    flush = once(flush, "        try? logfilehandle?.synchronize()",
                 "        if candidateOwnsSink { _ = eagleCandidateSync() }")
    source = replace_method(source, "    func flushToDisk()", flush)

    setup = declaration(source, "    private func setuplogfile()")
    setup = once(setup, "        if rotated { try? logfilehandle?.truncate(atOffset: 0) }",
                 "        if let handle = logfilehandle {\n"
                 "            _ = eagleCandidateInstall(handle.fileDescriptor, candidateOwnerToken,\n"
                 "                                      rotated ? 1 : 0)\n"
                 "        }")
    setup = once(setup,
                 "            try? logfilehandle?.write(contentsOf: data)\n"
                 "            try? logfilehandle?.synchronize()",
                 "            data.withUnsafeBytes { raw in\n"
                 "                if let pointer = raw.baseAddress {\n"
                 "                    _ = eagleCandidateAppend(pointer, raw.count, 1)\n"
                 "                }\n"
                 "            }")
    assert setup.endswith("    }")
    setup = setup[:-5] + "        refreshFilePersistenceNotice()\n    }"
    source = replace_method(source, "    private func setuplogfile()", setup)

    reopen = declaration(source, "    private func reopenlogfileondemand()")
    reopen = once(reopen, "        _ = try? logfilehandle?.seekToEnd()",
                  "        if let handle = logfilehandle {\n"
                  "            _ = eagleCandidateInstall(handle.fileDescriptor, candidateOwnerToken, 0)\n"
                  "        }\n"
                  "        _ = try? logfilehandle?.seekToEnd()\n"
                  "        refreshFilePersistenceNotice()")
    reopen = once(reopen, "    private func reopenlogfileondemand() {",
                  "    private func reopenlogfileondemand() {\n"
                  "        guard candidateOwnsSink else { return }")
    source = replace_method(source, "    private func reopenlogfileondemand()", reopen)

    clear = '''    @discardableResult
    func clearWithResult() -> Bool {
        guard candidateOwnsSink else { refreshFilePersistenceNotice(); return false }
        fileLock.lock()
        defer { fileLock.unlock() }
        reopenlogfileondemand()
        let result = eagleCandidateClear()
        refreshFilePersistenceNotice()
        guard result >= 0 else { return false }
        DispatchQueue.main.async {
            self.logs.removeAll()
            self.lastwasdivider = false
            self.pendingdivider = false
            self.lastmessage = nil
            self.repeatCount = 0
        }
        return true
    }'''
    source = replace_method(source, "    @discardableResult\n    func clearWithResult()", clear)

    capture = declaration(source, "    func capture()")
    capture = once(capture, "    func capture() {",
                   "    func capture() {\n"
                   "        guard candidateOwnsSink else { refreshFilePersistenceNotice(); return }")
    source = replace_method(source, "    func capture()", capture)

    stop = declaration(source, "    func stopcapture()")
    stop = once(stop,
                "        if let handle = logfilehandle {\n"
                "            try? handle.synchronize()\n"
                "            try? handle.close()\n"
                "            logfilehandle = nil\n"
                "        }",
                "        // The file owner lives for this process, independent of\n"
                "        // whether stdout/stderr capture is currently enabled.\n"
                "        if candidateOwnsSink { _ = eagleCandidateSync() }")
    source = replace_method(source, "    func stopcapture()", stop)

    append = declaration(source, "    nonisolated private func appendtofile(_ lines: [String])")
    append = once(append, "        guard let handle = logfilehandle else { return }\n", "")
    append = once(append, "            try? handle.write(contentsOf: data)",
                  "            data.withUnsafeBytes { raw in\n"
                  "                if let pointer = raw.baseAddress {\n"
                  "                    _ = eagleCandidateAppend(pointer, raw.count, 0)\n"
                  "                }\n"
                  "            }")
    append = once(append, "                try? handle.synchronize()",
                  "                _ = eagleCandidateSync()")
    append = once(append, "    nonisolated private func appendtofile(_ lines: [String]) {",
                  "    nonisolated private func appendtofile(_ lines: [String]) {\n"
                  "        guard candidateOwnsSink else {\n"
                  "            DispatchQueue.main.async { self.refreshFilePersistenceNotice() }\n"
                  "            return\n"
                  "        }\n"
                  "        defer { DispatchQueue.main.async { self.refreshFilePersistenceNotice() } }")
    source = replace_method(source, "    nonisolated private func appendtofile(_ lines: [String])", append)

    # Every file mutation in the projection now crosses the candidate sink.
    assert "try? logfilehandle?.write(contentsOf:" not in source
    assert "try? handle.write(contentsOf:" not in source
    assert "try? logfilehandle?.truncate(atOffset:" not in source
    return source


def projected_bridge() -> str:
    source = BRIDGE.read_text()
    # Keep the real bridge and getbmhash implementation, but locate the global
    # logger in this process's disposable fixture directory.
    source = once(source, "    let logger = Logger()\n",
                  "    let logger = Logger(disableLogDividersKey: \"test.diagnostic.single-sink\",\n"
                  "                        logDirectory: URL(fileURLWithPath: CommandLine.arguments[2],\n"
                  "                                          isDirectory: true))\n")
    return source


def projected_native() -> str:
    ds = baseline_source(DS)
    utils = baseline_source(UTILS)
    pe = declaration(ds, "static void pe_log(const char *fmt, ...) {")
    pe_write = declaration(ds, "static void pe_log_file_write(const char *message) {")
    pe_write = once(pe_write, "    int fd = pe_log_file_fd();\n    if (fd < 0) return;\n\n", "")
    pe_write = once(pe_write, "    write(fd, line, (size_t)len);\n    fsync(fd);",
                    "    (void)eagle_candidate_append(line, (size_t)len, 1);")
    utils_write = declaration(utils, "static void utils_log_file(const char *fmt, ...) {")
    head = utils_write.index("    char message[1024];")
    utils_write = utils_write[:utils_write.index("{") + 2] + utils_write[head:]
    utils_write = once(utils_write, "    write(fd, line, (size_t)len);\n    fsync(fd);",
                       "    (void)eagle_candidate_append(line, (size_t)len, 1);")
    assert "pe_log_file_write(buf);" in pe and "g_log_callback(buf)" in pe
    assert "EagleOpenNativeLogFile(path.fileSystemRepresentation)" in ds
    assert "EagleOpenNativeLogFile(path.fileSystemRepresentation)" in utils
    return f'''#import <Foundation/Foundation.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

extern int eagle_candidate_append(const void *, size_t, int);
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


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-single-sink-candidate-") as temp:
        root = Path(temp)
        logger = root / "ProjectedLogger.swift"
        bridge = root / "ProjectedBridge.swift"
        native = root / "ProjectedNative.m"
        logger.write_text(projected_logger())
        bridge.write_text(projected_bridge())
        native.write_text(projected_native())
        native_obj = root / "native.o"
        sink_obj = root / "sink.o"
        binary = root / "check"
        for source, obj, language in ((native, native_obj, "objective-c"),
                                      (SINK, sink_obj, "c")):
            subprocess.run(["xcrun", "clang", "-x", language, "-std=gnu11",
                            "-Wall", "-Wextra", "-Werror", "-c", str(source),
                            "-o", str(obj)], cwd=ROOT, check=True, timeout=60)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-warnings-as-errors", "-parse-as-library", str(FILES), str(logger),
            str(bridge), str(BOOT_HASH), str(PREFERENCES), str(FIXTURE), str(native_obj), str(sink_obj),
            "-framework", "Foundation",
            "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=90)
        for mode in ("pre-owner", "bridge", "normal", "replaced", "hardlink", "fault", "recovered", "recovered-clear",
                     "recovery-fault", "overflow", "second-owner", "pending-second-owner"):
            directory = root / mode
            directory.mkdir()
            result = subprocess.run([str(binary), mode, str(directory)], cwd=ROOT,
                                    capture_output=True, text=True, timeout=30)
            if result.returncode != 0:
                print(result.stdout, result.stderr)
                for file in directory.glob("*.log"):
                    print(file.name, repr(file.read_text()))
                raise AssertionError((mode, result.returncode))
            print(result.stdout, end="")

        crash_directory = root / "crash-pending"
        crash_directory.mkdir()
        crashed = subprocess.run([str(binary), "crash-pending", str(crash_directory)],
                                 cwd=ROOT, capture_output=True, text=True, timeout=30)
        assert crashed.returncode == 77, (crashed.returncode, crashed.stdout, crashed.stderr)
        victim = crash_directory / "victim.txt"
        assert victim.read_text() == "victim-content\n"
        (crash_directory / "eagle.log").unlink()
        after_crash = subprocess.run([str(binary), "crash-next-launch", str(crash_directory)],
                                     cwd=ROOT, capture_output=True, text=True, timeout=30)
        assert after_crash.returncode == 0, (after_crash.returncode,
                                            after_crash.stdout, after_crash.stderr)
        print(after_crash.stdout, end="")

        stress = root / "stress"
        subprocess.run([
            "xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
            "-fsanitize=address,undefined", str(SINK), str(STRESS), "-o", str(stress),
        ], cwd=ROOT, check=True, timeout=60)
        result = subprocess.run([str(stress), str(root / "stress.log")],
                                cwd=ROOT, capture_output=True, text=True, timeout=30)
        if result.returncode != 0:
            raise AssertionError(("stress", result.returncode, result.stdout,
                                  result.stderr))
        print(result.stdout, end="")

        ios_sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"],
            text=True, timeout=30,
        ).strip()
        for source, obj, language in ((native, root / "native-arm64e.o", "objective-c"),
                                      (SINK, root / "sink-arm64e.o", "c")):
            subprocess.run([
                "xcrun", "--sdk", "iphoneos", "clang", "-arch", "arm64e",
                "-miphoneos-version-min=16.0", "-x", language, "-std=gnu11",
                "-Wall", "-Wextra", "-Werror", "-c", str(source), "-o", str(obj),
            ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([
            "xcrun", "swiftc", "-target", "arm64e-apple-ios16.0", "-sdk", ios_sdk,
            "-swift-version", "5", "-default-isolation", "MainActor",
            "-warnings-as-errors", "-parse-as-library", "-typecheck",
            str(FILES), str(logger), str(bridge), str(BOOT_HASH), str(PREFERENCES), str(FIXTURE),
        ], cwd=ROOT, check=True, timeout=90)
        print("PASS: projected Swift and native sink typecheck/compile for iOS arm64e")


if __name__ == "__main__":
    main()
