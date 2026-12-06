#!/usr/bin/env python3
"""Check operational names with exact source boundaries and scratch-only probes.

Only two file helpers and one routing helper are extracted. Token issuance,
kernel access, RemoteCall execution and actual bootstrap IPC are never linked.
"""
from pathlib import Path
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


def verify_sources(root):
    sources = {}
    for path, replacements in REPLACEMENTS.items():
        expected = subprocess.check_output(["git", "show", f"{REFERENCE}:{path}"], cwd=root, text=True)
        for old, new, count in replacements:
            assert expected.count(old) == count, f"Native name reference changed: {old}"
            expected = expected.replace(old, new)
        actual = (root / path).read_text()
        if path.endswith("/TaskRop/RemoteCall.m"):
            marker = "- (NSString *)string {"
            original_getter = declaration(expected, marker)
            bounded_getter = declaration(actual, marker)
            assert all(piece in bounded_getter for piece in (
                "kMaxRemoteStringBytes", "strnlen", "len >= kMaxRemoteStringBytes",
                "if (![self.remoteCall remoteRead:", "free(buf);",
            )), "Remote string length/read gate changed"
            expected = expected.replace(original_getter, bounded_getter, 1)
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
    helpers = "\n\n".join((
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
    print("PASS: exact native source name-only boundary; isolated file probes and simulated IPC routing; no engine or device")


if __name__ == "__main__":
    main()
