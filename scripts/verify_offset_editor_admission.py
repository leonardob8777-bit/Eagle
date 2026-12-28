#!/usr/bin/env python3
"""Exercise the actual offset editor methods with the shared native admission gate."""

from pathlib import Path
import re
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/views/app/settings/OffsetManagementView.swift").read_text()
GATE = declaration(
    (ROOT / "EagleSources/funcs/fetchkcache.swift").read_text(),
    "nonisolated enum EagleKernelCacheOperation",
)


def method(marker: str) -> str:
    return declaration(SOURCE, marker).replace("private func ", "func ", 1)


setters = re.findall(r'setoffs(32|64)\("([^"]+)"\) \{ (\w+) = \$0 \}', SOURCE)
offset_array = SOURCE.split("private let offsets = [", 1)[1].split("\n    ]", 1)[0]
listed = re.findall(r'"([^"]+)"', offset_array)
assert len(setters) == len(listed) == len(set(listed)), (len(setters), len(listed))
assert {name for _, name, _ in setters} == set(listed)
assert len({symbol for _, _, symbol in setters}) == len(setters)
assert SOURCE.count("EagleKernelCacheOperation.tryRun") == 2
native_offsets = (ROOT / "EagleSources/kexploit/offsets.m").read_text()
for bits, name, symbol in setters:
    if name != "t1sz_boot":
        assert f"OFFSET{bits}({symbol})" in native_offsets, (name, symbol)
assert 'offkey("t1sz_boot")' in native_offsets

