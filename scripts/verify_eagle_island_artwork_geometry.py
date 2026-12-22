#!/usr/bin/env python3
"""Check shared Gallery/Aura presentation sizes without loading the app or its engine."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_aura_result_feedback import (
    PREVIEW_BASELINE, VIEW, project_gallery_matched_preview,
)
from verify_eagle_dock_apply_flow import declaration, replace_once


ROOT = Path(__file__).resolve().parents[1]
GEOMETRY = ROOT / app_source_path("EagleCore/IslandGallery/EagleIslandArtworkGeometry.swift")
GALLERY = app_source_path("views/new/IslandGalleryPresentation.swift")


def previous(path):
    return subprocess.check_output(
        ["git", "show", f"{PREVIEW_BASELINE}:{path}"], cwd=ROOT, text=True
    )


def main():
    current = (ROOT / VIEW).read_text()
    baseline = previous(VIEW)
    assert project_gallery_matched_preview(current, baseline) == baseline, \
        "Aura changed outside its reviewed presentation card"

    gallery = declaration((ROOT / GALLERY).read_text(), "private struct IslandGalleryStage:")
    expected = declaration(previous(GALLERY), "private struct IslandGalleryStage:")
    expected = replace_once(
        expected,
        "let islandWidth = min(max(proxy.size.width - 145, 126), 210)",
        "let islandWidth = EagleIslandArtworkGeometry.stageSize(availableWidth: proxy.size.width).width",
    )
    expected = replace_once(expected, ".scaleEffect(1.40)", ".scaleEffect(EagleIslandArtworkGeometry.artworkScale)")
    assert gallery == expected, "Gallery rendering changed beyond the shared size/scale source"

    rejected = 0
    for old, new in (
        ("minimumInterval: 1.0 / 60.0", "minimumInterval: 1.0 / 30.0"),
        ("lineWidth: EagleIslandArtworkGeometry.auraPreviewStrokeWidth", "lineWidth: 4"),
        (".frame(width: islandPreviewSize.width, height: islandPreviewSize.height)",
         ".frame(width: 190, height: 55)"),
        ("EagleIslandArtworkGeometry.artworkScale", "1.0"),
    ):
        changed = replace_once(current, old, new)
        try:
            project_gallery_matched_preview(changed, baseline)
        except AssertionError:
            rejected += 1
        else:
            raise AssertionError("Unreviewed Aura preview accepted: " + old)

    fixture = r'''
import Foundation
import CoreGraphics

@main struct Check {
    static func close(_ lhs: CGFloat, _ rhs: CGFloat) {
        precondition(abs(lhs - rhs) < 0.0000001, "Geometry mismatch: \(lhs) / \(rhs)")
    }

    static func main() async {
        let goldens: [(CGFloat, CGFloat)] = [
            (260, 126), (320, 175), (353, 208), (393, 210), (430, 210),
        ]
        for (width, expectedStageWidth) in goldens {
            let stage = EagleIslandArtworkGeometry.stageSize(availableWidth: width)
            let artwork = EagleIslandArtworkGeometry.auraArtworkStageSize(availableWidth: width)
            let outline = EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: width)
            close(stage.width, expectedStageWidth)
            close(stage.height, 68)
            close(artwork.width, 210)
            close(artwork.height, 68)
            close(outline.width, 225.4)
            close(outline.height, 70.07)
        }
        // The preview GeometryReader is narrower than the screen because of
        // the card's padding. These three phones must not regress below the
        // previous visible 190 x 55 outline when that padding is accounted for.
        for screenWidth: CGFloat in [320, 393, 430] {
            let outline = EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: screenWidth - 44)
            precondition(outline.width > 190 && outline.height > 55)
            close(outline.width, 225.4)
            close(outline.height, 70.07)
        }
        for (availableWidth, expectedWidth): (CGFloat, CGFloat) in [(200, 168), (160, 128), (0, 126)] {
            let outline = EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: availableWidth)
            close(outline.width, expectedWidth)
            close(outline.width / outline.height, 920.0 / 286.0)
            if availableWidth >= 158 { close(outline.width + 32, availableWidth) }
        }
        let finiteWidths = stride(from: -100, through: 1500, by: 1).map { CGFloat($0) }
        for width in finiteWidths {
            let before = min(max(width - 145, 126), 210)
            let after = EagleIslandArtworkGeometry.stageSize(availableWidth: width)
            close(before, after.width)
            close(after.height, 68)
            let artwork = EagleIslandArtworkGeometry.auraArtworkStageSize(availableWidth: width)
            precondition(artwork.width.isFinite && artwork.height.isFinite)
            close(artwork.width / artwork.height, 210.0 / 68.0)
            let outline = EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: width)
            precondition(outline.width.isFinite && outline.height.isFinite)
            precondition((125.999999...226).contains(outline.width) && (39...71).contains(outline.height))
            close(outline.width / outline.height, 920.0 / 286.0)
        }
        for invalid in [CGFloat.nan, .infinity, -.infinity] {
            let stage = EagleIslandArtworkGeometry.stageSize(availableWidth: invalid)
            let outline = EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: invalid)
            close(stage.width, 126)
            close(stage.height, 68)
            close(outline.width, 225.4)
            close(outline.height, 70.07)
        }
        let original = finiteWidths.map { EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: $0) }
        let detached = await Task.detached {
            finiteWidths.map { EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: $0) }
        }.value
        precondition(original == detached)
        close(EagleIslandArtworkGeometry.artworkScale, 1.40)
        close(EagleIslandArtworkGeometry.auraPreviewStrokeWidth, 8)
        close(EagleIslandArtworkGeometry.auraPreviewHaloWidth, 16)
        close(EagleIslandArtworkGeometry.auraPreviewBlurRadius, 12)
        print("PASS: 1,601 unchanged Gallery widths, five Aura contour goldens, three padded-phone sizes, narrow/nonfinite inputs and detached geometry")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-island-artwork-geometry-") as directory:
        code = Path(directory) / "Fixture.swift"
        code.write_text(fixture)
        for mode in ("-Onone", "-O"):
            binary = Path(directory) / mode
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                "-warnings-as-errors", "-parse-as-library", mode, str(GEOMETRY), str(code),
                "-o", str(binary),
            ], check=True, timeout=60)
            subprocess.run([str(binary)], check=True, timeout=30)
    print(f"PASS: reviewed Aura preview and exact Gallery consumer projection; {rejected} rejected visual mutations; no native operations")


if __name__ == "__main__":
    main()
