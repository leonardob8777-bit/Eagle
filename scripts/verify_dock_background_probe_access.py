#!/usr/bin/env python3
"""Compile the actual Dock inspection facades with in-memory local fakes only.

No renderer, engine, transport, device or UI action is linked or invoked.
"""
from pathlib import Path
import argparse
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    cursor, depth = source.index("{", start) + 1, 1
    while depth:
        assert cursor < len(source), marker
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def verify(out: Path) -> None:
    source = ROOT / "EagleSources"
    protocol_path = source / "EagleCore/AuraStudio/EagleSpringBoardAuraAccess.swift"
    protocol = protocol_path.read_text()
    adapter = (source / "EagleAdapters/Access/EagleLaraPrepareEngine.swift").read_text()
    shim = (source / "LaraKRW/lk_shim.m").read_text()
    header = (source / "LaraKRW/lk_shim.h").read_text()
    method = declaration(adapter, "    func inspectDockBackground() -> Int32 {")
    island = declaration(adapter, "    func inspectIslandCutouts() -> Int32 {")
    assert method == island.replace("inspectIslandCutouts", "inspectDockBackground").replace(
        "inspect_island_cutouts", "inspect_dock_background"
    ), "Dock facade must preserve the existing explicit-inspection session pattern"
    assert "func inspectDockBackground() -> Int32\n" in protocol
    assert "func inspectDockBackground() -> Int32 { -100 }" in protocol
    assert "int  lk_sb_inspect_dock_background(void);" in header
    wrapper = declaration(shim, "int lk_sb_inspect_dock_background(void) {")
    prototype = re.search(
        r"^int\s+lk_eagle_probe_dock_background\(RemoteCall \*proc\);$", shim, re.MULTILINE
    )
    assert prototype and prototype.start() < shim.index(wrapper), "Probe declaration must be visible before the shim call"
    island_wrapper = declaration(shim, "int lk_sb_inspect_island_cutouts(void) {")
    assert wrapper == island_wrapper.replace("inspect_island_cutouts", "inspect_dock_background").replace(
        "probe_island_cutouts", "probe_dock_background"
    ), "C wrapper must only forward the diagnostic with the existing session guard"
    out.mkdir(parents=True, exist_ok=True)
    swift = SWIFT.replace("METHOD", method)
    (out / "AccessChecks.swift").write_text(swift)
    for name, flags in (("debug", ["-Onone"]), ("release", ["-O"])):
        binary = out / ("verify-access-" + name)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
            "-warnings-as-errors", "-parse-as-library", *flags,
            str(protocol_path), str(out / "AccessChecks.swift"), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=10)
    objc = OBJC.replace("PROTOTYPE", prototype.group()).replace("WRAPPER", wrapper)
    (out / "WrapperChecks.m").write_text(objc)
    (out / "ProbeFake.m").write_text(PROBE_FAKE)
    # A definition in another translation unit cannot hide a missing prototype
    # in the caller. Retain an expected-failure baseline for this exact omission.
    (out / "WrapperMissingDeclaration.m").write_text(objc.replace(prototype.group(), ""))
    common = ["xcrun", "clang", "-Wall", "-Wextra", "-Werror", "-fobjc-arc", "-framework", "Foundation"]
    missing = subprocess.run([
        *common, str(out / "WrapperMissingDeclaration.m"), str(out / "ProbeFake.m"),
        "-o", str(out / "missing-declaration"),
    ], capture_output=True, text=True, timeout=60)
    (out / "missing-declaration.log").write_text(missing.stdout + missing.stderr)
    assert missing.returncode != 0 and "undeclared function 'lk_eagle_probe_dock_background'" in missing.stderr
    print("PASS: missing-prototype baseline rejected by compiler with the definition in a separate unit")
    binary = out / "verify-wrapper"
    subprocess.run([
        *common, str(out / "WrapperChecks.m"), str(out / "ProbeFake.m"), "-o", str(binary),
    ], check=True, timeout=60)
    result = subprocess.run([str(binary)], check=True, capture_output=True, text=True, timeout=10)
    assert result.stdout.splitlines()[-1].startswith("PASS:"), result.stdout
    print(result.stdout.splitlines()[-1])


