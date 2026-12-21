"""Current Eagle Passcode screen contract for cache resolution before mutation."""

from verify_eagle_core_module_build import declaration


RESOLVER = "guard let basePath = EaglePasscodeTelephonyCache.resolve(record: access.record) else {"


def ordered(source, *parts):
    position = 0
    for part in parts:
        found = source.find(part, position)
        assert found >= 0, f"Missing or reordered Passcode operation: {part}"
        position = found + len(part)


def verify_screen_wiring(screen):
    """Both Apply and Restore must resolve the same bounded TelephonyUI cache."""
    assert "telephonyOptions" not in screen
    assert "resolveTelephonyBasePath" not in screen
    assert "TelephonyUI-" not in screen, "The screen must not guess a cache generation"
    assert screen.count("EaglePasscodeTelephonyCache.resolve(") == 2

    apply = declaration(screen, "    func applyTheme()")
    restore = declaration(screen, "    func restoreTheme()")
    for name, operation in (("Apply", apply), ("Restore", restore)):
        assert operation.count(RESOLVER) == 1, f"{name} must resolve the cache once"
        ordered(operation, "guard access.isReady else", "EaglePasscodeOperationGate.shared.begin()",
                "DispatchQueue.global(qos: .userInitiated).async {", RESOLVER)
        denied = declaration(operation, RESOLVER)
        assert "showStatus(" in denied and "return" in denied, (
            f"{name} must stop when the cache cannot be identified"
        )

    ordered(apply, RESOLVER, "let targets = access.isAlternativeSelected",
            "EaglePasscodeTargets.discoverBounded(at: basePath)",
            "EaglePasscodeTargets.discover(at: basePath)", "guard let targets else {",
            "passcodeThemeManager.preflightFirstBackups(targetPaths: selectedPaths)",
            "passcodeThemeManager.applyImage(data: imageData, to: path)")
    ordered(restore, RESOLVER, "EaglePasscodeTargets.discoverBounded(at: basePath)",
            "passcodeThemeManager.restoreAll(basePath: basePath, verifiedTargets: verifiedTargets)")
