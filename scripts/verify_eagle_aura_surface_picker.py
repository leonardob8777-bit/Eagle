#!/usr/bin/env python3
"""Compare the complete public Aura surface picker and callback wiring."""
from pathlib import Path
import hashlib
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_dock_apply_flow import declaration, replace_once
from verify_eagle_aura_result_feedback import public_file, read_aura_view

SOURCE = app_source_path("EagleAdapters/AuraStudio/EagleAuraStudioSurfacePicker.swift")
MARKERS = ["private var surfaceProfilesCard: some View", "private func profileButton(for target:", "private var homeIconCompactLink: some View"]
BRIDGE = """private var surfaceProfilesCard: some View {
        EagleAuraStudioSurfacePicker(
            readEditingIcons: { editingIcons },
            writeEditingIcons: { editingIcons = $0 },
            readTarget: { selectedTarget },
            writeTarget: { selectedTarget = $0 },
            islandAvailable: { islandProfileAvailable },
            operationInProgress: { isApplying },
            modeTitle: { mode(for: $0).title },
            localizedText: { LaraL10n.text(en: $0, es: $1) }
        ).surfaceProfilesCard
    }"""
BATTERY_BRIDGE = BRIDGE.replace(
    'localizedText: { LaraL10n.text(en: $0, es: $1) }',
    'localizedText: { LaraL10n.text(en: $0, es: $1) },\n'
    '            readEditingBattery: { editingBattery },\n'
    '            writeEditingBattery: { editingBattery = $0 }'
)
PREFIX = """import SwiftUI

/// Existing Island/Dock/Icons navigation UI; state, storage and hardware checks stay with the screen.
@MainActor
struct EagleAuraStudioSurfacePicker {
    let readEditingIcons: () -> Bool
    let writeEditingIcons: (Bool) -> Void
    let readTarget: () -> EagleAuraStudioTarget
    let writeTarget: (EagleAuraStudioTarget) -> Void
    let islandAvailable: () -> Bool
    let operationInProgress: () -> Bool
    let modeTitle: (EagleAuraStudioTarget) -> String
    let localizedText: (String, String) -> String

    """


def originals():
    return [declaration(public_file(), marker) for marker in MARKERS]


def inline_surface_picker(view):
    from verify_eagle_aura_access_note import inline_access_note
    view = inline_access_note(view)
    if BATTERY_BRIDGE in view:
        view = replace_once(view, BATTERY_BRIDGE, BRIDGE)
    return replace_once(view, BRIDGE, "\n\n    ".join(originals()))


def expected_source():
    body = "\n\n    ".join(originals())
    for before, after, count in [
        ("private var ", "var ", 2), ("private func ", "func ", 1),
        ("AuraStudioTarget", "EagleAuraStudioTarget", 2),
        ("editingIcons = false", "writeEditingIcons(false)", 1),
        ("editingIcons = true", "writeEditingIcons(true)", 1),
        ("selectedTarget = target", "writeTarget(target)", 1),
        ("editingIcons", "readEditingIcons()", 3),
        ("selectedTarget", "readTarget()", 1),
        ("islandProfileAvailable", "islandAvailable()", 1),
        ("isApplying", "operationInProgress()", 2),
        ("mode(for: target).title", "modeTitle(target)", 1),
        ("LaraL10n.text(", "localizedText(", 3),
        ("en: ", "", 3), ("es: ", "", 3),
    ]:
        assert body.count(before) == count, (before, body.count(before))
        body = body.replace(before, after)
    return PREFIX + body + "\n}\n"