SWIFT = r'''
import Foundation
nonisolated(unsafe) var calls: [String] = []
nonisolated(unsafe) var available = true
nonisolated(unsafe) var openResult: Int32 = 0
nonisolated(unsafe) var probeResult: Int32 = 0
enum EagleLaraNativeOperation {
    static func withSession<T>(unavailable: T, _ body: () -> T) -> T {
        calls.append("lease")
        guard available else { return unavailable }
        return body()
    }
}
func lk_sb_open() -> Int32 { calls.append("open"); return openResult }
func lk_sb_close() { calls.append("close") }
func lk_sb_inspect_dock_background() -> Int32 {
    calls.append("inspect"); return probeResult
}
protocol MinimalAccess: EagleSpringBoardAuraAccess {}
extension MinimalAccess {
    func applySpringBoardAura(
        surface: Int32, x: Double, y: Double, shadowPercent: Int32,
        red: Int32, green: Int32, blue: Int32, mode: Int32, flags: UInt32
    ) -> Int32 { preconditionFailure("Apply must never be called by an inspection") }
}
struct Unsupported: MinimalAccess {}
struct Adapter: MinimalAccess { METHOD }
@main struct Checks {
    static func main() {
        let other: any EagleSpringBoardAuraAccess = Unsupported()
        let access: any EagleSpringBoardAuraAccess = Adapter()
        let box = EagleSpringBoardAuraAccessBox(access)
        precondition(calls.isEmpty, "Construction must not inspect or open a session")
        precondition(other.inspectDockBackground() == -100 && calls.isEmpty)
        for result: Int32 in [0, 1, -1, -2, -3, -4, -100, .min, .max] {
            calls = []; probeResult = result
            precondition(box.value.inspectDockBackground() == result)
            precondition(calls == ["lease", "open", "inspect", "close"])
        }
        for result: Int32 in [-1, -100, 1] {
            calls = []; openResult = result
            precondition(access.inspectDockBackground() == result)
            precondition(calls == ["lease", "open"])
        }
        calls = []; openResult = 0; available = false
        precondition(access.inspectDockBackground() == -100 && calls == ["lease"])
        calls = []; available = true; probeResult = 0
        precondition(access.inspectDockBackground() == 0)
        precondition(calls == ["lease", "open", "inspect", "close"])
        print("PASS: real protocol/default/adapter; explicit-only dispatch, unavailable/open failure, exact status forwarding and one close after each successful open")
    }
}
'''


OBJC = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <limits.h>
typedef NSObject RemoteCall;
RemoteCall *g_lk_sb_session;
int probeResult, calls;
PROTOTYPE
WRAPPER
int main(void) {
    @autoreleasepool {
        assert(calls == 0);
        assert(lk_sb_inspect_dock_background() == -100 && calls == 0);
        g_lk_sb_session = [RemoteCall new];
        int results[] = {0, 1, -1, -2, -3, -4, -100, INT_MIN, INT_MAX};
        for (unsigned long i = 0; i < sizeof(results)/sizeof(results[0]); i++) {
            probeResult = results[i];
            assert(lk_sb_inspect_dock_background() == results[i]);
            assert(calls == (int)i + 1);
        }
        g_lk_sb_session = nil;
        assert(lk_sb_inspect_dock_background() == -100 && calls == 9);
        puts("PASS: real C wrapper; absent session never probes, present session forwarded once and all statuses preserved");
    }
}
'''


PROBE_FAKE = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
typedef NSObject RemoteCall;
extern RemoteCall *g_lk_sb_session;
extern int probeResult, calls;
int lk_eagle_probe_dock_background(RemoteCall *session) {
    assert(session == g_lk_sb_session);
    calls++;
    return probeResult;
}
'''


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path)
    args = parser.parse_args()
    if args.output_dir:
        verify(args.output_dir.resolve())
    else:
        with tempfile.TemporaryDirectory(prefix="eagle-dock-inspection-access-") as temporary:
            verify(Path(temporary))
