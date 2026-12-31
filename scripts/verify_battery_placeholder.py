#!/usr/bin/env python3
"""Verify retired Battery routing and contextual Aura titles without native calls."""
from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration
from verify_eagle_aura_surface_picker import recording_battery_source

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'EagleSources'
view = (APP / 'views/new/AuraStudioView.swift').read_text()
home = (APP / 'views/new/EagleHomeView.swift').read_text()
picker = (APP / 'EagleAdapters/AuraStudio/EagleAuraStudioSurfacePicker.swift').read_text()

# The row uses the existing lock glyph and muted badge, with no executable UI.
assert home.index('NavigationLink(destination: dockGalleryDestination') < home.index('lockedToolRow(for: .battery)') < home.index('NavigationLink(destination: hideSurfacesDestination')
locked = declaration(home, 'private func lockedToolRow(')
assert 'icon: .lock' in locked and 'badgeIsMuted: true' in locked and 'showsDisclosureIndicator: false' in locked
for forbidden in ['Button', 'NavigationLink', 'onTapGesture', 'onAppear', 'Task', 'prepare', 'apply', 'restore']:
    assert forbidden not in locked, forbidden
search = declaration(home, 'private func searchResult(')
assert search.index('if route.isPermanentlyLocked') < search.index('NavigationLink')
assert 'lockedToolRow(for: route)' in search
assert 'case .battery:\n            EmptyView()' in declaration(home, 'private func toolDestination(')
assert 'BatteryAuraView(' not in view and 'editingBattery' not in picker
assert view.count('dismissRetiredBatteryEditor()') == 2
assert 'Text(modeTitle(mode, for: selectedTarget)).tag(mode)' in view
assert 'modeTitle: { modeTitle(mode(for: $0), for: $0) }' in view
assert 'modeTitle: { modeTitle(selectedMode, for: selectedTarget) }' in view
assert view.count(r'\(modeTitle(selectedMode, for: selectedTarget))') == 2
assert 'modeTitle: { modeTitle($0, for: target) }' in view
assert view.count('modeTitle: { modeTitle($0, for: selectedTarget) }') == 2
print('PASS: Battery is directly after Dock Gallery, static and permanently locked in list/search; no Battery editor route; contextual titles reach picker/preview/Apply/status/accessibility', flush=True)

migration = declaration(view, 'private func dismissRetiredBatteryEditor()').replace('private func', 'func', 1)
titles = declaration(view, 'private func modeTitle(_ mode:').replace('private func', 'func', 1)
extension = declaration(view, 'private extension EagleAuraStudioMode')
fixture = r'''
import Foundation

typealias AuraStudioMode = EagleAuraStudioMode
typealias AuraStudioTarget = EagleAuraStudioTarget
MODE_EXTENSION
@MainActor final class Editor {
    var editingBattery = false, editingIcons = false
    var selectedTarget = AuraStudioTarget.island
    let activeProfiles = [1: 37, 2: 40]
    MIGRATION
    TITLES
}
@main struct Checks {
    @MainActor static func main() {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        EagleLocalization.chineseText = EagleChineseText.translate
        EagleLocalization.russianText = EagleRussianText.translate
        EagleLocalization.vietnameseText = EagleVietnameseText.translate
        var migrations = 0, names = 0, searches = 0
        for battery in [false, true] { for icons in [false, true] { for target in AuraStudioTarget.allCases {
            let editor = Editor()
            editor.editingBattery = battery; editor.editingIcons = icons; editor.selectedTarget = target
            let profiles = editor.activeProfiles
            editor.dismissRetiredBatteryEditor()
            precondition(!editor.editingBattery)
            precondition(editor.editingIcons == (battery ? false : icons))
            precondition(editor.selectedTarget == (battery ? .dock : target))
            precondition(editor.activeProfiles == profiles)
            editor.dismissRetiredBatteryEditor()
            precondition(editor.selectedTarget == (battery ? .dock : target) && editor.activeProfiles == profiles)
            migrations += 1
        } } }
        for language in EagleLanguage.allCases {
            defaults.setVolatileDomain([EagleLanguage.storageKey: language.rawValue], forName: UserDefaults.argumentDomain)
            let editor = Editor()
            let island = editor.modeTitle(.glow, for: .island)
            let dock = editor.modeTitle(.glow, for: .dock)
            precondition(island == EagleLocalization.text(en: "Island Glow", es: "Brillo de Island"))
            precondition(dock == EagleLocalization.text(en: "Dock Glow", es: "Brillo del Dock"))
            precondition(island != dock && island != AuraStudioMode.glow.title && dock != AuraStudioMode.glow.title)
            for mode in AuraStudioMode.allCases where mode != .glow {
                precondition(editor.modeTitle(mode, for: .island) == mode.title && editor.modeTitle(mode, for: .dock) == mode.title)
                names += 2
            }
            let route = EagleHomeToolRoute.battery
            for advanced in [false, true] {
                let results = EagleHomeToolRoute.search(route.title, includesAdvancedSettings: advanced)
                precondition(results.contains(route) && results.filter { $0 == route }.count == 1)
                precondition(route.isPermanentlyLocked)
                searches += 1
            }
            precondition(EagleHomeToolRoute.allCases.filter(\.isPermanentlyLocked) == [.battery])
            precondition(!route.subtitle.isEmpty)
            names += 2
        }
        let expected = [1,2,3,4,8,9,10,11,12,13,14,37,38,39,40]
        precondition(AuraStudioMode.allCases.map(\.rawValue) == expected)
        print("PASS: \(migrations) idempotent saved-editor migrations, \(names) contextual/unchanged style labels, \(searches) translated locked searches; raw mode IDs unchanged")
    }
}
'''.replace('MODE_EXTENSION', extension).replace('MIGRATION', migration).replace('TITLES', titles)
with tempfile.TemporaryDirectory(prefix='eagle-battery-placeholder-') as temporary:
    folder = Path(temporary)
    source = folder / 'Checks.swift'; source.write_text(fixture)
    binary = folder / 'checks'
    inputs = [
        'EagleCore/Localization/EagleLocalization.swift',
        'EagleCore/Home/EagleHomeToolRoute.swift',
        'EagleCore/AuraStudio/EagleAuraStudioTarget.swift',
        'EagleCore/AuraStudio/EagleAuraStudioMode.swift',
        'config/EagleChineseText.swift', 'config/EagleRussianText.swift', 'config/EagleVietnameseText.swift',
    ]
    subprocess.run(['xcrun','swiftc','-swift-version','6','-strict-concurrency=complete',
                    '-warnings-as-errors','-parse-as-library',*[str(APP / p) for p in inputs],str(source),'-o',str(binary)],check=True,timeout=60)
    subprocess.run([str(binary)],check=True,timeout=30)
    recording = (ROOT / 'scripts/verify_eagle_aura_surface_picker.swift').read_text().split('@main struct Runner {')[0]
    recording += '\n' + recording_battery_source(picker)
    recording += '\n' + (ROOT / 'scripts/verify_eagle_aura_surface_picker_battery.swift').read_text()
    source.write_text(recording)
    subprocess.run(['xcrun','swiftc','-swift-version','6','-strict-concurrency=complete',
                    '-warnings-as-errors','-parse-as-library',str(APP / inputs[2]),str(source),'-o',str(binary)],check=True,timeout=60)
    subprocess.run([str(binary)],check=True,timeout=30)
