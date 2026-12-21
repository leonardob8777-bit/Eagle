"""Current Eagle Passcode screen contract for cache resolution before mutation."""

from verify_eagle_core_module_build import declaration


RESOLVER = "guard let basePath = EaglePasscodeTelephonyCache.resolve(record: access.record) else {"
RESTORE_RESOLVER = "guard let basePath = access.restoreCachePath(record: access.record) else {"


def ordered(source, *parts):
    position = 0
    for part in parts:
        found = source.find(part, position)
        assert found >= 0, f"Missing or reordered Passcode operation: {part}"
        position = found + len(part)


def verify_screen_wiring(screen):
    """Apply stays strict; Restore may reuse one verified recovery cache."""
    assert "telephonyOptions" not in screen
    assert "resolveTelephonyBasePath" not in screen
    assert "TelephonyUI-" not in screen, "The screen must not guess a cache generation"
    assert screen.count("EaglePasscodeTelephonyCache.resolve(") == 1
    assert screen.count("access.restoreCachePath(record: access.record)") == 1

    apply = declaration(screen, "    func applyTheme()")
    restore = declaration(screen, "    func restoreTheme()")
    for name, operation, resolver in (("Apply", apply, RESOLVER),
                                      ("Restore", restore, RESTORE_RESOLVER)):
        assert operation.count(resolver) == 1, f"{name} must resolve the cache once"
        ordered(operation, "guard access.isReady else", "EaglePasscodeOperationGate.shared.begin()",
                "DispatchQueue.global(qos: .userInitiated).async {", resolver)
        denied = declaration(operation, resolver)
        assert "showStatus(" in denied and "return" in denied, (
            f"{name} must stop when the cache cannot be identified"
        )

    ordered(apply, RESOLVER, "let targets = access.isAlternativeSelected",
            "EaglePasscodeTargets.discoverBounded(at: basePath)",
            "EaglePasscodeTargets.discover(at: basePath)", "guard let targets else {",
            "passcodeThemeManager.preflightFirstBackups(targetPaths: selectedPaths)",
            "passcodeThemeManager.applyImage(", "expectedCurrent: preflightSnapshots[path]")
    ordered(restore, RESTORE_RESOLVER, "access.acceptsCache(basePath, forRestore: true)",
            "EaglePasscodeTargets.discoverBounded(",
            "recoverableEmpty: { passcodeThemeManager.canRecoverEmptyTarget($0) }",
            "passcodeThemeManager.restoreAll(basePath: basePath, verifiedTargets: verifiedTargets)")