def project_battery_extension(source):
    """Project only the optional fourth tab; legacy actions remain pinned."""
    battery = declaration(source, 'var batteryCompactLink:')
    assert battery == '''var batteryCompactLink: some View {
        Button {
            writeEditingIcons(false)
            writeEditingBattery?(true)
        } label: {
            tile(title: localizedText("Battery", "Batería"), selected: readEditingBattery?() ?? false)
        }
        .buttonStyle(EaglePressableStyle(kind: .card))
        .disabled(operationInProgress())
        .accessibilityLabel(localizedText("Battery appearance", "Apariencia de batería"))
    }''', 'Battery actions, state reads or accessibility changed'
    assert source.count('Button {\n            writeEditingBattery?(false)\n            writeEditingIcons(') == 2
    source = replace_once(source,
        '/// Aura surface navigation; state, storage and hardware checks stay with the screen.',
        '/// Existing Island/Dock/Icons navigation UI; state, storage and hardware checks stay with the screen.')
    source = replace_once(source, '    var readEditingBattery: (() -> Bool)? = nil\n', '')
    source = replace_once(source, '    var writeEditingBattery: ((Bool) -> Void)? = nil\n', '')
    source = replace_once(source, '''            if writeEditingBattery != nil {
                batteryCompactLink
            }
''', '')
    source = replace_once(source,
        '!readEditingIcons() && !(readEditingBattery?() ?? false) && readTarget() == target',
        '!readEditingIcons() && readTarget() == target')
    assert source.count('            writeEditingBattery?(false)\n') == 2
    source = source.replace('            writeEditingBattery?(false)\n', '')
    return replace_once(source, '\n\n    ' + battery, '')


def project_visual_picker(source):
    # Only the reviewed tile renderer and two label expressions changed. Keep
    # actions, callback order, availability and accessibility byte-for-byte.
    source = project_battery_extension(source)
    tile = declaration(source, "private func tile(")
    assert hashlib.sha256(tile.encode()).hexdigest() == "b8e55546374ed96e94f3bd75959cb7e293167498894f05218854b77ea1c9a296"
    comment = '''    /// One option. Solid colours, so it reads the same on the light top of the backdrop as on the dark:
    /// the chosen one in the action colours (white with black text in dark appearance, black with white
    /// text in light), the others on their own opaque surface with a hairline.
    '''
    source = replace_once(source, '\n\n' + comment + tile, '')
    expected = expected_source()
    labels = [
        ('func profileButton(for target:', '''} label: {
            tile(
                title: target == .island ? "Island" : target.title,
                selected: isSelected
            )
        }'''),
        ('var homeIconCompactLink:', '''} label: {
            tile(title: localizedText("Icons", "Iconos"), selected: readEditingIcons())
        }'''),
    ]
    for marker, current_label in labels:
        old_member = declaration(expected, marker)
        old_label = declaration(old_member, '} label:')
        source = replace_once(source, current_label, old_label)
    assert source.count('.buttonStyle(EaglePressableStyle(kind: .card))') == 2
    return source.replace('.buttonStyle(EaglePressableStyle(kind: .card))', '.buttonStyle(.plain)')


def recording_battery_source(source):
    """Keep actual navigation members, replacing only visual framework pieces."""
    tile = declaration(source, 'private func tile(')
    replacement = '''private func tile(title: String, selected: Bool) -> some View {
        World.log("tile.\\(title).\\(selected)")
        return Text(title)
    }'''
    source = replace_once(source, tile, replacement)
    assert source.count('.buttonStyle(EaglePressableStyle(kind: .card))') == 3
    source = source.replace('.buttonStyle(EaglePressableStyle(kind: .card))', '.buttonStyle(.plain)')
    return replace_once(source, 'import SwiftUI\n', '')


def verify_texts(view, source):
    from verify_eagle_aura_mode_policy import inline_policy
    from verify_eagle_aura_mode import BRIDGE as MODE_BRIDGE, MARKER as MODE_MARKER
    restored = replace_once(inline_policy(view), MODE_BRIDGE, declaration(public_file(), MODE_MARKER))
    assert restored == public_file(), "Unrelated screen/native behavior changed"
    assert project_visual_picker(source) == expected_source(), "Picker construction, ordering or availability changed"


