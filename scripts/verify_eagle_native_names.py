#!/usr/bin/env python3
"""Check native names and sandbox probes with exact source boundaries.

Only file probes and one routing helper are extracted. Token issuance,
kernel access, RemoteCall execution and actual bootstrap IPC are never linked.
"""
from pathlib import Path
from hashlib import sha256
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


REFERENCE = "8c5b54a"
REPLACEMENTS = {
    app_source_path("kexploit/pe/sbx.m"): (
        ('@"lara-sbx-probe"', '@"eagle-sbx-probe"', 1),
        ('"/private/var/mobile/Library/Preferences/lara-sbx-access.txt"',
         '"/private/var/mobile/Library/Preferences/eagle-sbx-access.txt"', 2),
        ('"lara-sbx-test\\n"', '"eagle-sbx-test\\n"', 1),
    ),
    app_source_path("kexploit/TaskRop/RemoteCall.m"): (
        ('"lara.rc-ios16.first-exception-poke"', '"eagle.rc-ios16.first-exception-poke"', 1),
        ("accept inactive candidate lara-style:", "accept inactive candidate eagle-style:", 1),
    ),
}

REVIEWED_SBX_PROBES = {
    "enum": "7640d04f062d9b1d93e23204cb3c27b209aa76a5333037228e5a2d6cb1999f18",
    "probe": "5bd887d8d957d3ddf1273168f896187cd33df640d0a3745a08d5125871ed8e66",
    "mobile": "6bd965947d398d44349a74b42a8947912d23e216c7310d10e5fad64de8cf96b1",
    "root": "3e7f2aedc641bd8eb8929a4f5720bf5b969d35c695721f1e132d7797364de0e7",
    "escape_prefix": "6b6cd87bdecdfce72902a0945c40206cda91cd11dc78e0a3447d33ab1daf22f5",
}
# These exact reviewed functions may differ from the historical name-only
# reference. The native scratch fixture below exercises their behavior too.

# RemoteCall has since gained bounded string reads, transport teardown guards,
# per-session iOS 16 restore state, non-iOS 16 setup quarantine, dummy-thread
# ownership, bounded initial acquisition on both iOS 16 and later systems,
# task-guard failure quarantine, checked guard writes, original-thread
# restoration, iOS 16 trap and scratch failure gates, native lease
# registration, rejection of invalid PAC signatures, release of rejected
# local page mappings after the cache fills, clean-session cache teardown,
# and complete release of the send right inserted in each local exception port.
# Keep the whole
# reviewed file frozen; the extracted behavior fixtures below and dedicated
# RemoteCall fixtures
# exercise the name routing, string bound and iOS 16 restore paths.
# Re-reviewed after rc_ios16_propagate_guard_ast_to_observed_cpu began returning
# its observed AST bit; the four injection and seven clear paths are unchanged.
REVIEWED_REMOTE_CALL_SHA256 = "5be3f363640f7bee98a703ce222c893b5a6538b9be9c7f2de47372973e64d8d2"
REVIEWED_REMOTE_CALL_QUARANTINE_SHA256 = "ef0fc4cff5a0e47919099bd8c9afa821426c795dc9634c867989efcf7049eb97"
IOS16_PAC_PREFLIGHT = """    // Match the later iOS route: reject a launch context that cannot sign
    // arm64e pointers before creating exception ports or touching EXC_GUARD.
    // A successful preflight does not guarantee later remote PAC operations.
    if (is_pac_supported() && !pacsignworks()) {
        self.lastError = @"iOS16 RemoteCall needs an arm64e/PAC-capable launch context.";
        return -1;
    }

"""
OLD_THREAD_LIST_RELEASE = "    self.threadList = [NSMutableArray new];\n    _trojanMem = 0;"
QUARANTINED_THREAD_LIST_RELEASE = """    // A quarantined exception port may still refer to one of these threads.
    // Keep their identities with the retained session as evidence; any later
    // recovery must revalidate them. Clean teardown can discard the list.
    if (!retainExceptionPorts) self.threadList = [NSMutableArray new];
    _trojanMem = 0;"""


