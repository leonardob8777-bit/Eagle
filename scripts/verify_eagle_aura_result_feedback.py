#!/usr/bin/env python3
"""Check public Aura decisions with an explicit scoped Restore wording delta."""
from pathlib import Path
from hashlib import sha256
import subprocess
import tempfile
from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from verify_eagle_dock_apply_flow import declaration, replace_once, compact

PUBLIC = "823ab22c60ac6289314577034085784b8fdc24a4"
PUBLIC_VIEW = "lara/views/new/AuraStudioView.swift"
VIEW = app_source_path("views/new/AuraStudioView.swift")
ACCESS = app_source_path("EagleAdapters/Access/EagleAuraStudioAccess.swift")
ACCESS_BASELINE = "755cd93f3b091c86e40ccfc5bcbceecc5c8760cf"
PREVIEW_BASELINE = "76e6417a883bdc69d86cb80ad68f04fd5c56f7b2"
REVIEWED_GALLERY_PREVIEW_SHA256 = "0481851e8f2a3f4cd223d84925d1feb746ad3b1b79b4381f304680eb84bc84ba"
REVIEWED_APPEARANCE_SHA256 = "99d0715c80f46bed5c7ce6d38d3be76760f7b19844f0e62d0a8b4ce2aa9fe994"
LAYOUT_BASELINE = "e3189ae0"
VISUALS = app_source_path("views/new/EagleAuraStudioVisuals.swift")
REVIEWED_CUTOUTS_SHA256 = "aada13a0bb513e0cd1bfc7e0208278c9b9985a763aa404321b22a04bf4176b51"
REVIEWED_STAGE_SHA256 = "279efee4d1d312898def55792a6b8f4cd33bf9b31f5070705a5fae6d4f14e712"
CORE = app_source_path("EagleCore/AuraStudio/EagleAuraStudioResultFeedback.swift")
OLD_RESTORE_EN = "The original system appearance is restored."
OLD_RESTORE_ES = "Se restauró la apariencia original del sistema."
SCOPED_RESTORE_EN = "This Restore covers only the selected aura. Check the visible result."
SCOPED_RESTORE_ES = "Esta restauración abarca solo el aura seleccionada. Comprueba el resultado visible."
MARKERS = ["private func successMessage(", "private func message(for result:", "private func names(for flags:"]
BRIDGES = ["private func successMessage(\n        appliedFlags: UInt32,\n        requestedFlags: UInt32,\n        restoring: Bool,\n        motionDegraded: Bool,\n        appliedMode: AuraStudioMode?\n    ) -> String {\n        resultFeedback.successMessage(\n            appliedFlags: appliedFlags,\n            requestedFlags: requestedFlags,\n            restoring: restoring,\n            motionDegraded: motionDegraded,\n            appliedMode: appliedMode\n        )\n    }","private func message(for result: Int32) -> String {\n        resultFeedback.message(for: result)\n    }","private func names(for flags: UInt32) -> [String] {\n        resultFeedback.names(for: flags)\n    }"]
IOS26_SUCCESS_GUARD = '''        if [16, 26].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
            if restoring {
                return EagleLocalization.text(
                    en: "SpringBoard reported Aura restoration. Check the visible result on your device. If it differs, open Compatibility to create a diagnostic report.",
                    es: "SpringBoard informó que restauró Aura. Comprueba el resultado visible en tu dispositivo. Si es distinto, abre Compatibilidad para crear un informe de diagnóstico."
                )
            }
            return EagleLocalization.text(
                en: "SpringBoard reported the Aura change. Check the visible result on your device. If it differs, open Compatibility to create a diagnostic report.",
                es: "SpringBoard informó el cambio de Aura. Comprueba el resultado visible en tu dispositivo. Si es distinto, abre Compatibilidad para crear un informe de diagnóstico."
            )
        }
'''
IOS26_UNVERIFIED_MESSAGE = '''        if result == -24,
           [16, 26].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
            return EagleLocalization.text(
                en: "SpringBoard could not verify the previous Aura after a failed change. Open Compatibility to create a diagnostic report, then fully close and reopen Eagle before retrying.",
                es: "SpringBoard no pudo verificar el Aura anterior después de un cambio fallido. Abre Compatibilidad para crear un informe de diagnóstico, cierra Eagle completamente y vuelve a abrirlo antes de reintentar."
            )
        }
'''
CONTROLLER = "private var resultFeedback: EagleAuraStudioResultFeedback {\n        EagleAuraStudioResultFeedback(\n            islandFlag: Flag.island,\n            screenFlag: Flag.screen,\n            batteryFlag: Flag.battery,\n            dockFlag: Flag.dock,\n            lockFlag: Flag.lock,\n            modeTitle: { $0.title },\n            localizedText: { LaraL10n.text(en: $0, es: $1) }\n        )\n    }"
PREFIX = "import Foundation\n\n/// Result wording only. Native verification and result classification remain at the caller.\n@MainActor\nstruct EagleAuraStudioResultFeedback {\n    let islandFlag: UInt32\n    let screenFlag: UInt32\n    let batteryFlag: UInt32\n    let dockFlag: UInt32\n    let lockFlag: UInt32\n    let modeTitle: (EagleAuraStudioMode) -> String\n    let localizedText: (String, String) -> String\n\n    "
SUBSTITUTIONS = [["private func","func",3],["AuraStudioMode","EagleAuraStudioMode",1],["appliedMode.title","modeTitle(appliedMode)",1],["Flag.island","islandFlag",1],["Flag.screen","screenFlag",1],["Flag.battery","batteryFlag",1],["Flag.dock","dockFlag",1],["Flag.lock","lockFlag",1],["LaraL10n.text(","localizedText(",35],["en: \"","\"",35],["es: \"","\"",35]]