def main():
    repo = Path(__file__).resolve().parents[1]
    view = read_aura_view(repo)
    source = (repo / SOURCE).read_text()
    verify_texts(view, source)
    mutations = [
        (0, "readEditingIcons: { editingIcons }", "readEditingIcons: { false }"),
        (0, "writeEditingIcons: { editingIcons = $0 }", "writeEditingIcons: { _ in }"),
        (0, "writeTarget: { selectedTarget = $0 }", "writeTarget: { _ in selectedTarget = .dock }"),
        (0, "islandAvailable: { islandProfileAvailable }", "islandAvailable: { true }"),
        (0, "operationInProgress: { isApplying }", "operationInProgress: { false }"),
        (0, "modeTitle: { mode(for: $0).title }", "modeTitle: { _ in mode(for: .dock).title }"),
        (1, "writeEditingIcons(false)\n            writeTarget(target)", "writeTarget(target)\n            writeEditingIcons(false)"),
        (1, "target != .island || islandAvailable()", "target == .island || islandAvailable()"),
        (1, "!readEditingIcons() && !(readEditingBattery?() ?? false) && readTarget() == target", "readTarget() == target && !readEditingIcons()"),
        (1, "writeEditingIcons(true)", "writeEditingIcons(false)"),
        (1, "? 1 : 0.64", "? 1 : 0.5"),
        (1, ".frame(height: 52)", ".frame(height: 48)"),
        (1, "HStack(spacing: 8)", "HStack(spacing: 10)"),
        (1, '"Island" : target.title', '"Dock" : target.title'),
        (1, "operationInProgress() || !isHardwareAvailable", "operationInProgress()"),
        (1, '"Icons", "Iconos"', '"Iconos", "Icons"'),
        (1, "writeEditingBattery?(false)", "writeEditingBattery?(true)"),
        (1, "writeEditingBattery?(false)\n            writeEditingIcons(false)", "writeEditingIcons(false)\n            writeEditingBattery?(false)"),
        (1, "writeEditingIcons(false)\n            writeEditingBattery?(true)", "writeEditingBattery?(true)\n            writeEditingIcons(false)"),
        (1, "if writeEditingBattery != nil", "if readEditingBattery != nil"),
    ]
    for index, before, after in mutations:
        values = [view, source]
        if index == 0:
            bridge = BATTERY_BRIDGE if BATTERY_BRIDGE in view else BRIDGE
            values[0] = replace_once(view, bridge, replace_once(bridge, before, after))
        else:
            assert before in source
            values[1] = source.replace(before, after)
        try:
            verify_texts(*values)
        except AssertionError:
            continue
        raise AssertionError("Accepted mutation: " + before)
    print(f"PASS: three complete public picker members, full-screen reversal; {len(mutations)} rejected mutations", flush=True)
    fixture = (repo / "scripts/verify_eagle_aura_surface_picker.swift").read_text()
    for name, body in [("PublicHost", "\n".join(originals())), ("OwnedHost", BRIDGE)]:
        fixture += "\n@MainActor struct " + name + ": Host {\nlet context: Context\n" + body.replace("private var", "var").replace("private func", "func") + "\n}\n"
    fixture += "\n" + replace_once(project_visual_picker(source), "import SwiftUI\n", "")
    with tempfile.TemporaryDirectory(prefix="eagle-aura-surface-picker-") as temporary:
        swift = Path(temporary) / "Fixture.swift"
        swift.write_text(fixture)
        for optimization in ("-Onone", "-O"):
            binary = Path(temporary) / optimization
            subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                            "-warnings-as-errors", "-parse-as-library", optimization,
                            str(repo / app_source_path("EagleCore/AuraStudio/EagleAuraStudioTarget.swift")),
                            str(swift), "-o", str(binary)], check=True, timeout=60)
            subprocess.run([str(binary)], check=True, timeout=60)
        battery = Path(temporary) / 'BatteryFixture.swift'
        battery.write_text((repo / 'scripts/verify_eagle_aura_surface_picker.swift').read_text().split('@main struct Runner {')[0]
                           + '\n' + recording_battery_source(source)
                           + '\n' + (repo / 'scripts/verify_eagle_aura_surface_picker_battery.swift').read_text())
        for optimization in ('-Onone', '-O'):
            binary = Path(temporary) / ('battery-debug' if optimization == '-Onone' else 'battery-release')
            subprocess.run(['xcrun','swiftc','-swift-version','6','-strict-concurrency=complete',
                            '-warnings-as-errors','-parse-as-library',optimization,
                            str(repo / app_source_path('EagleCore/AuraStudio/EagleAuraStudioTarget.swift')),
                            str(battery),'-o',str(binary)],check=True,timeout=60)
            subprocess.run([str(binary)],check=True,timeout=60)


if __name__ == "__main__":
    main()