def verify_sources(root):
    sources = {}
    for path, replacements in REPLACEMENTS.items():
        expected = subprocess.check_output(["git", "show", f"{REFERENCE}:{path}"], cwd=root, text=True)
        for old, new, count in replacements:
            assert expected.count(old) == count, f"Native name reference changed: {old}"
            expected = expected.replace(old, new)
        actual = (root / path).read_text()
        if path.endswith("/pe/sbx.m"):
            enum_start = actual.index("typedef enum {\n    SBX_PROBE_ERROR")
            enum_end = actual.index("} sbx_probe_result_t;", enum_start) + len("} sbx_probe_result_t;")
            escape_start = actual.index("static int sbx_escape_impl(uint64_t self_proc) {")
            escape_end = actual.index("    if (ios16_system()) {", escape_start)
            reviewed = {
                "enum": actual[enum_start:enum_end],
                "probe": declaration(actual, "static sbx_probe_result_t sbx_probe_file_access("),
                "mobile": declaration(actual, "static sbx_probe_result_t sbx_has_existing_mobile_access(void) {"),
                "root": declaration(actual, "static bool ios16_test_root_access(void) {"),
                "escape_prefix": actual[escape_start:escape_end],
            }
            for label, digest in REVIEWED_SBX_PROBES.items():
                assert sha256(reviewed[label].encode()).hexdigest() == digest, \
                    f"Sandbox access probe changed outside the reviewed exclusive-file fix: {label}"
            old_existing = declaration(expected, "static bool sbx_has_existing_mobile_access(void) {")
            old_root = declaration(expected, "static bool ios16_test_root_access(void) {")
            old_escape_start = expected.index("static int sbx_escape_impl(uint64_t self_proc) {")
            old_escape_end = expected.index("    if (ios16_system()) {", old_escape_start)
            old_escape_prefix = expected[old_escape_start:old_escape_end]
            expected = expected.replace(
                "/// TrollStore preserves Eagle's platform/no-sandbox entitlements.",
                reviewed["enum"] + "\n\n" + reviewed["probe"] + "\n\n" +
                "/// TrollStore preserves Eagle's platform/no-sandbox entitlements.", 1,
            )
            expected = expected.replace(old_existing, reviewed["mobile"], 1)
            expected = expected.replace(old_escape_prefix, reviewed["escape_prefix"], 1)
            old_final = "if (sbx_has_existing_mobile_access()) {"
            assert expected.count(old_final) == 1
            expected = expected.replace(old_final, "if (sbx_has_existing_mobile_access() == SBX_PROBE_VERIFIED) {", 1)
            expected = expected.replace(old_root, reviewed["root"], 1)
        if path.endswith("/TaskRop/RemoteCall.m"):
            marker = "- (NSString *)string {"
            original_getter = declaration(expected, marker)
            bounded_getter = declaration(actual, marker)
            assert all(piece in bounded_getter for piece in (
                "kMaxRemoteStringBytes", "strnlen", "len >= kMaxRemoteStringBytes",
                "if (![self.remoteCall remoteRead:", "free(buf);",
            )), "Remote string length/read gate changed"
            expected = expected.replace(original_getter, bounded_getter, 1)
            # The iOS 16 PAC preflight is an exact, early-only cut. Remove
            # only that reviewed addition before comparing the prior pinned
            # whole file, so other RemoteCall changes still fail this gate.
            assert actual.count(IOS16_PAC_PREFLIGHT) == 1
            ios16_initializer = declaration(
                actual,
                "- (int)initRemoteCallForProcessIOS16:(const char *)process useMigFilterBypass:(BOOL)useMigFilterBypass {",
            )
            assert ios16_initializer.index(IOS16_PAC_PREFLIGHT) < ios16_initializer.index(
                "mach_port_t firstExceptionPort = createexcport();"
            )
            without_preflight = actual.replace(IOS16_PAC_PREFLIGHT, "", 1)
            assert sha256(without_preflight.encode()).hexdigest() == REVIEWED_REMOTE_CALL_QUARANTINE_SHA256, \
                f"RemoteCall changed beyond reviewed iOS16 PAC preflight: {path}"
            assert without_preflight.count(QUARANTINED_THREAD_LIST_RELEASE) == 1
            previous = without_preflight.replace(
                QUARANTINED_THREAD_LIST_RELEASE, OLD_THREAD_LIST_RELEASE, 1
            )
            assert sha256(previous.encode()).hexdigest() == REVIEWED_REMOTE_CALL_SHA256, \
                f"RemoteCall changed beyond the reviewed thread-list retention: {path}"
            teardown = declaration(actual, "- (int)destroyRemoteCall {")
            assert teardown.index("BOOL retainExceptionPorts =") < teardown.index(
                QUARANTINED_THREAD_LIST_RELEASE
            ) < teardown.index("_destroyResult = retainExceptionPorts ? -1 : 0;")
        else:
            assert actual == expected, f"Native logic changed beyond the counted names: {path}"
        sources[path] = actual

    # The synthetic lookup response is only logged and its returned port released;
    # it is not used as a control service. No registration/check-in partner exists.
    service = '"eagle.rc-ios16.first-exception-poke"'
    holders = [path for path in (root / app_source_path("kexploit")).rglob("*")
               if path.is_file() and path.suffix in (".m", ".mm", ".h") and service in path.read_text()]
    assert holders == [root / app_source_path("kexploit/TaskRop/RemoteCall.m")], \
        "Synthetic lookup name gained another native consumer or registration"
    remote = sources[app_source_path("kexploit/TaskRop/RemoteCall.m")]
    assert remote.count(service) == 1
    return sources


