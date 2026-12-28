#!/usr/bin/env python3
"""Audit app-level provider dispatch without native engines or protected internals.

Exercise the production route admission and Laboratory reservation callback on
host stubs. For offset-editor callbacks only their new admission prefix is used;
no offset computation, native cache resolver or protection implementation runs.
"""
from pathlib import Path
import subprocess
import tempfile
from verify_eagle_core_module_build import declaration

ROOT = Path(__file__).resolve().parents[1]
manager = (ROOT / 'EagleSources/classes/EagleAccessManager.swift').read_text()
lab = (ROOT / 'EagleSources/views/app/settings/LaboratoryToolsView.swift').read_text()
editor = (ROOT / 'EagleSources/views/app/settings/OffsetManagementView.swift').read_text()
manager_property = declaration(manager, '    var canUseLegacyKernelCacheTools: Bool')
reservation = declaration(lab, '    private func reserveLegacyKernelCacheOperation()').replace('private func', 'func', 1)
gate = declaration((ROOT / 'EagleSources/funcs/fetchkcache.swift').read_text(), 'nonisolated enum EagleKernelCacheOperation')
callback_guards = []
for name in ['initoffs', 'persistoffs', 'reloadCurrentOffsets']:
    source = editor.split(f'private func {name}() {{', 1)[1]
    prefix = source.split('\n        }', 1)[0] + '\n        }'
    assert 'guard mgr.canUseLegacyKernelCacheTools else {' in prefix
    callback_guards.append(f'func {name}() {{\n' + prefix + '\n nativeCalls += 1\n}')

# Both file-import completion and fetch reserve before they dispatch a worker.
for section in [lab.split('.fileImporter(', 1)[1].split('// Applies to this sheet', 1)[0],
                lab.split('if !mgr.hasOffsets {', 1)[1].split('} label:', 1)[0]]:
    assert section.index('mgr.canUseLegacyKernelCacheTools') < section.index('reserveLegacyKernelCacheOperation()') < section.index('DispatchQueue.global')
    assert 'defer {' in section and 'EagleKernelCacheOperation.finish(cacheReservation)' in section
    assert section.count('mgr.canUseLegacyKernelCacheTools') >= 2
assert 'else if !mgr.canUseLegacyKernelCacheTools' in lab
for name in ['clearKcacheData', 'clearKcacheDataUnlocked']:
    assert 'guard mgr.canUseLegacyKernelCacheTools else { return }' in lab.split(f'private func {name}() {{', 1)[1][:120]

# File-only callers continue into manager-selected VFS/sandbox operations.
for relative in [
    'EagleServices/Files/EagleFileManagerAccess.swift',
    'EagleServices/Files/EagleVarCleanAccess.swift',
    'EagleServices/Files/EagleIconFileServices.swift',
    'EagleServices/Passcode/EaglePasscodeFileAccess.swift',
]:
    source = (ROOT / 'EagleSources' / relative).read_text()
    for forbidden in ['ds_run(', 'ds_kread', 'ds_kwrite', 'vfs_overwritefile(', 'sbx_escape(', 'apfs_mod(']:
        assert forbidden not in source, (relative, forbidden)
assert 'prepared: { manager.hasPreparedRemoteCallBackend }' in (ROOT / 'EagleSources/EagleServices/IconThemes/EagleIconRuntimeServices.swift').read_text()
backend = declaration(manager, '    var hasPreparedRemoteCallBackend: Bool')
assert 'prepareEngine.identifier == EagleLegacyDarkSwordRoute.engineID' in backend
startup = (ROOT / 'EagleSources/EagleApp.swift').read_text()
assert startup.index('if !isunsupported() {') < startup.index('init_offsets()')
unsupported = declaration((ROOT / 'EagleSources/funcs/isunsupported.swift').read_text(), 'func isunsupported()')
assert '!eagleSupportAssessment().allowsPrepare' in unsupported

