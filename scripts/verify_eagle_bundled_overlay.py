#!/usr/bin/env python3
"""Verify the bundled overlay image without executing a remote process or engine."""
from pathlib import Path
import json
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def once(source, old, new):
    assert source.count(old) == 1, "Overlay source boundary changed: " + old[:90]
    return source.replace(old, new, 1)


def main():
    root = Path(__file__).resolve().parents[1]
    path = app_source_path("kexploit/pe/rc.m")
    before = subprocess.check_output(["git", "show", f"8c5b54a:{path}"], cwd=root, text=True)
    actual = (root / path).read_text()
    marker = "uint64_t enable_freaky_dog_overlay(RemoteCall *proc) {"
    old = declaration(before, marker)
    expected = old
    for name in ("NSURL", "NSData", "UIImage"):
        expected = once(expected, f'    uint64_t cls{name} = remote_getClass(proc, "{name}");\n', "")
    expected = once(expected, "!clsUIApplication || !clsNSURL || !clsNSData || !clsUIImage || !clsUIImageView", "!clsUIApplication || !clsUIImageView")
    for declaration_line in (
        '    uint64_t selURLWithString = remote_sel(proc, "URLWithString:");\n',
        '    uint64_t selDataWithContentsOfURL = remote_sel(proc, "dataWithContentsOfURL:");\n',
        '    uint64_t selImageWithData = remote_sel(proc, "imageWithData:");\n',
    ):
        expected = once(expected, declaration_line, "")
    start = expected.index('    uint64_t urlString = remote_NSString(proc, "https://roooot.dev/lara/assets/freakyahhdog.png");')
    end = expected.index("    if (!image) {", start)
    expected = expected[:start] + '''    UIImage *source = [UIImage imageNamed:@"EagleBrandMark"];
    NSData *bytes = source ? UIImagePNGRepresentation(source) : nil;
    uint64_t image = eagle_build_remote_image(proc, bytes, "eagle-overlay");
''' + expected[end:]
    expected = once(expected, 'printf("(rc) freaky: UIImage creation failed\\n")', 'printf("(rc) freaky: bundled Eagle image creation failed\\n")')
    expected = once(expected, "    if (!imageView) {\n        printf(\"(rc) freaky: UIImageView alloc failed", "    if (!imageView) {\n        remote_msg(proc, image, remote_sel(proc, \"release\"), 0, 0, 0, 0);\n        printf(\"(rc) freaky: UIImageView alloc failed")
    init_line = "    imageView = remote_msg(proc, imageView, selInitWithImage, image, 0, 0, 0);"
    expected = once(expected, init_line, init_line + '\n    remote_msg(proc, image, remote_sel(proc, "release"), 0, 0, 0, 0);')
    current = declaration(actual, marker)
    assert current == expected, "Overlay changed outside bundled-image acquisition and retained-image release"
    # Later reviewed session-safety changes touched other functions in rc.m.
    # Keep the overlay projection above and freeze the complete native file at
    # the latest reviewed native commit rather than demanding the 8c5b54a cut.
    reviewed = subprocess.check_output(["git", "show", f"afeb2b87:{path}"], cwd=root, text=True)
    assert actual == reviewed, "Native file changed since the reviewed session-safety commit"
    helper_marker = "static uint64_t eagle_build_remote_image("
    assert declaration(actual, helper_marker) == declaration(before, helper_marker), "Existing image-transfer primitive changed"
    view = (root / app_source_path("views/tweaks/RemoteView.swift")).read_text()
    assert "/*\n                Button {\n                    togglefreakydog()" in view, "Dormant overlay UI was enabled"

    assets = root / app_source_path("other/media.xcassets/EagleBrandMark.imageset")
    catalog = json.loads((assets / "Contents.json").read_text())
    image_paths = [assets / image["filename"] for image in catalog["images"] if "filename" in image]
    assert len(image_paths) == 2
    for image in image_paths:
        assert image.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"), image

    with tempfile.TemporaryDirectory(prefix="eagle-bundled-overlay-") as folder:
        work = Path(folder)
        harness = (root / "scripts/verify_eagle_bundled_overlay.m").read_text()
        assert harness.count("/* ACTUAL_OVERLAY_FUNCTION */") == 1
        source = work / "Overlay.m"
        source.write_text(harness.replace("/* ACTUAL_OVERLAY_FUNCTION */", current, 1))
        binary = work / "verify"
        subprocess.run(["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror", str(source),
                        "-framework", "Foundation", "-framework", "ImageIO", "-framework", "CoreGraphics",
                        "-o", str(binary)], check=True, timeout=60)
        subprocess.run([str(binary), *map(str, image_paths)], check=True, timeout=30)
    print("PASS: native file/helper parity, bundled PNGs and dormant UI preserved; no access engine or remote process executed")


if __name__ == "__main__":
    main()