def main():
    root = Path(__file__).resolve().parents[1]
    sources = verify_sources(root)
    sbx = sources[app_source_path("kexploit/pe/sbx.m")]
    remote = sources[app_source_path("kexploit/TaskRop/RemoteCall.m")]
    escape_start = sbx.index("static int sbx_escape_impl(uint64_t self_proc) {")
    escape_end = sbx.index("    if (ios16_system()) {", escape_start)
    probe_gate = sbx[escape_start:escape_end].replace(
        "sbx_escape_impl", "fixture_sbx_escape_prefix", 1
    ) + "    (void)self_proc;\n    return 7;\n}"
    helpers = "\n\n".join((
        sbx[sbx.index("typedef enum {\n    SBX_PROBE_ERROR"):sbx.index("} sbx_probe_result_t;") + len("} sbx_probe_result_t;")],
        declaration(sbx, "static sbx_probe_result_t sbx_probe_file_access("),
        declaration(sbx, "static sbx_probe_result_t sbx_has_existing_mobile_access(void) {"),
        probe_gate,
        declaration(sbx, "static int64_t ios16_seed_probe(void) {"),
        declaration(sbx, "static bool ios16_test_root_access(void) {"),
        declaration(remote, "static void rc_ios16_poke_first_exception_target("),
    ))
    assert all(name not in helpers for name in (
        "ds_kread", "ds_kwrite", "ios16_issue_token", "sandbox_extension_consume", "ds_run",
    )), "Fixture extracted an access primitive"
    fixture = (root / "scripts/verify_eagle_native_names.m").read_text()
    assert fixture.count("/* ACTUAL_HELPERS */") == 1
    with tempfile.TemporaryDirectory(prefix="eagle-native-name-fixture-") as directory:
        work = Path(directory)
        source = work / "ProbeHelpers.m"
        source.write_text(fixture.replace("/* ACTUAL_HELPERS */", helpers))
        executable = work / "verify"
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
            str(source), "-framework", "Foundation", "-o", str(executable),
        ], check=True, timeout=60)
        scratch = work / "files"
        scratch.mkdir()
        subprocess.run([str(executable), str(scratch)], check=True, timeout=30)
    print("PASS: exact native source boundary; exclusive file probes and simulated IPC routing; no engine or device")


if __name__ == "__main__":
    main()
