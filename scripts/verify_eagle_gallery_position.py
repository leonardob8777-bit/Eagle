#!/usr/bin/env python3
"""Verify shared position extraction, unchanged controls and isolated preference reads."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_dock_apply_flow import declaration, replace_once, PUBLIC_COMMIT

PUBLIC_VIEW = "lara/views/new/GalleryPositionControl.swift"
VIEW = app_source_path("views/new/GalleryPositionControl.swift")
CORE = app_source_path("EagleCore/Gallery/EagleGalleryPosition.swift")
ADAPTER = app_source_path("EagleAdapters/Gallery/EagleGalleryPositionStorage.swift")
MARKER = "nonisolated struct GalleryPosition: Equatable, Sendable"
BRIDGE = "typealias GalleryPosition = EagleGalleryPosition"
PREFIX = "import Foundation\n\n/// Shared quarter-point position value. Persistence and controls live outside Core.\n"


FILTERS = '''struct GalleryFilterItem: Identifiable {
    let id: String
    let title: String
}

struct GalleryFilterBar: View {
    let items: [GalleryFilterItem]
    let selectedID: String
    let disabled: Bool
    let accessibilityPrefix: String
    let onSelect: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items) { item in
                let selected = selectedID == item.id
                Button { onSelect(item.id) } label: {
                    Text(item.title)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity)
                        .eagleGalleryTab(selected: selected)
                }
                .buttonStyle(EaglePressableStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("\\(accessibilityPrefix)-filter-\\(item.id)")
            }
        }
        .disabled(disabled)
    }
}'''


def public_file():
    return subprocess.check_output(["git", "show", f"{PUBLIC_COMMIT}:{PUBLIC_VIEW}"],
                                   cwd=Path(__file__).resolve().parents[1], text=True)


def original():
    return declaration(public_file(), MARKER)


def expected_sources():
    value = original()
    saved = declaration(value, "static func saved(")
    core = replace_once(value, "\n\n    " + saved, "")
    core = replace_once(core, "struct GalleryPosition:", "struct EagleGalleryPosition:")
    adapter = "import Foundation\n\nextension EagleGalleryPosition {\n    nonisolated " + saved + "\n}\n"
    return PREFIX + core + "\n", adapter


def project_text_filters(view):
    """Undo only the filters' look: text alone, equal widths and the galleries' own tab surface."""
    end = "\n\n" + BRIDGE
    view = replace_once(view, FILTERS + end, "\0" + end)
    public = public_file()
    old = public[public.index("struct GalleryFilterItem: Identifiable {"):public.index("\n\n" + MARKER)]
    for kept in (
        "    let items: [GalleryFilterItem]\n    let selectedID: String\n    let disabled: Bool\n"
        "    let accessibilityPrefix: String\n    let onSelect: (String) -> Void\n",
        "ForEach(items) { item in\n                let selected = selectedID == item.id\n"
        "                Button { onSelect(item.id) } label: {\n",
        ".accessibilityAddTraits(selected ? .isSelected : [])\n"
        "                .accessibilityIdentifier(\"\\(accessibilityPrefix)-filter-\\(item.id)\")\n",
        "        .disabled(disabled)\n    }\n",
    ):
        assert FILTERS.count(kept) == old.count(kept) == 1, "Filter choice, state or identity changed: " + kept
    return replace_once(view, "\0", old)


def project_compact_position(view):
    """Undo only the optional one-row layout; its controls are the card's own, moved to shared members."""
    view = replace_once(view, '''    /// One row without its own card, for a screen that already groups its controls (Aura Studio).
    var compact = false
''', "")
    view = replace_once(view, '''    var body: some View {
        if compact {
            compactRow
        } else {
            card
        }
    }

''', "")
    view = replace_once(view, '''    private var compactRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                directions
                stepPicker
                    .fixedSize()
                resetButton
                    .foregroundStyle(x == 0 && y == 0 ? .tertiary : .primary)
            }
            // Below the arrows, so they stay under the finger when it appears.
            if x != 0 || y != 0 {
                coordinates
            }
        }
        // In one row the largest text sizes would push the first and last buttons out of the screen.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .buttonStyle(EaglePressableStyle(kind: .swatch))
        .disabled(disabled)
        .accessibilityElement(children: .contain)
    }

''', "")
    for name, attribute, indent in [("stepPicker", "", 16), ("resetButton", "", 16), ("coordinates", "", 12),
                                    ("directions", "    @ViewBuilder\n", 16)]:
        member = declaration(view, f"private var {name}: some View")
        view = replace_once(view, f"{attribute}    {member}\n\n", "")
        first, *lines, last = member.split("\n")
        assert (first, last) == (f"private var {name}: some View {{", "    }"), f"{name} runs code beside its view"
        body = "\n".join(" " * (indent - 8) + line if line else line for line in lines)
        view = replace_once(view, " " * indent + f"{name}\n", body + "\n")
    return replace_once(view, "    private var card: some View {", "    var body: some View {")