def restore_access_boundary(view, adapter, baseline):
    """Check the moved implementation before reconstructing the old view fixture."""
    native = declaration(baseline, "autoreleasepool {")
    native_with_session_args = native.replace("requestedPosition.", "position.")
    for value in ("red", "green", "blue"):
        native_with_session_args = replace_once(native_with_session_args, value + "Value,", value + ",")
    lookup = declaration(baseline, '                    let springBoardPID = "SpringBoard".withCString {')
    lookup_expression = lookup.split(" = ", 1)[1]
    prepare = declaration(baseline, "            mgr.prepareFreshRemoteCall(")
    prepare_call = prepare.split(" {", 1)[0].strip().replace("mgr.", "manager.")
    expected_adapter = """
    import Foundation
    @MainActor struct EagleAuraStudioAccess {
        nonisolated struct Session: @unchecked Sendable {
            fileprivate let process: RemoteCall
            var pid: Int32 { process.pid }
            var creatingExtraThread: Bool { process.creatingExtraThread }
            var lastError: String? { process.lastError }
            var isHealthy: Bool { process.isHealthy }
            var lastCallTimedOut: Bool { process.lastCallTimedOut }
            func apply(
                operation: EagleAuraStudioOperation,
                step: EagleAuraStudioOperationStep,
                position: EagleGalleryPosition,
                positionSurface: Int32,
                red: Int32,
                green: Int32,
                blue: Int32
            ) -> Int32 { NATIVE_BODY }
        }
        let manager: EagleAccessManager
        nonisolated static func currentSpringBoardPID() -> Int32 { LOOKUP }
        func prepareFreshSession(completion: @escaping (Session?, String?) -> Void) {
            PREPARE { process, error in
                completion(process.map { Session(process: $0) }, error)
            }
        }
        func beginExclusive(label: String, session: Session) -> Bool {
            manager.beginExclusiveRemoteCall(label: label, expectedSession: session.process)
        }
        func endExclusive(label: String) {
            manager.endExclusiveRemoteCall(label: label)
        }
        func quarantine(reason: String) {
            manager.quarantineRemoteCall(reason: reason)
        }
    }
    """
    for marker, expected in (("NATIVE_BODY", native_with_session_args), ("LOOKUP", lookup_expression),
                             ("PREPARE", prepare_call)):
        expected_adapter = replace_once(expected_adapter, marker, expected)
    assert compact(adapter) == compact(expected_adapter) and adapter.count('"SpringBoard"') == 2, (
        "Aura Studio access forwarding changed"
    )

    worker = """                    let result = process.apply(
                        operation: operation,
                        step: step,
                        position: requestedPosition,
                        positionSurface: positionSurface,
                        red: redValue,
                        green: greenValue,
                        blue: blueValue
                    )"""
    pid_call = "EagleAuraStudioAccess.currentSpringBoardPID()"
    view = replace_once(view, f"                    let springBoardPID = {pid_call}", lookup)
    view = replace_once(view, worker, "                    let result = " + native)
    prepare_header = prepare.split(" in\n", 1)[0] + " in"
    view = replace_once(view, "            access.prepareFreshSession { process, sessionError in", prepare_header)
    inline_lookup = '"SpringBoard".withCString { find_process_pid($0) }'
    seams = (
        ("    private var access: EagleAuraStudioAccess { EagleAuraStudioAccess(manager: mgr) }\n", "", 1),
        (pid_call, inline_lookup, baseline.count(inline_lookup)),
        ("access.quarantine(reason: $0)", "mgr.quarantineRemoteCall(reason: $0)", 2),
        ("access.beginExclusive(label: $0, session: $1)", "mgr.beginExclusiveRemoteCall(label: $0, expectedSession: $1)", 1),
        ("access.endExclusive(label: $0)", "mgr.endExclusiveRemoteCall(label: $0)", 1),
    )
    for before, after, count in seams:
        assert view.count(before) == count, f"Aura Studio access call changed: {before}"
        view = view.replace(before, after)
    assert view == baseline, "Aura Studio view changed outside access forwarding"
    return view


