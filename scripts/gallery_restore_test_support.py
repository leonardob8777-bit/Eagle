"""Normalize only the separately regression-tested Gallery restore gate.

Historical extraction tests still compare all other source with their original
reference. Runtime behavior is checked by verify_gallery_restore_result.py.
"""


def normalize_restore_gate(source, surface):
    assert surface in ("Island", "Dock")
    name = surface.lower() + "Flag"
    comment = (
        "        // Restore returns zero; Apply returns verified surface flags. Requiring\n"
        "        // an Apply flag after a successful restore incorrectly safety-locks it.\n"
        if surface == "Island" else
        "        // The native restore contract returns zero rather than Apply's flags.\n"
    )
    updated = comment + (
        f"        let verifiedResult = restoring ? response.result == 0 : flags & {name} == {name}\n"
        "        guard verifiedResult else {"
    )
    previous = f"        guard flags & {name} == {name} else {{"
    if updated in source:
        assert source.count(updated) == 1
        return source.replace(updated, previous, 1)
    return source  # Original references; unexpected edits still fail their hashes.
