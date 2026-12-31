#!/usr/bin/env python3
"""Verify actual native-background facades with inert Swift/C fake boundaries.

No canonical renderer, engine body, UI action, device or system file is used.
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
    src = ROOT / "EagleSources"
    protocol = src / "EagleCore/AuraStudio/EagleSpringBoardAuraAccess.swift"
    core = protocol.read_text()
    adapter = (src / "EagleAdapters/Access/EagleLaraPrepareEngine.swift").read_text()
    shim = (src / "LaraKRW/lk_shim.m").read_text()
    header = (src / "LaraKRW/lk_shim.h").read_text()
    methods = "\n".join(declaration(adapter, marker) for marker in (
        "    func setDockBackgroundHidden(", "    func setIslandBackgroundHidden(",
        "    private func setNativeBackgroundHidden(",
    ))
    helper = declaration(adapter, "    private func setNativeBackgroundHidden(")
    guard = "guard surface == 0 || surface == 1 else { return -101 }"
    assert helper.index(guard) < helper.index("EagleLaraNativeOperation.withSession(") < helper.index("lk_sb_open()")
    assert "guard opened == 0 else { return opened }" in helper
    assert "defer { lk_sb_close() }" in helper
    assert "return lk_sb_set_native_background_hidden(surface, hidden ? 1 : 0)" in helper
    for name in ("Dock", "Island"):
        assert f"func set{name}BackgroundHidden(_ hidden: Bool) -> Int32\n" in core
        assert f"func set{name}BackgroundHidden(_ hidden: Bool) -> Int32 {{ -100 }}" in core
    assert "int  lk_sb_set_native_background_hidden(int surface, int hidden);" in header
    wrapper = declaration(shim, "int lk_sb_set_native_background_hidden(int surface, int hidden) {")
    assert wrapper.index("return -101") < wrapper.index("!g_lk_sb_session") < wrapper.index("lk_eagle_set_native_background_hidden(")
    prototype = re.search(
        r"^int\s+lk_eagle_set_native_background_hidden\(RemoteCall \*proc, int surface, bool hidden\);$",
        shim, re.MULTILINE,
    )
    assert prototype and prototype.start() < shim.index(wrapper), "Visible typed declaration required before caller"
    out.mkdir(parents=True, exist_ok=True)
    (out / "FacadeChecks.swift").write_text(SWIFT.replace("METHODS", methods))
    for name, flags in (("debug", ["-Onone"]), ("release", ["-O"])):
        binary = out / ("verify-" + name)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
            "-warnings-as-errors", "-parse-as-library", *flags,
            str(protocol), str(out / "FacadeChecks.swift"), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=10)
    caller = CALLER.replace("PROTOTYPE", prototype.group()).replace("WRAPPER", wrapper)
    (out / "CallerChecks.m").write_text(caller)
    (out / "NativeFake.m").write_text(NATIVE_FAKE)
    (out / "CallerMissingPrototype.m").write_text(caller.replace(prototype.group(), ""))
    compiler = ["xcrun", "clang", "-Wall", "-Wextra", "-Werror", "-fobjc-arc", "-framework", "Foundation"]
    missing = subprocess.run([
        *compiler, str(out / "CallerMissingPrototype.m"), str(out / "NativeFake.m"),
        "-o", str(out / "missing"),
    ], capture_output=True, text=True, timeout=60)
    (out / "missing-prototype.log").write_text(missing.stdout + missing.stderr)
    assert missing.returncode != 0 and "undeclared function 'lk_eagle_set_native_background_hidden'" in missing.stderr
    print("PASS: missing visible prototype fails despite fake definition in another unit")
    binary = out / "verify-caller"
    subprocess.run([
        *compiler, str(out / "CallerChecks.m"), str(out / "NativeFake.m"), "-o", str(binary),
    ], check=True, timeout=60)
    result = subprocess.run([str(binary)], check=True, capture_output=True, text=True, timeout=10)
    assert result.stdout.splitlines()[-1].startswith("PASS:"), result.stdout
    print(result.stdout.splitlines()[-1])


SWIFT = r'''
import Foundation
nonisolated(unsafe) var calls: [String] = []
nonisolated(unsafe) var available = true
nonisolated(unsafe) var openResult: Int32 = 0
nonisolated(unsafe) var nativeResult: Int32 = 0
enum EagleLaraNativeOperation {
    static func withSession<T>(unavailable: T, _ body: () -> T) -> T {
        calls.append("lease"); guard available else { return unavailable }; return body()
    }
}
func lk_sb_open() -> Int32 { calls.append("open"); return openResult }
func lk_sb_close() { calls.append("close") }
func lk_sb_set_native_background_hidden(_ surface: Int32, _ hidden: Int32) -> Int32 {
    precondition((surface == 0 || surface == 1) && (hidden == 0 || hidden == 1))
    calls.append("native:\(surface):\(hidden)"); return nativeResult
}
protocol MinimalAccess: EagleSpringBoardAuraAccess {}
extension MinimalAccess {
    func applySpringBoardAura(
        surface: Int32, x: Double, y: Double, shadowPercent: Int32,
        red: Int32, green: Int32, blue: Int32, mode: Int32, flags: UInt32
    ) -> Int32 { preconditionFailure("Background facades must not call Aura Apply") }
}
struct Unsupported: MinimalAccess {}
struct Adapter: MinimalAccess {
    METHODS
    // Test-only access to the actual private surface guard.
    func checkSurface(_ surface: Int32) -> Int32 {
        setNativeBackgroundHidden(surface: surface, hidden: true)
    }
}
@main struct Checks {
    static func main() {
        let adapter = Adapter()
        let access: any EagleSpringBoardAuraAccess = adapter
        let other: any EagleSpringBoardAuraAccess = Unsupported()
        let box = EagleSpringBoardAuraAccessBox(access)
        precondition(calls.isEmpty)
        for hidden in [false, true] {
            precondition(other.setDockBackgroundHidden(hidden) == -100)
            precondition(other.setIslandBackgroundHidden(hidden) == -100)
        }
        precondition(calls.isEmpty)
        for invalid: Int32 in [-1, 2, .min, .max] {
            precondition(adapter.checkSurface(invalid) == -101 && calls.isEmpty)
        }
        for surface: Int32 in [0, 1] {
            for hidden in [false, true] {
                for result: Int32 in [0, -1, -2, -3, -100, -101, 1, 32, .min, .max] {
                    calls = []; nativeResult = result
                    let value = surface == 0 ? box.value.setIslandBackgroundHidden(hidden) : box.value.setDockBackgroundHidden(hidden)
                    precondition(value == result)
                    precondition(calls == ["lease", "open", "native:\(surface):\(hidden ? 1 : 0)", "close"])
                    // A nonzero status never becomes the success value0.
                    precondition((value == 0) == (result == 0))
                }
            }
        }
        for surface: Int32 in [0, 1] {
            for failure: Int32 in [-100, -3, 1] {
                calls = []; openResult = failure
                let result = surface == 0 ? access.setIslandBackgroundHidden(true) : access.setDockBackgroundHidden(false)
                precondition(result == failure && calls == ["lease", "open"])
            }
        }
        calls = []; openResult = 0; available = false
        precondition(access.setDockBackgroundHidden(true) == -100 && calls == ["lease"])
        calls = []; precondition(access.setIslandBackgroundHidden(false) == -100 && calls == ["lease"])
        calls = []; available = true; nativeResult = 0
        precondition(access.setIslandBackgroundHidden(false) == 0 && calls == ["lease", "open", "native:0:0", "close"])
        print("PASS: actual Swift protocol/defaults and facades; fixed0Island/1Dock, Bool0/1, pre-open surface guard, exact status forwarding and balanced open/close")
    }
}
'''


CALLER = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <limits.h>
typedef NSObject RemoteCall;
RemoteCall *g_lk_sb_session;
int nativeResult, nativeCalls, receivedSurface;
bool receivedHidden;
PROTOTYPE
WRAPPER
static void invalidArguments(void) {
    const int invalid[] = {-1, 2, INT_MIN, INT_MAX};
    int before = nativeCalls;
    for (unsigned long i = 0; i < sizeof(invalid)/sizeof(invalid[0]); i++) {
        assert(lk_sb_set_native_background_hidden(invalid[i], 0) == -101);
        assert(lk_sb_set_native_background_hidden(0, invalid[i]) == -101);
    }
    assert(nativeCalls == before);
}
int main(void) {
    @autoreleasepool {
        assert(nativeCalls == 0); invalidArguments();
        for (int surface=0; surface<=1; surface++)
            for (int hidden=0; hidden<=1; hidden++)
                assert(lk_sb_set_native_background_hidden(surface, hidden) == -100 && nativeCalls == 0);
        g_lk_sb_session = [RemoteCall new]; invalidArguments();
        const int statuses[] = {0, -1, -2, -100, -101, 1, 32, INT_MIN, INT_MAX};
        for (int surface=0; surface<=1; surface++) {
            for (int hidden=0; hidden<=1; hidden++) {
                for (unsigned long i=0; i<sizeof(statuses)/sizeof(statuses[0]); i++) {
                    int before = nativeCalls; nativeResult = statuses[i];
                    int value = lk_sb_set_native_background_hidden(surface, hidden);
                    assert(value == statuses[i] && nativeCalls == before + 1);
                    assert(receivedSurface == surface && receivedHidden == (hidden != 0));
                    assert((value == 0) == (statuses[i] == 0));
                }
            }
        }
        g_lk_sb_session = nil;
        int before = nativeCalls;
        assert(lk_sb_set_native_background_hidden(1, 0) == -100 && nativeCalls == before);
        puts("PASS: actual C declaration/caller linked separately; argument/session guards, exact surfaces/Bool and unchanged status with one native call");
    }
}
'''


NATIVE_FAKE = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
typedef NSObject RemoteCall;
extern RemoteCall *g_lk_sb_session;
extern int nativeResult, nativeCalls, receivedSurface;
extern bool receivedHidden;
int lk_eagle_set_native_background_hidden(RemoteCall *proc, int surface, bool hidden) {
    assert(proc == g_lk_sb_session);
    nativeCalls++; receivedSurface = surface; receivedHidden = hidden;
    return nativeResult;
}
'''


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path)
    args = parser.parse_args()
    if args.output_dir:
        verify(args.output_dir.resolve())
    else:
        with tempfile.TemporaryDirectory(prefix="eagle-native-background-facades-") as directory:
            verify(Path(directory))