def project_gallery_matched_preview(source, previous):
    """Normalize only the reviewed visual card; operation/access code stays pinned."""
    marker = "private var previewCard: some View"
    current = declaration(source, marker)
    assert sha256(current.encode()).hexdigest() == REVIEWED_GALLERY_PREVIEW_SHA256, \
        "Aura preview changed beyond the reviewed shared Eagle image frames and filled Dock styles"
    return replace_once(source, current, declaration(previous, marker))

# Read-only text that times the preview's bounce; it writes no state.
POP_KEY = r'''    /// Changes with the surface, the style or a preset, but not while a custom colour is being dragged.
    private var previewPopKey: String {
        let preset = presets.first(where: { presetIsSelected($0) })?.name ?? ""
        return "\(selectedTarget.rawValue)|\(selectedMode.rawValue)|\(preset)"
    }

'''


# The same cards in the same order; Icons only moved to a scroll of its own, with these tabs and this note.
SURFACE = '''    /// Island and Dock scroll here. Icons scrolls by itself, with the same tabs on top, so its own actions
    /// take the same place at the bottom of the screen.
    @ViewBuilder
    private var surface: some View {
        if editingIcons {
            HomeIconNeonView(embedded: true, tabs: AnyView(surfaceProfilesCard), note: AnyView(safetyNote))
        } else {
            ScrollView {
                VStack(spacing: 12) {
                    surfaceProfilesCard
                    previewCard
                    appearanceCard
                    safetyNote
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    private var safetyNote: some View {
        if applySafetyBlocked || mgr.rcSafetyLocked {
            diagnosticsCard
        }
    }

'''


def verify_shared_visuals(text):
    """The iPhone's two openings stay black in every style and VoiceOver still names the preview."""
    for marker, reviewed in (("struct EagleIslandCutouts: View", REVIEWED_CUTOUTS_SHA256),
                             ("func eagleAuraStage(label: String) -> some View", REVIEWED_STAGE_SHA256)):
        assert sha256(declaration(text, marker).encode()).hexdigest() == reviewed, "Reviewed visual changed: " + marker


def project_single_screen_layout(repo, source):
    """Undo only the reviewed one-screen layout: card order, the stage note and the colour/position panel."""
    previous = subprocess.check_output(["git", "show", f"{LAYOUT_BASELINE}:{VIEW}"], cwd=repo, text=True)
    marker = "private var appearanceCard: some View"
    current = declaration(source, marker)
    assert sha256(current.encode()).hexdigest() == REVIEWED_APPEARANCE_SHA256, \
        "Aura appearance panel changed beyond the reviewed one-screen layout"
    source = replace_once(source, current, declaration(previous, marker))
    source = replace_once(source, POP_KEY, "")
    source = replace_once(source, SURFACE, "")
    source = replace_once(source, "    var body: some View {\n        surface\n",
        '''    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                surfaceProfilesCard
                if editingIcons {
                    HomeIconNeonView(embedded: true)
                } else {
                    previewCard
                    GalleryPositionControl(
                        x: selectedTarget == .island ? $islandPositionX : $dockPositionX,
                        y: selectedTarget == .island ? $islandPositionY : $dockPositionY,
                        disabled: isApplying
                    )
                    appearanceCard
                }

                if applySafetyBlocked || mgr.rcSafetyLocked {
                    diagnosticsCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
''')
    return replace_once(source,
        "    /// One dark stage that is the card itself: the effect floats on it over a wide, soft light in its own\n"
        "    /// colour. The surface and style are already named by the controls around it.\n", "")