def verify_texts(view, core, adapter):
    view = project_compact_position(project_text_filters(view))
    # Exact visual-only changes; coordinate writes, bounds and enablement stay frozen.
    view = replace_once(view, '''                // In one row the arrows are narrower: the gaps between them count as button too.
                .contentShape(Rectangle().inset(by: compact ? -4 : 0))
''', "")
    view = replace_once(view, '.buttonStyle(EaglePressableStyle())', '.buttonStyle(.plain)')
    for before, after in [
        ('    @State private var resetTurns = 0.0\n', ''),
        ('                    resetTurns += 1\n', ''),
        ('                    // On the card it winds back a full turn as the position resets; in one row nothing moves.\n', ''),
        ('                        .rotationEffect(.degrees(-360 * resetTurns))\n'
         '                        .animation(compact ? nil : .spring(response: 0.5, dampingFraction: 0.75), value: resetTurns)\n', ''),
        ('''            // On the card the coordinates roll to each new value; in the one-row layout they just change.
            .contentTransition(compact ? .identity : .numericText())
            .animation(compact ? nil : .easeOut(duration: 0.2), value: x)
            .animation(compact ? nil : .easeOut(duration: 0.2), value: y)
''', ''),
        ('''        // Opaque like the other cards, so it does not take the backdrop's fade through it.
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }''', '''        .background(
            Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 18)
        )'''),
    ]:
        view = replace_once(view, before, after)
    reference = public_file()
    assert reference.count("LaraL10n.text(") == 4
    reference = reference.replace("LaraL10n.text(", "EagleLocalization.text(")
    assert replace_once(view, BRIDGE, original()) == reference, "Gallery position controls or filter UI changed"
    assert (core, adapter) == expected_sources(), "Position rounding, bounds, defaults or keys changed"


def main():
    repo = Path(__file__).resolve().parents[1]
    values = [(repo / path).read_text() for path in (VIEW, CORE, ADAPTER)]
    verify_texts(*values)
    mutations = [
        (0, BRIDGE, "typealias GalleryPosition = OtherPosition"),
        (0, "private var resetButton: some View {", "private var resetButton: some View { let _ = step"),
        (0, "            x = 0\n", "            x = 1\n"),
        (0, "Button { onSelect(item.id) } label: {", "Button { onSelect(selectedID) } label: {"),
        (0, "        }\n        .disabled(disabled)\n    }\n}\n\ntypealias", "        }\n    }\n}\n\ntypealias"),
        (1, "value.isFinite", "!value.isFinite"),
        (1, "min(12, max(-12, value))", "min(16, max(-16, value))"),
        (1, ".rounded() / 4", ".rounded(.towardZero) / 4"),
        (1, "self.y = Self.component(y)", "self.y = Self.component(x)"),
        (2, 'Gallery.positionX"', 'Gallery.positionY"'),
        (2, 'eagle.\\(surface)Gallery', 'eagle.\\(surface)Aura'),
    ]
    for index, before, after in mutations:
        changed = values.copy()
        changed[index] = changed[index].replace(before, after)
        assert changed[index] != values[index]
        try:
            verify_texts(*changed)
        except AssertionError:
            continue
        raise AssertionError("Accepted mutation: " + before)
    fixture = (repo / "scripts/verify_eagle_gallery_position.swift").read_text()
    reference = original().replace("struct GalleryPosition:", "struct PublicPosition:")
    reference = reference.replace("UserDefaults.standard", "Fixture.defaults")
    adapter = values[2].replace("import Foundation\n", "").replace("UserDefaults.standard", "Fixture.defaults")
    fixture += "\n" + reference + "\n" + adapter
    with tempfile.TemporaryDirectory(prefix="eagle-gallery-position-") as temporary:
        source = Path(temporary) / "Fixture.swift"
        source.write_text(fixture)
        for profile, flags in [("debug", ["-Onone", "-D", "DEBUG"]), ("release", ["-O"])]:
            binary = Path(temporary) / profile
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                "-warnings-as-errors", "-parse-as-library", *flags,
                str(repo / CORE), str(source), "-o", str(binary),
            ], check=True, timeout=60)
            subprocess.run([str(binary)], check=True, timeout=60)
    print(f"PASS: unchanged public position/control source, exact saved keys and {len(mutations)} rejected mutations", flush=True)


if __name__ == "__main__":
    main()
