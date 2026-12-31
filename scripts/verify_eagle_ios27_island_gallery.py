#!/usr/bin/env python3
"""Exercise static Island Gallery transactions with real UIKit and local transport.

The production transaction, image constructor, content installer and call-budget
helper are extracted unchanged. No Eagle access engine or SpringBoard runs.
"""
from pathlib import Path
import argparse
import plistlib
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/kexploit/pe/rc.m").read_text()


def function(marker):
    start = SOURCE.index(marker)
    while SOURCE.find(";", start, SOURCE.index("{", start)) >= 0:
        start = SOURCE.index(marker, start + len(marker))
    cursor, depth = SOURCE.index("{", start) + 1, 1
    while depth:
        assert cursor < len(SOURCE), marker
        depth += (SOURCE[cursor] == "{") - (SOURCE[cursor] == "}")
        cursor += 1
    return SOURCE[start:cursor]


def structure(name):
    end = SOURCE.index("} " + name + ";") + len("} " + name + ";")
    return SOURCE[SOURCE.rfind("typedef struct {", 0, end):end]


def fixture_code():
    limits = re.search(r"enum \{\s*kEagleRuntimeCacheCapacity[\s\S]*?\n\};", SOURCE).group()
    tags = "\n".join(re.search(r"static const NSInteger " + name + r" = [^;]+;", SOURCE).group()
                     for name in ("kEagleIslandAuraTag", "kEagleIslandAuraBloomTag",
                                  "kEagleIslandAuraStagingTag", "kEagleIslandAuraRollbackTag"))
    enum_start = SOURCE.index("enum {\n    EagleIslandAuraGlacier")
    enums = SOURCE[enum_start:SOURCE.index("};", enum_start) + 2]
    helpers = enums + "\n" + "\n".join(structure(name) for name in (
        "EagleRuntimeOperationScope", "EagleRuntimeCriticalScope", "EagleRemoteRetainScope", "EagleSignatureContents"))
    # These branches are intentionally outside this static-gallery fixture.
    helpers += r'''
static bool eagle_prepare_signature_contents(RemoteCall *p,EagleSignatureContents *v){(void)p;(void)v;require(NO,@"Static fixture must not prepare Signature");return false;}
static bool eagle_install_signature_poster(RemoteCall *p,uint64_t l,const EagleSignatureContents *v){(void)p;(void)l;(void)v;require(NO,@"Static fixture must not install Signature");return false;}
static bool eagle_start_verified_signature_contents(RemoteCall *p,uint64_t v,uint64_t l,const EagleSignatureContents *c){(void)p;(void)v;(void)l;(void)c;require(NO,@"Static fixture must not animate Signature");return false;}
'''
    for marker in (
        "static EagleRuntimeOperationScope eagle_runtime_operation_enter(",
        "static void eagle_runtime_operation_leave(",
        "static void eagle_cleanup_scope_begin(", "static void eagle_cleanup_scope_end(",
        "static void eagle_critical_scope_begin(", "static void eagle_critical_scope_end(",
        "static EagleRuntimeCriticalScope eagle_critical_scope_enter(",
        "static void eagle_critical_scope_leave(", "static void eagle_remote_retain_scope_leave(",
        "static void eagle_signature_contents_leave(", "static uint64_t eagle_build_remote_image_data(",
        "static uint64_t eagle_build_remote_image(",
        "static uint64_t eagle_dock_gallery_owned_string(",
        "static bool eagle_island_uses_photo_texture(", "static bool eagle_is_island_gallery_mode(",
        "static bool eagle_island_uses_gallery_sized_aura(", "static bool eagle_island_uses_rainbow_motion(",
        "static CGRect eagle_issue10_aura_frame(", "static CGRect eagle_island_fallback_frame(",
        "static uint64_t eagle_new_island_fallback_view(", "static bool eagle_prepare_island_fallback_view(",
        "static uint64_t eagle_island_background_color(", "static bool eagle_signature_base_setter_ready(",
        "static bool eagle_style_island_fallback_view(", "static bool eagle_install_island_static_texture(",
        "static bool eagle_install_photo_aura_texture(", "static CGRect eagle_aura_gallery_capsule_frame(",
        "static CGRect eagle_signature_compact_frame(", "static bool eagle_remote_objects_equal(",
        "static bool eagle_island_tag_is_absent(", "static bool eagle_rollback_island_fallback_candidate(",
        "static uint64_t eagle_aura_palette_values(", "static bool eagle_add_aura_palette(",
        "static bool eagle_verify_aura_rainbow(", "static void eagle_remove_aura_rainbow(",
        "static bool eagle_install_island_decoration(",
    ):
        helpers += "\n" + function(marker)
    fixture = (ROOT / "scripts/fixtures/EagleIslandGalleryLocal.m").read_text()
    header = ROOT / "EagleSources/EagleAdapters/AuraStudio/EagleAuraSignatureFrames.h"
    for marker, value in (
        ("__LIMITS__", limits), ("__TAGS__", tags),
        ("__RUNTIME_CACHE__", "\n".join((structure("EagleRuntimeCacheEntry"), structure("EagleRuntimeCache"),
            "static __thread EagleRuntimeCache gEagleRuntimeCache = {0};",
            function("static void eagle_runtime_cache_prepare(")))),
        ("__BUDGET__", function("static bool eagle_main_budget_take(")),
        ("__PRODUCTION__", '\n#import "' + str(header) + '"\n' + helpers),
    ):
        assert fixture.count(marker) == 1, marker
        fixture = fixture.replace(marker, value)
    assert "__MAIN__" not in fixture
    return fixture


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="eagle-ios27-island-gallery-") as directory:
        work = Path(directory)
        app = work / "IslandGalleryQA.app"
        app.mkdir()
        code = work / "Fixture.m"
        code.write_text(fixture_code())
        for image in (ROOT / "EagleSources/other/media.xcassets").glob("PhotoAura*.imageset/*.png"):
            shutil.copyfile(image, app / image.name)
        (app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "local.eagle.ios27-island-gallery",
            "CFBundleExecutable": "IslandGalleryQA", "CFBundleName": "IslandGalleryQA",
            "CFBundlePackageType": "APPL", "CFBundleVersion": "1", "CFBundleShortVersionString": "1",
            "MinimumOSVersion": "16.0", "UIDeviceFamily": [1], "UILaunchScreen": {},
        }))
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        subprocess.run([
            "xcrun", "clang", "-target", "arm64-apple-ios16.0-simulator", "-isysroot", sdk,
            "-fno-objc-arc", "-fblocks", str(code), "-framework", "UIKit", "-framework", "QuartzCore",
            "-framework", "Foundation", "-framework", "CoreGraphics", "-lobjc", "-o", str(app / "IslandGalleryQA"),
        ], check=True, timeout=60)
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)
        subprocess.run(["xcrun", "simctl", "install", args.simulator, str(app)], check=True, timeout=30)
        result = subprocess.run([
            "xcrun", "simctl", "launch", "--console", args.simulator, "local.eagle.ios27-island-gallery",
        ], text=True, capture_output=True, timeout=60)
        print(result.stdout.strip())
        if result.returncode or "PASS: full static Island Gallery" not in result.stdout:
            raise RuntimeError(result.stdout + "\n" + result.stderr)


if __name__ == "__main__":
    main()