# Reviewed 122: battery navigation and captured per-surface shadow controls.
# Existing result/session guards are still compared against the frozen source.
AURA_122_BASELINE = "ec660681"
AURA_122_VISUALS = {'private var surface: some View': 'e8feb0bd9d743f39f49565266d62faade9d0df7436c489865bd2838363b04ab7', 'private var surfaceProfilesCard: some View': 'd890bed796b0ee8478db1e068c26349178f98dd5438e3db2a929504b1aaf01af', 'private var previewCard: some View': '732bfc1eb636cd59fbd261aa0e2dc93a156b3ca33c960056c7092dc0a84b980f', 'private var appearanceCard: some View': '7d2d4b6074af0fe971ad1dff9cbad3086036dd765a0d2ba5fb55f8a5a66d20be', 'private func draftMatchesActive(': 'd6225da24f620ea95e082ebce90130c26af9b63d4deff9ea3ab58b6d0af1bf04'}

def project_aura_122(repo, source):
    previous = subprocess.check_output(["git", "show", f"{AURA_122_BASELINE}:{VIEW}"], cwd=repo, text=True)
    for marker, reviewed in AURA_122_VISUALS.items():
        current = declaration(source, marker)
        assert sha256(current.encode()).hexdigest() == reviewed, "Unreviewed 122 UI control: " + marker
        source = replace_once(source, current, declaration(previous, marker))
    for line in (
        '    @AppStorage("eagle.auraStudio.island.shadowIntensity") private var islandShadowIntensity = 1.0\n',
        '    @AppStorage("eagle.auraStudio.dock.shadowIntensity") private var dockShadowIntensity = 1.0\n',
        '    @AppStorage("eagle.auraStudio.activeIslandShadowPercent") private var activeIslandShadowPercent = 100\n',
        '    @AppStorage("eagle.auraStudio.activeDockShadowPercent") private var activeDockShadowPercent = 100\n',
        '    @AppStorage("eagle.auraStudio.editingBattery") private var editingBattery = false\n',
        '    @State private var childIsApplying = false\n',
        '            if editingBattery { editingIcons = false }\n',
        '        let requestedShadowPercent = EagleAuraShadowIntensity.percent(shadowUnit(for: operationTarget))\n',
    ):
        source = replace_once(source, line, "")
    for marker in ('private func shadowUnit(', 'private var selectedShadowUnit:', 'private var shadowIntensityBinding:'):
        source = replace_once(source, "    " + declaration(source, marker) + "\n\n", "")
    source = replace_once(source, 'if (!editingIcons && !editingBattery) || !mgr.dsready {', 'if !editingIcons || !mgr.dsready {')
    source = replace_once(source, '.navigationBarBackButtonHidden(isApplying || childIsApplying || mgr.rcrunning || mgr.fileopinprogress)', '.navigationBarBackButtonHidden(isApplying)')
    source = replace_once(source, r'"rgb=\(redValue),\(greenValue),\(blueValue) shadow=\(requestedShadowPercent)"', r'"rgb=\(redValue),\(greenValue),\(blueValue)"')
    source = replace_once(source, '                        blue: blueValue,\n                        shadowPercent: requestedShadowPercent', '                        blue: blueValue')
    for surface in ('Island', 'Dock'):
        lower = surface.lower()
        before = f'case .{lower}Mode:\n                                    active{surface}ModeRaw = value\n                                    if value > 0 {{ active{surface}ShadowPercent = Int(requestedShadowPercent) }}'
        source = replace_once(source, before, f'case .{lower}Mode: active{surface}ModeRaw = value')
    return source

