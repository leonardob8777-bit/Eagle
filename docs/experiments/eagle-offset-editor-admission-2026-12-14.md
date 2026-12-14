# Manual offset editor admission — 2026-12-14

The offset editor reads and writes the same C globals used by Prepare, XPF,
VFS and sandbox. It now acquires `EagleKernelCacheOperation` for its initial
snapshot and for each save. If native work owns the table, the editor shows a
Retry action and keeps the user's text. It does not show zero placeholders as
editable values while the initial snapshot is unavailable.

The editor saves only fields changed relative to its initial snapshot. A
native stage can update other fields between opening the editor and saving;
those fields are no longer overwritten with old screen values. It also
compares every edited field with the current global while holding the gate.
If the same field changed, the user's text stays visible and the screen offers
an explicit reload that discards those edits. Retry does not overwrite the
newer native value. The save validates hexadecimal widths before changing any global, and requires
`t1sz_boot` in `1...63` so the PAC mask cannot retain an unrelated value.
`savealloffsets()` runs inside the same reservation as the changed field
writes. Eagle checks the device/build identity and reads back the changed
preference values before reporting a successful save. This readback covers the
current preference state; it cannot prove a durable disk write after a sudden
process or device failure.

`scripts/verify_offset_editor_admission.py` compiles the actual editor methods
and the actual gate with generated global stand-ins. It checks busy load,
busy save and retry, preservation of a newer unedited field, and invalid
`t1sz_boot`, same-key conflict, missing identity and failed preference
readback. This is a concurrency regression test, not a device-side proof
that a manually supplied offset is correct for any kernel build.
