#!/usr/bin/env python3
"""Check Screen Time extraction with recording stubs, never system operations."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

from host_access_contract import normalize_tweaks_host, assert_tweaks_host_gate_scope
from manager_name_test_support import project_previous_manager_name

root = Path(__file__).resolve().parents[1]
reference = "e55684a"
path = app_source_path("views/tweaks/ScreenTimeView.swift")
before = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/ScreenTimeView.swift"], cwd=root, text=True)
changes = [
    ('struct ScreenTimeView: View {', 'struct ScreenTimeView: View {\n    let access: EagleScreenTimeSettingsAccess'),
    ('    private let primaryDaemonLabels = [\n        "com.apple.ScreenTimeAgent",\n        "com.apple.UsageTrackingAgent",\n    ]\n\n', ''),
    ('let labels = primaryDaemonLabels', 'let access = access'),
    ('EagleLaunchdConfigurationReader.read(labels: labels)', 'access.readConfiguration()'),
    ('EagleLaunchdConfigurationReader.fileExistence(\n                atPath: "/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist.bak"\n            )', 'access.readBackupState()'),
    ('let family = killFamilycircled\n', 'let family = killFamilycircled\n        let access = access\n'),
    ('screentime_disable(agent, usage, homed, family)', 'access.disable(agent, usage, homed, family)'),
    ('actionTargetDisabled = false\n', 'actionTargetDisabled = false\n        let access = access\n'),
    ('screentime_enable()', 'access.enable()'),
]
for old, new in changes:
    assert before.count(old) == 1, old
    before = before.replace(old, new)
before = before.replace('LaraL10n.', 'EagleLocalization.')
before = before.replace(
    'Text(EagleLocalization.text(en: "Preferences backup", es: "Copia de preferencias"))',
    'Text(access.usesLaraConfigurationFiles\n'
    '                        ? EagleLocalization.text(en: "Configuration backup", es: "Copia de configuración")\n'
    '                        : EagleLocalization.text(en: "Preferences backup", es: "Copia de preferencias"))'
).replace(
    'Text(EagleLocalization.text(\n                    en: "Uses the existing Screen Time',
    'Text(access.usesLaraConfigurationFiles ? EagleLocalization.text(\n'
    '                    en: "Lara saves and verifies the selected launchd entries with a configuration backup. It does not delete preferences or stop services. Reboot to apply the configuration.",\n'
    '                    es: "Lara guarda y verifica las entradas seleccionadas de launchd con una copia de configuración. No borra preferencias ni detiene servicios. Reinicia para aplicar la configuración."\n'
    '                ) : EagleLocalization.text(\n                    en: "Uses the existing Screen Time'
)
assert before == (root / path).read_text(), 'Screen Time UI, queue, persistence or readback changed'
path = app_source_path('views/tweaks/TweaksView.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:lara/views/tweaks/TweaksView.swift'], cwd=root, text=True)
before = before.replace('VarCleanView()', 'VarCleanView(access: .legacy(manager: mgr))')
before = before.replace('WhitelistView()', 'WhitelistView(access: .legacy(manager: mgr))')
before = before.replace('CustomView(mgr: mgr)', 'CustomView(access: .legacy(manager: mgr))')
before = before.replace("SystemColor(mgr: mgr)", "SystemColor(access: .legacy(manager: mgr))")
assert before.count('ScreenTimeView()') == 1
assert normalize_tweaks_host(before.replace('ScreenTimeView()', 'ScreenTimeView(access: .live)')) == project_previous_manager_name((root / path).read_text())
assert_tweaks_host_gate_scope((root / path).read_text())
print('PASS: screen/host parity including readback after success or failure', flush=True)

swift = r'''
import Foundation
nonisolated enum EagleLaunchdConfigurationState: Equatable {
    case configuredEnabled, configuredDisabled
    case partial(disabled: Int, total: Int)
}
nonisolated enum EagleFileExistenceState: Equatable {
    case checking, found, notFound, unavailable
}
// Synchronous fixture only; no production native implementation is linked.
nonisolated(unsafe) var labelsRead: [[String]] = []
nonisolated(unsafe) var pathsRead: [String] = []
nonisolated(unsafe) var selections: [[Bool]] = []
nonisolated(unsafe) var enableCount = 0
nonisolated(unsafe) var configuration: EagleLaunchdConfigurationState?
nonisolated(unsafe) var backup: EagleFileExistenceState = .unavailable
nonisolated(unsafe) var result = false
nonisolated enum EagleLaunchdConfigurationReader {
    static func read(labels: [String]) -> EagleLaunchdConfigurationState? {
        labelsRead.append(labels)
        return configuration
    }
    static func fileExistence(atPath path: String) -> EagleFileExistenceState {
        pathsRead.append(path)
        return backup
    }
}
nonisolated func screentime_disable(_ a: Bool, _ u: Bool, _ h: Bool, _ f: Bool) -> Bool {
    selections.append([a, u, h, f])
    return result
}
nonisolated func screentime_enable() -> Bool {
    enableCount += 1
    return result
}
@main struct Tests {
    nonisolated static func main() {
        let access = EagleScreenTimeSettingsAccess.live
        precondition(labelsRead.isEmpty && pathsRead.isEmpty && selections.isEmpty && enableCount == 0)
        precondition(access.readConfiguration() == nil)
        precondition(labelsRead == [["com.apple.ScreenTimeAgent", "com.apple.UsageTrackingAgent"]])
        for value in [EagleLaunchdConfigurationState.configuredEnabled, .configuredDisabled,
                      .partial(disabled: 1, total: 2)] {
            configuration = value
            precondition(access.readConfiguration() == value)
        }
        for value in [EagleFileExistenceState.found, .notFound, .unavailable, .checking] {
            backup = value
            precondition(access.readBackupState() == value)
        }
        precondition(pathsRead.count == 4 && pathsRead.allSatisfy {
            $0 == "/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist.bak"
        })
        precondition(selections.isEmpty && enableCount == 0)
        let readCount = labelsRead.count + pathsRead.count
        for mask in 0..<16 {
            let flags = (0..<4).map { mask & (1 << $0) != 0 }
            result = mask % 2 == 0
            precondition(access.disable(flags[0], flags[1], flags[2], flags[3]) == result)
            precondition(selections.count == mask + 1 && selections.last == flags)
        }
        for value in [false, true] {
            result = value
            precondition(access.enable() == value)
        }
        precondition(enableCount == 2 && labelsRead.count + pathsRead.count == readCount)
        let isolated = EagleScreenTimeSettingsAccess(
            readConfiguration: { nil }, readBackupState: { .notFound },
            disable: { _, _, _, _ in false }, enable: { true })
        precondition(isolated.readConfiguration() == nil && isolated.readBackupState() == .notFound)
        precondition(!isolated.disable(true, true, true, true) && isolated.enable())
        precondition(selections.count == 16 && enableCount == 2)
        print("PASS: exact targets, absent/partial readback, 16 selections, failure forwarding and no implicit writes")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-screen-time-access-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/System/EagleScreenTimeSettingsAccess.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