def project_shadow_access_122(adapter):
    adapter = replace_once(adapter, '            blue: Int32,\n            shadowPercent: Int32 = 100', '            blue: Int32')
    adapter = replace_once(adapter, '                eagle_configure_aura_shadow_intensity(positionSurface, shadowPercent)\n                defer { eagle_configure_aura_shadow_intensity(positionSurface, 100) }\n', '')
    return adapter


def project_battery_placeholder_149(source):
    """Reverse only reviewed editor retirement and contextual style labels.

    Actual selection migration and locked routing run in the Battery UI test;
    historical session/native comparisons retain their original strict guards.
    """
    migration = '''private func dismissRetiredBatteryEditor() {
        guard editingBattery else { return }
        editingBattery = false
        editingIcons = false
        selectedTarget = .dock
    }'''
    titles = '''private func modeTitle(_ mode: AuraStudioMode, for target: AuraStudioTarget) -> String {
        guard mode == .glow else { return mode.title }
        return target == .island
            ? EagleLocalization.text(en: "Island Glow", es: "Brillo de Island")
            : EagleLocalization.text(en: "Dock Glow", es: "Brillo del Dock")
    }'''
    assert declaration(source, 'private func dismissRetiredBatteryEditor()') == migration
    assert declaration(source, 'private func modeTitle(_ mode:') == titles
    source = replace_once(source, '    /// Retire only the saved editor selection; active profiles stay intact.\n    ' + migration + '\n\n', '')
    source = replace_once(source, '    ' + titles + '\n\n', '')
    source = replace_once(source, '            dismissRetiredBatteryEditor()\n', '            if editingBattery { editingIcons = false }\n')
    source = replace_once(source, 'if !editingIcons || !mgr.dsready {', 'if (!editingIcons && !editingBattery) || !mgr.dsready {')
    line = '            HomeIconNeonView(embedded: true, tabs: AnyView(surfaceProfilesCard), note: AnyView(safetyNote), onOperationChange: { childIsApplying = $0 })\n'
    source = replace_once(source, line + '        } else {', line + '        } else if editingBattery {\n            BatteryAuraView(embedded: true, tabs: AnyView(surfaceProfilesCard), note: AnyView(safetyNote), onOperationChange: { childIsApplying = $0 })\n        } else {')
    for current, previous in [
        ('modeTitle: { modeTitle(mode(for: $0), for: $0) }', 'modeTitle: { mode(for: $0).title }'),
        ('modeTitle: { modeTitle(selectedMode, for: selectedTarget) }', 'modeTitle: { selectedMode.title }'),
        ('modeTitle: { modeTitle($0, for: target) }', 'modeTitle: { $0.title }'),
        ('Text(modeTitle(mode, for: selectedTarget)).tag(mode)', 'Text(mode.title).tag(mode)'),
    ]:
        source = replace_once(source, current, previous)
    assert source.count('modeTitle: { modeTitle($0, for: selectedTarget) }') == 2
    source = source.replace('modeTitle: { modeTitle($0, for: selectedTarget) }', 'modeTitle: { $0.title }')
    assert source.count('\\(modeTitle(selectedMode, for: selectedTarget))') == 2
    source = source.replace('\\(modeTitle(selectedMode, for: selectedTarget))', '\\(selectedMode.title)')
    card = declaration(source, 'private var surfaceProfilesCard:')
    localized = '            localizedText: { EagleLocalization.text(en: $0, es: $1) }'
    source = replace_once(source, card, replace_once(card, localized, localized + ',\n            readEditingBattery: { editingBattery },\n            writeEditingBattery: { editingBattery = $0 }'))
    return source