globals_source = "\n".join(
    f"var {symbol}: UInt{bits} = {0x11 if name == 't1sz_boot' else 0x10}"
    for bits, name, symbol in setters
)
saved_entries = ",\n        ".join(
    f'"offset.{name}": NSNumber(value: UInt64({symbol}))'
    for _, name, symbol in setters
)
fixture = r'''
import Foundation

/* ACTUAL_GATE */
/* GLOBALS */
var pac_mask: UInt64 = 0
var saveCount = 0
var savedOffsets: [String: NSNumber] = [:]
var savedIdentity: String?
var buildAvailable = true
var readbackAvailable = true
func devicemachine() -> String { "iPhone17,3" }
func eagleSystemBuild() -> String? { buildAvailable ? "22F76" : nil }
func savealloffsets() {
    saveCount += 1
    if readbackAvailable {
        savedOffsets = [
        /* SAVED_ENTRIES */
        ]
        savedIdentity = "iPhone17,3/22F76"
    }
}
func EagleEnginePreferenceString(_ defaults: UserDefaults, _ key: String) -> String? {
    key == "offset.runtime_identity" ? savedIdentity : nil
}
func EagleEnginePreferenceValue(_ defaults: UserDefaults, _ key: String) -> Any? {
    savedOffsets[key]
}
func hex(_ value: UInt32) -> String { String(format: "0x%x", value) }
func hex(_ value: UInt64) -> String { String(format: "0x%llx", value) }
enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}

@MainActor final class EditorManager {
    var canUseLegacyKernelCacheTools = true
}
@MainActor final class OffsetFixture {
    let mgr = EditorManager()
    var editable: [String: String] = [:]
    var originalEditable: [String: String] = [:]
    var loaded = false
    var offsetNotice: String?
    var offsetConflict = false
    let offsets = /* OFFSET_NAMES */
    enum SaveOutcome { case saved, conflict, identityUnavailable, readbackFailed }

/* ACTUAL_METHODS */
}

@main struct Checks {
    @MainActor static func main() {
        let editor = OffsetFixture()
        editor.mgr.canUseLegacyKernelCacheTools = false
        editor.initoffs()
        editor.persistoffs()
        editor.reloadCurrentOffsets()
        precondition(!editor.loaded && saveCount == 0 && editor.offsetNotice != nil,
                     "A foreign provider reached the legacy editor callbacks")
        editor.mgr.canUseLegacyKernelCacheTools = true
        let initialOwner = EagleKernelCacheOperation.tryBegin()!
        editor.initoffs()
        precondition(!editor.loaded && editor.offsetNotice != nil,
                     "Busy initialization read native globals")
        EagleKernelCacheOperation.finish(initialOwner)
        editor.initoffs()
        precondition(editor.loaded && editor.offsetNotice == nil)
        precondition(editor.editable["off_proc_p_pid"] == "0x10")

        editor.editable["off_proc_p_pid"] = "0x20"
        _ = EagleKernelCacheOperation.tryRun { off_task_map = 0xaa }
        editor.persistoffs()
        precondition(off_proc_p_pid == 0x20 && off_task_map == 0xaa && saveCount == 1,
                     "Saving one edit overwrote a newer unrelated offset")

        editor.editable["off_proc_p_pid"] = "0x30"
        let busyOwner = EagleKernelCacheOperation.tryBegin()!
        editor.persistoffs()
        precondition(off_proc_p_pid == 0x20 && saveCount == 1 &&
                     editor.editable["off_proc_p_pid"] == "0x30" && editor.offsetNotice != nil,
                     "Busy save discarded an edit or wrote while native work ran")
        EagleKernelCacheOperation.finish(busyOwner)
        editor.persistoffs()
        precondition(off_proc_p_pid == 0x30 && saveCount == 2 && editor.offsetNotice == nil)

        editor.editable["t1sz_boot"] = "0x80"
        editor.persistoffs()
        precondition(t1sz_boot == 0x11 && saveCount == 2 && editor.offsetNotice != nil,
                     "Invalid t1sz changed native state")

        editor.editable["t1sz_boot"] = "0x11"
        editor.editable["off_proc_p_pid"] = "0x40"
        _ = EagleKernelCacheOperation.tryRun { off_proc_p_pid = 0x50 }
        editor.persistoffs()
        precondition(off_proc_p_pid == 0x50 && saveCount == 2 && editor.offsetConflict &&
                     editor.editable["off_proc_p_pid"] == "0x40",
                     "Same-key native update was overwritten or user text lost")
        let conflictOwner = EagleKernelCacheOperation.tryBegin()!
        editor.reloadCurrentOffsets()
        precondition(editor.offsetConflict && editor.editable["off_proc_p_pid"] == "0x40",
                     "Busy reload discarded conflict text")
        EagleKernelCacheOperation.finish(conflictOwner)
        editor.reloadCurrentOffsets()
        precondition(!editor.offsetConflict && editor.editable["off_proc_p_pid"] == "0x50")

        editor.editable["off_proc_p_pid"] = "0x60"
        buildAvailable = false
        editor.persistoffs()
        precondition(off_proc_p_pid == 0x50 && saveCount == 2 && editor.offsetNotice != nil,
                     "Missing runtime identity modified native or stored offsets")
        buildAvailable = true
        editor.persistoffs()
        precondition(off_proc_p_pid == 0x60 && saveCount == 3)

        editor.editable["off_proc_p_pid"] = "0x70"
        readbackAvailable = false
        editor.persistoffs()
        precondition(off_proc_p_pid == 0x70 && saveCount == 4 && editor.offsetNotice != nil &&
                     editor.originalEditable["off_proc_p_pid"] == "0x60",
                     "Failed preference readback was presented as saved")
        readbackAvailable = true
        editor.persistoffs()
        precondition(off_proc_p_pid == 0x70 && saveCount == 5 && editor.offsetNotice == nil)
        print("PASS: busy and same-key conflicts, changed-only save, identity/readback, retry")
    }
}
'''

fixture = fixture.replace("/* ACTUAL_GATE */", GATE)
fixture = fixture.replace("/* GLOBALS */", globals_source)
fixture = fixture.replace("/* SAVED_ENTRIES */", saved_entries)
fixture = fixture.replace("/* OFFSET_NAMES */", str(listed).replace("'", '"'))
fixture = fixture.replace(
    "/* ACTUAL_METHODS */",
    "\n\n".join(method(f"private func {name}(") for name in
                  ("persistoffs", "initoffs", "reloadCurrentOffsets",
                   "currentOffsetsSnapshot", "applyoffs")),
)

with tempfile.TemporaryDirectory(prefix="eagle-offset-editor-admission-") as folder:
    source = Path(folder) / "Check.swift"
    binary = Path(folder) / "check"
    source.write_text(fixture)
    subprocess.run(
        ["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
         str(source), "-o", str(binary)],
        check=True, timeout=90,
    )
    subprocess.run([str(binary)], check=True, timeout=15)
