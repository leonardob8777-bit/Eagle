#!/usr/bin/env python3
"""Guard the upstream exact-target rejection used by generic iOS 27 reports."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
krw = root / app_source_path("Terminus/sources/krw")
context_source = (krw / "krw.m").read_text()
api_source = (krw / "krw_api.m").read_text()
profile_source = (krw / "target_profile.m").read_text()

initialize = context_source[context_source.index("- (BOOL)initializeWithError:(NSError **)error {"):]
lookup = initialize.index("_profile = KRWTargetProfileFind(machine, build);")
rejection = initialize.index('if (!_profile) {', lookup)
rejection_return = initialize.index('code:11 error:error];', rejection)
templates = initialize.index("[self loadTemplates:error]", rejection_return)
kaslr = initialize.index("kslide_resolve(", templates)
transport = initialize.index("[_transport startWithError:", kaslr)
assert lookup < rejection < rejection_return < templates < kaslr < transport

native_init = api_source[api_source.index("int krw_init(krw_log_block_t logger) {"):]
assert native_init.index("initializeWithError:&error") < native_init.index("RunProofLocked()")
assert native_init.index("initializeWithError:&error") < native_init.index(
    "openStableSocketCarrierWithError:&carrierError"
)
assert "[machine isEqualToString:@(profile->machine)]" in profile_source
assert "[build isEqualToString:@(profile->build)]" in profile_source
assert "return NULL;" in profile_source[profile_source.index("KRWTargetProfileFind("):]

with tempfile.TemporaryDirectory(prefix="terminus-unprofiled-gate-") as directory:
    fixture = Path(directory) / "fixture.m"
    binary = Path(directory) / "verify"
    fixture.write_text('''#import <Foundation/Foundation.h>
#import "target_profile.h"
#include <assert.h>
int main(void) { @autoreleasepool {
    assert(KRWTargetProfileFind(@"iPhone17,1", @"24B115") == NULL);
    assert(KRWTargetProfileFind(@"iPhone19,4", @"24C5037i") == NULL);
    assert(KRWTargetProfileFind(@"iPhone16,2", @"24B156") == NULL);
    assert(KRWTargetProfileFind(@"iPhone16,2", @"24A446") != NULL);
    assert(KRWTargetProfileFind(@"iPhone12,8", @"24B156") != NULL);
    return 0;
}}
''')
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-I", str(krw), str(fixture),
        str(krw / "target_profile.m"), "-framework", "Foundation", "-o", str(binary)
    ], check=True, timeout=45)
    subprocess.run([str(binary)], check=True, timeout=15)

print("PASS: unknown model/build is rejected before templates, KASLR and transport")