def read_aura_view(repo):
    """Project the current access and text calls onto the historical source fixtures."""
    source = project_battery_placeholder_149((repo / VIEW).read_text())
    assert "LaraL10n" not in source, "Aura Studio uses the legacy localization name"
    # Reviewed diagnostics identity only: the renderer/control-flow comparison
    # still uses its frozen public label below.
    for tag in (
        "2026.12.26-terminus-pr15-readiness",
        "2026.12.26-terminus-pr15-krw-route",
    ):
        source = source.replace(
            f'    private let auraEngineBuild = "{tag}"',
            '    private let auraEngineBuild = "2026.12.26-aura-shadow-battery-dock-eagle"',
        )
    source = replace_once(source,
        '    private let auraEngineBuild = "2026.12.26-aura-shadow-battery-dock-eagle"',
        '    private let auraEngineBuild = "2026.08.31-r57-trimmed-styles"')
    source = project_aura_122(repo, source)
    source = project_single_screen_layout(repo, source)
    # Reviewed preview lifecycle state only. No operation/access wiring is
    # projected away; the neon verifier exercises visibility/Reduce Motion.
    source = replace_once(source, "    @Environment(\\.scenePhase) private var scenePhase\n", "")
    source = replace_once(source, "    @State private var eaglePreviewVisible = false\n", "")
    # The current capability note and Apply control share the per-surface
    # renderer/Prepare admission. Project only this exact new wiring away for
    # comparisons against the pinned public view; any drift still fails here.
    source = replace_once(source, '''            prepareAdmitted: { eagleSupportAssessment().allowsPrepare },
            rendererAdmitted: {
                EagleSpringBoardEffectIdentity.supportsRenderer(
                    ProcessInfo.processInfo.operatingSystemVersion,
                    surface: selectedTarget == .island ? .island : .dock,
                    modelIdentifier: islandCompatibility.modelIdentifier
                )
            },
''', "")
    # Project only the exact new iOS 26 admission and receipt wording onto
    # the historical extraction fixture. All other UI/native code must still
    # match the pinned public and adapter baselines below.
    source = replace_once(
        source,
        "            version: version,\n            displayIsZoomed: display.isDisplayZoomed,\n"
        "            modelIdentifier: islandCompatibility.modelIdentifier",
        "            majorVersion: version.majorVersion,\n            displayIsZoomed: display.isDisplayZoomed",
    )
    source = replace_once(source, IOS26_SUCCESS_GUARD, "")
    source = replace_once(source, IOS26_UNVERIFIED_MESSAGE, "")
    source = replace_once(source, "        return resultFeedback.successMessage(\n", "        resultFeedback.successMessage(\n")
    source = replace_once(source, "        return resultFeedback.message(for: result)\n", "        resultFeedback.message(for: result)\n")
    baseline = subprocess.check_output(["git", "show", f"{ACCESS_BASELINE}:{VIEW}"], cwd=repo, text=True)
    previous_preview = subprocess.check_output(
        ["git", "show", f"{PREVIEW_BASELINE}:{VIEW}"], cwd=repo, text=True
    )
    assert declaration(previous_preview, "private var previewCard: some View") == declaration(
        baseline, "private var previewCard: some View"
    ), "Frozen Aura visual reference drifted from the access fixture"
    source = project_gallery_matched_preview(source, previous_preview)
    # Only the colour of the words changes: this notice is the one for what did not work.
    source = replace_once(
        source,
        "            // What went well comes out elsewhere, or offers a respring.\n"
        "            EagleNotifications.shared.show(title: \"Aura Studio\", message: value.message, kind: .error)\n",
        "            EagleNotifications.shared.show(title: \"Aura Studio\", message: value.message)\n",
    )
    source = restore_access_boundary(source, project_shadow_access_122((repo / ACCESS).read_text()), baseline)
    return project_previous_manager_name(source).replace("EagleLocalization.text(", "LaraL10n.text(")


def public_file():
    return subprocess.check_output(["git", "show", f"{PUBLIC}:{PUBLIC_VIEW}"], cwd=Path(__file__).resolve().parents[1], text=True)

def originals():
    return [declaration(public_file(), marker) for marker in MARKERS]

def inline_feedback(view):
    from verify_eagle_aura_completion import inline_completion
    view = inline_completion(view)
    for bridge, old in zip(BRIDGES, originals()):
        view = replace_once(view, bridge, old)
    return replace_once(view, "\n\n    " + CONTROLLER, "")

def expected_core():
    source = "\n\n    ".join(originals())
    for before, after, count in SUBSTITUTIONS:
        assert source.count(before) == count, (before, source.count(before), count)
        source = source.replace(before, after)
    return PREFIX + source + "\n}\n"

