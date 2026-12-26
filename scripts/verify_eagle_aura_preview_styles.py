#!/usr/bin/env python3
"""Verify unchanged Aura SwiftUI styles and callback order; recording types are not a pixel renderer."""
from pathlib import Path
from hashlib import sha256
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_dock_apply_flow import declaration, replace_once, compact
from verify_eagle_aura_result_feedback import public_file, read_aura_view

CORE = app_source_path("EagleAdapters/AuraStudio/EagleAuraStudioPreviewStyles.swift")
MARKERS = ["private func previewRingStyle(for target:","private func islandPreviewFillStyle(for mode:","private func islandRingStyle(for mode:","private func islandFillStyle(for mode:"]
BRIDGES = ["private func previewRingStyle(for target: AuraStudioTarget) -> AnyShapeStyle {\n        previewStyles.previewRingStyle(for: target)\n    }","private func islandPreviewFillStyle(for mode: AuraStudioMode) -> AnyShapeStyle {\n        previewStyles.islandPreviewFillStyle(for: mode)\n    }","private func islandRingStyle(for mode: AuraStudioMode, angle: Double) -> AnyShapeStyle {\n        previewStyles.islandRingStyle(for: mode, angle: angle)\n    }","private func islandFillStyle(for mode: AuraStudioMode, angle: Double) -> AnyShapeStyle {\n        previewStyles.islandFillStyle(for: mode, angle: angle)\n    }"]
CONTROLLER = "private var previewStyles: EagleAuraStudioPreviewStyles {\n        EagleAuraStudioPreviewStyles(\n            mode: { mode(for: $0) },\n            color: { color(for: $0) },\n            tintFillColor: { previewTintFillColor }\n        )\n    }"
PREFIX = "import SwiftUI\nimport UIKit\n\n/// Existing SwiftUI shape styles; draft mode/color reads remain supplied by the screen.\n@MainActor\nstruct EagleAuraStudioPreviewStyles {\n    let mode: (EagleAuraStudioTarget) -> EagleAuraStudioMode\n    let color: (EagleAuraStudioTarget) -> Color\n    let tintFillColor: () -> Color\n\n    "

def originals():
    source = public_file()
    return [declaration(source, marker) for marker in MARKERS]


def signature_originals():
    """Explicit expected style changes; Rainbow remains byte-identical."""
    ring, fill, island, animated = originals()
    ring = replace_once(ring, "        if mode == .rainbow {", '        if mode == .eagle {\n            return AnyShapeStyle(Color.white)\n        }\n        if mode == .rainbow {')
    ring = replace_once(ring, "        if mode == .rainbow {", '        if mode == .solidRainbow {\n            return AnyShapeStyle(dockPaletteColor(phase: 0))\n        }\n        if mode == .rainbow {')
    fill = replace_once(fill, "        case .tint:", '        case .glow:\n            return AnyShapeStyle(color(for: .island))\n        case .eagle:\n            return AnyShapeStyle(Color.white)\n        case .tint:')
    fill = replace_once(fill, "case .glow, .pulse,", "case .pulse, .solidGlow, .solidRainbow,")
    island = replace_once(island, "        case .rainbow:", "        case .eagle:\n            return AnyShapeStyle(Color.white)\n        case .rainbow:")
    island = replace_once(island, "        case .glow, .pulse, .tint:", '        case .solidGlow, .solidRainbow:\n            return AnyShapeStyle(Color.black)\n        case .glow, .pulse, .tint:')
    return [ring, fill, island, animated]


def inline_preview_styles(view):
    from verify_eagle_aura_button_styles import inline_button_styles
    view = inline_button_styles(view)
    for bridge, old in zip(BRIDGES, originals()):
        view = replace_once(view, bridge, old)
    return replace_once(view, "\n\n    " + CONTROLLER, "")


def expected_core():
    source = "\n\n    ".join(signature_originals())
    for before, after, count in [
        ("private func ", "func ", 4),
        ("AuraStudioTarget", "EagleAuraStudioTarget", 1),
        ("AuraStudioMode", "EagleAuraStudioMode", 3),
        ("mode(for: target)", "mode(target)", 1),
        ("color(for: target)", "color(target)", 1),
        ("color(for: .island)", "color(.island)", 2),
        ("AnyShapeStyle(previewTintFillColor)", "AnyShapeStyle(tintFillColor())", 1),
    ]:
        assert source.count(before) == count, before
        source = source.replace(before, after)
    return PREFIX + DOCK_HELPERS + "\n\n    " + source + "\n}\n"


DOCK_HELPERS = '''func dockPaletteColor(phase: Double) -> Color {
        // Dock uses these named colors in SpringBoard. Resolve them for the
        // preview's traits rather than freezing another RGB palette here.
        let palette: [UIColor] = [
            .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemCyan,
            .systemBlue, .systemPurple, .systemRed, .systemRed,
        ]
        return Color(uiColor: UIColor { traits in
            let rgb = EagleAuraStudioPreview.dockRainbowColor(phase: phase) { index in
                let resolved = palette[index].resolvedColor(with: traits)
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 0
                _ = resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                return (Double(red), Double(green), Double(blue))
            }
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }

    func dockFillStyle(for mode: EagleAuraStudioMode, phase: Double = 0) -> AnyShapeStyle {
        switch mode {
        case .solidGlow:
            return AnyShapeStyle(color(.dock))
        case .solidRainbow:
            return AnyShapeStyle(dockPaletteColor(phase: phase))
        default:
            return AnyShapeStyle(Color.clear)
        }
    }'''