fixture = r'''
import Foundation
/* GATE */
@MainActor enum EagleAccessComposition {
    static var route: EagleAccessRoute?
    static func select(for context: EagleAccessContext) -> EagleAccessRoute? { route }
}
func devicemachine() -> String { "fixture" }
func eagleSystemBuild() -> String? { "fixture-build" }
@MainActor final class Manager {
    var preparedEngineIdentifier: String?
    var messages: [String] = []
    func logmsg(_ value: String) { messages.append(value) }
    /* MANAGER_PROPERTY */
}
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
final class Alertinator {
    static let shared = Alertinator()
    var calls = 0
    func alert(title: String, body: String) { calls += 1 }
}
@MainActor final class ViewFixture {
    let mgr: Manager
    var offsetNotice: String?
    var nativeCalls = 0
    init(_ manager: Manager) { mgr = manager }
    /* RESERVATION */
    /* CALLBACK_GUARDS */
}
@main struct Checks {
    @MainActor static func main() {
        let manager = Manager()
        let view = ViewFixture(manager)
        for routeID in ["lara", "terminus", "unknown"] {
            for prepared in [nil, Optional("darksword"), Optional("lara")] {
                EagleAccessComposition.route = .init(engineID: routeID, scope: .fullPrepare)
                manager.preparedEngineIdentifier = prepared
                precondition(!manager.canUseLegacyKernelCacheTools)
                precondition(view.reserveLegacyKernelCacheOperation() == nil)
                view.initoffs(); view.persistoffs(); view.reloadCurrentOffsets()
                precondition(view.nativeCalls == 0 && view.offsetNotice != nil)
            }
        }
        EagleAccessComposition.route = nil
        precondition(!manager.canUseLegacyKernelCacheTools)
        for scope in [EagleAccessScope.fullPrepare, .kernelStageOnly] {
            EagleAccessComposition.route = .init(engineID: "darksword", scope: scope)
            for prepared in [nil, Optional("darksword")] {
                manager.preparedEngineIdentifier = prepared
                precondition(manager.canUseLegacyKernelCacheTools)
                let token = view.reserveLegacyKernelCacheOperation()!
                precondition(EagleKernelCacheOperation.owns(token))
                precondition(view.reserveLegacyKernelCacheOperation() == nil)
                precondition(EagleKernelCacheOperation.tryBegin() == nil,
                             "Prepare/cache work interleaved before the queued worker")
                EagleKernelCacheOperation.finish(token)
            }
        }
        manager.preparedEngineIdentifier = "lara"
        precondition(!manager.canUseLegacyKernelCacheTools,
                     "A foreign prepared engine borrowed DarkSword's selected route")
        view.initoffs(); view.persistoffs(); view.reloadCurrentOffsets()
        precondition(view.nativeCalls == 0)
        manager.preparedEngineIdentifier = "darksword"
        view.initoffs(); view.persistoffs(); view.reloadCurrentOffsets()
        precondition(view.nativeCalls == 3)
        let final = EagleKernelCacheOperation.tryBegin()!
        EagleKernelCacheOperation.finish(final)
        print("PASS: actual app admission/reservation and editor callback guards reject Lara/foreign/stale providers, preserve DarkSword and reserve before worker dispatch; shared file services remain selected-engine bound")
    }
}
'''
for marker, value in {'GATE': gate, 'MANAGER_PROPERTY': manager_property,
                      'RESERVATION': reservation, 'CALLBACK_GUARDS': '\n'.join(callback_guards)}.items():
    fixture = fixture.replace(f'/* {marker} */', value)
with tempfile.TemporaryDirectory(prefix='eagle-legacy-tool-dispatch-') as directory:
    p = Path(directory)
    source = p / 'Check.swift'
    source.write_text(fixture)
    binary = p / 'verify'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library',
                    '-default-isolation', 'MainActor', '-strict-concurrency=complete', '-warnings-as-errors',
                    str(ROOT / 'EagleSources/EagleCore/Access/EagleAccessRoute.swift'),
                    str(ROOT / 'EagleSources/EagleCore/Access/EagleLegacyEngineToolAdmission.swift'),
                    str(source), '-o', str(binary)], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=15)
