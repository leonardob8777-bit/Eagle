#!/usr/bin/env python3
"""Verify the OTA boundary with recording native stubs; never change host OTA."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

from host_access_contract import normalize_tweaks_host
from manager_name_test_support import project_previous_manager_name

root = Path(__file__).resolve().parents[1]
reference = "e5aa4ac"
path = app_source_path("views/tweaks/OTAView.swift")
before = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/OTAView.swift"], cwd=root, text=True)
changes = [
    ("struct OTAView: View {", "struct OTAView: View {\n    let access: EagleOTASettingsAccess"),
    ('    private let daemonLabels = [\n        "com.apple.mobile.softwareupdated",\n        "com.apple.OTATaskingAgent",\n        "com.apple.softwareupdateservicesd",\n        "com.apple.mobile.NRDUpdated",\n    ]\n\n', ''),
    ('let labels = daemonLabels', 'let access = access'),
    ('EagleLaunchdConfigurationReader.read(labels: labels)', 'access.readConfiguration()'),
    ('actionTargetDisabled = disabled\n', 'actionTargetDisabled = disabled\n        let access = access\n'),
    ('ota_set_disabled(disabled)', 'access.setDisabled(disabled)'),
]
for old, new in changes:
    assert before.count(old) == 1, old
    before = before.replace(old, new)
before = before.replace('LaraL10n.', 'EagleLocalization.')
before = before.replace(
    'Text(EagleLocalization.text(\n                    en: "Changes launchd',
    'Text(access.usesLaraConfigurationFiles ? EagleLocalization.text(\n'
    '                    en: "Lara saves and verifies only the four OTA launchd entries, with an original configuration backup. It does not stop running services. Reboot to apply the configuration.",\n'
    '                    es: "Lara guarda y verifica sólo las cuatro entradas OTA de launchd, con una copia de la configuración original. No detiene servicios en ejecución. Reinicia para aplicar la configuración."\n'
    '                ) : EagleLocalization.text(\n                    en: "Changes launchd'
)
assert before == (root / path).read_text(), "OTA queue, state, readback or presentation changed"
path = app_source_path("views/tweaks/TweaksView.swift")
before = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/TweaksView.swift"], cwd=root, text=True)
before = before.replace('VarCleanView()', 'VarCleanView(access: .legacy(manager: mgr))')
before = before.replace('WhitelistView()', 'WhitelistView(access: .legacy(manager: mgr))')
before = before.replace('CustomView(mgr: mgr)', 'CustomView(access: .legacy(manager: mgr))')
before = before.replace("SystemColor(mgr: mgr)", "SystemColor(access: .legacy(manager: mgr))")
assert before.count('OTAView()') == 1
before = before.replace('ScreenTimeView()', 'ScreenTimeView(access: .live)')
assert normalize_tweaks_host(before.replace('OTAView()', 'OTAView(access: .live)')) == project_previous_manager_name((root / path).read_text())
print("PASS: OTA screen and host parity outside access substitutions", flush=True)

swift = r'''
import Foundation
nonisolated enum EagleLaunchdConfigurationState: Equatable {
    case configuredEnabled, configuredDisabled
    case partial(disabled: Int, total: Int)
}
// The fixture is synchronous. No production native code or system file is used.
nonisolated(unsafe) var writes: [Bool] = []
nonisolated(unsafe) var reads: [[String]] = []
nonisolated(unsafe) var writeResult = false
nonisolated(unsafe) var readResult: EagleLaunchdConfigurationState?
nonisolated func ota_set_disabled(_ disabled: Bool) -> Bool {
    writes.append(disabled)
    return writeResult
}
nonisolated enum EagleLaunchdConfigurationReader {
    static func read(labels: [String]) -> EagleLaunchdConfigurationState? {
        reads.append(labels)
        return readResult
    }
}
@main struct Tests {
    nonisolated static func main() {
        let access = EagleOTASettingsAccess.live
        precondition(reads.isEmpty && writes.isEmpty)
        precondition(access.readConfiguration() == nil)
        precondition(writes.isEmpty)
        precondition(reads == [["com.apple.mobile.softwareupdated", "com.apple.OTATaskingAgent",
                               "com.apple.softwareupdateservicesd", "com.apple.mobile.NRDUpdated"]])
        for state in [EagleLaunchdConfigurationState.configuredEnabled, .configuredDisabled,
                      .partial(disabled: 2, total: 4)] {
            readResult = state
            precondition(access.readConfiguration() == state)
        }
        let count = reads.count
        precondition(!access.setDisabled(true))
        writeResult = true
        precondition(access.setDisabled(false))
        precondition(writes == [true, false] && reads.count == count)
        let independent = EagleOTASettingsAccess(readConfiguration: { nil }, setDisabled: { !$0 })
        precondition(independent.readConfiguration() == nil && independent.setDisabled(false))
        precondition(writes == [true, false] && reads.count == count)
        print("PASS: no implicit action, exact labels, unavailable/partial states, failure forwarding and isolated injection")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-ota-access-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/System/EagleOTASettingsAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