# Reviewed 26 December 2026: shared native white/black orbital frame and black shadow.
REVIEWED_VECTOR_SHA256 = "e04e7f9815c07c0b206f99613c885e2e9a6c5fabc051cd9fd86e0baaad177e03"

def project_vector_renderer(core):
    method = declaration(core, "func signatureCapsule(")
    assert sha256(method.encode()).hexdigest() == REVIEWED_VECTOR_SHA256, "Unreviewed vector drawing change"
    assert all(value in method for value in ("EagleAuraSignatureFrameAtPhase(phase)",
        "Image(uiImage: frame)", ".shadow(color: .black.opacity(0.85), radius: 14 * scale)"))
    assert all(value not in method for value in ("dash", "StrokeStyle(", "Path(", "CAShapeLayer", "Capsule()"))
    return replace_once(core, method, "")

def verify_texts(view, core):
    from verify_eagle_aura_mode_policy import inline_policy
    from verify_eagle_aura_mode import BRIDGE, MARKER
    restored = replace_once(inline_policy(view), BRIDGE, declaration(public_file(), MARKER))
    assert restored == public_file(), "Renderer, shape geometry, timeline, artwork or native execution changed"
    assert compact(project_vector_renderer(core)) == compact(expected_core()), "Style construction, palette or callback sequence changed"


def main():
    repo = Path(__file__).resolve().parents[1]
    view = read_aura_view(repo)
    core = (repo / CORE).read_text()
    verify_texts(view, core)
    mutations = [
        (0, "mode: { mode(for: $0) }", "mode: { _ in .rainbow }"),
        (0, "color: { color(for: $0) }", "color: { color(for: .dock) }"),
        (0, "tintFillColor: { previewTintFillColor }", "tintFillColor: { Color.black }"),
        (1, "if mode == .rainbow", "if mode != .rainbow"),
        (1, "let mode = mode(target)", "let _ = color(target)\n        let mode = mode(target)"),
        (1, "AnyShapeStyle(color(target))", "AnyShapeStyle(color(.island))"),
        (1, "AnyShapeStyle(tintFillColor())", "AnyShapeStyle(Color.black)"),
        (1, "AnyShapeStyle(Color.purple)", "AnyShapeStyle(Color.black)"),
        (1, "AnyShapeStyle(color(.island))", "AnyShapeStyle(color(.dock))"),
        (1, "guard mode == .rainbow", "guard mode != .rainbow"),
        (1, ".pink, .orange, .yellow", ".red, .orange, .yellow"),
        (1, "Color.orange,", "Color.yellow,"),
        (1, "startPoint: .leading", "startPoint: .trailing"),
        (1, "angle: .degrees(angle)", "angle: .degrees(0)"),
        (1, ".purple, .red]", ".purple, .purple]"),
    ]
    for index, before, after in mutations:
        values = [view, core]
        if index == 0:
            values[0] = replace_once(view, CONTROLLER, replace_once(CONTROLLER, before, after))
        else:
            assert before in core
            values[1] = core.replace(before, after)
        try:
            verify_texts(*values)
        except AssertionError:
            continue
        raise AssertionError("Accepted mutation: " + before)
    print(f"PASS: four complete public style helpers, exact SwiftUI construction/bridges, full-screen reversal; {len(mutations)} rejected mutations", flush=True)
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    subprocess.run(["xcrun", "swiftc", "-typecheck", "-swift-version", "6", "-strict-concurrency=complete",
                    "-warnings-as-errors", "-target", "arm64-apple-ios16.0-simulator", "-sdk", sdk,
                    "-import-objc-header", str(repo / app_source_path("EagleAdapters/AuraStudio/EagleAuraSignatureFrames.h")),
                    *[str(repo / app_source_path(f"EagleCore/AuraStudio/EagleAuraStudio{name}.swift"))
                      for name in ("Mode", "Target", "Preview")], str(repo / CORE)], check=True, timeout=60)
    fixture = (repo / "scripts/verify_eagle_aura_preview_styles.swift").read_text()
    for name, members in [("PublicHost", signature_originals()), ("OwnedHost", BRIDGES + [CONTROLLER])]:
        body = "\n".join(members).replace("private func ", "func ").replace("private var ", "var ")
        if name == "PublicHost":
            body = DOCK_HELPERS.replace("color(.dock)", "color(for: .dock)") + "\n" + body
        fixture += "\n@MainActor struct " + name + ": Host {\nlet context: Context\n" + body + "\n}\n"
    # Only framework import is replaced. All owned/public style bodies compile
    # unchanged against recording Color/Gradient types for structural comparison.
    fixture += "\n" + replace_once(project_vector_renderer(core), "import SwiftUI\nimport UIKit\n", "") + "\n"
    with tempfile.TemporaryDirectory(prefix="eagle-aura-preview-styles-") as temporary:
        source = Path(temporary) / "Fixture.swift"
        source.write_text(fixture)
        for optimization in ("-Onone", "-O"):
            binary = Path(temporary) / ("debug" if optimization == "-Onone" else "release")
            subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                            "-warnings-as-errors", "-parse-as-library", optimization,
                            *[str(repo / app_source_path(f"EagleCore/AuraStudio/EagleAuraStudio{name}.swift"))
                              for name in ("Mode", "Target", "Preview")], str(source), "-o", str(binary)], check=True, timeout=60)
            subprocess.run([str(binary)], check=True, timeout=60)


if __name__ == "__main__":
    main()