def verify_texts(view, core):
    from verify_eagle_aura_mode_policy import inline_policy
    from verify_eagle_aura_mode import BRIDGE as MODE_BRIDGE, MARKER as MODE_MARKER
    restored = replace_once(inline_policy(view), MODE_BRIDGE, declaration(public_file(), MODE_MARKER))
    assert restored == public_file(), "Unrelated UI/native/result-classification logic changed"
    assert core.count(SCOPED_RESTORE_EN) == 1 and core.count(SCOPED_RESTORE_ES) == 1, (
        "Aura Restore lost its scoped outcome wording"
    )
    assert OLD_RESTORE_EN not in core and OLD_RESTORE_ES not in core
    historical_wording = core.replace(SCOPED_RESTORE_EN, OLD_RESTORE_EN).replace(
        SCOPED_RESTORE_ES, OLD_RESTORE_ES
    )
    assert compact(historical_wording) == compact(expected_core()), "Result decision or wording changed"

def main():
    repo = Path(__file__).resolve().parents[1]
    view = read_aura_view(repo)
    core = (repo / CORE).read_text()
    verify_texts(view, core)
    visuals = (repo / VISUALS).read_text()
    verify_shared_visuals(visuals)
    for before, after in ((".foregroundStyle(.black)", ".foregroundStyle(.white)"),
                          ("height: 32 * scale)\n            Circle()", "height: 12 * scale)\n            Circle()"),
                          ("                    .accessibilityLabel(label)\n", "")):
        try:
            verify_shared_visuals(replace_once(visuals, before, after))
        except AssertionError:
            continue
        raise AssertionError("Accepted shared visual mutation " + before)
    cases = [
        (0, "islandFlag: Flag.island", "islandFlag: Flag.dock"),
        (0, "dockFlag: Flag.dock", "dockFlag: Flag.island"),
        (0, "resultFeedback.message(for: result)", "resultFeedback.message(for: 0)"),
        (0, "resultFeedback.names(for: flags)", "resultFeedback.names(for: 0)"),
        (0, "beginGate: { AuraStudioApplyGate.begin() }", "beginGate: { true }"),
        (1, "if restoring {", "if !restoring {"),
        (1, "if motionDegraded {", "if !motionDegraded {"),
        (1, "if appliedFlags != 0, let appliedMode", "if appliedFlags == 0, let appliedMode"),
        (1, "case -24:", "case -25:"),
        (1, "modeTitle(appliedMode)", '""'),
        (1, 'names.append("Dock")', 'names.append("Island")'),
        (1, "No unavailable surface was reported as active.", "All surfaces are active."),
        (1, SCOPED_RESTORE_EN, OLD_RESTORE_EN),
    ]
    for index, before, after in cases:
        texts = [view, core]
        if index == 0 and before in CONTROLLER:
            texts[0] = replace_once(view, CONTROLLER, replace_once(CONTROLLER, before, after))
        else:
            texts[index] = replace_once(texts[index], before, after)
        try:
            verify_texts(*texts)
        except AssertionError:
            continue
        raise AssertionError(f"Accepted mutation {before}")
    print(f"PASS: public Aura result decisions with scoped Restore wording; whole-screen/native reversal; {len(cases)} rejected mutations", flush=True)
    fixture = (repo / "scripts/verify_eagle_aura_result_feedback.swift").read_text()
    for name, members in (("PublicHost", originals()), ("OwnedHost", BRIDGES)):
        # Expose only these exact source methods to the comparison fixture.
        body = "\n".join(members).replace("private func", "func")
        if name == "PublicHost":
            body = replace_once(body, OLD_RESTORE_EN, SCOPED_RESTORE_EN)
            body = replace_once(body, OLD_RESTORE_ES, SCOPED_RESTORE_ES)
        fixture += "\n@MainActor struct " + name + " {\n" + body + "\n" + (CONTROLLER if name == "OwnedHost" else "") + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-aura-result-feedback-") as temporary:
        source = Path(temporary) / "Fixture.swift"; source.write_text(fixture)
        for mode in ("-Onone", "-O"):
            binary = Path(temporary) / ("debug" if mode == "-Onone" else "release")
            subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                            "-warnings-as-errors", "-parse-as-library", mode,
                            str(repo / app_source_path("EagleCore/AuraStudio/EagleAuraStudioMode.swift")),
                            str(repo / CORE), str(source), "-o", str(binary)], check=True, timeout=55)
            subprocess.run([str(binary)], check=True, timeout=90)

if __name__ == "__main__":
    main()

