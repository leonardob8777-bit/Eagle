#!/usr/bin/env python3
"""Mutations that the current Passcode cache wiring check must reject."""

from pathlib import Path
import unittest

from eagle_project_paths import app_source_path
from eagle_passcode_cache_wiring_contract import RESOLVER, verify_screen_wiring


class PasscodeCacheWiringTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = Path(__file__).resolve().parents[1]
        cls.screen = (root / app_source_path("views/tweaks/passcode/PasscodeView.swift")).read_text()

    def changed_once(self, old, new):
        self.assertEqual(self.screen.count(old), 1, "Mutation target must be unique")
        return self.screen.replace(old, new, 1)

    def test_current_apply_and_restore(self):
        verify_screen_wiring(self.screen)

    def test_missing_restore_resolver_is_rejected(self):
        position = self.screen.index("    func restoreTheme()")
        changed = self.screen[:position] + self.screen[position:].replace(
            RESOLVER, "guard let basePath = stalePath() else {", 1
        )
        with self.assertRaises(AssertionError):
            verify_screen_wiring(changed)

    def test_restore_must_use_resolved_path(self):
        changed = self.changed_once(
            "passcodeThemeManager.restoreAll(basePath: basePath, verifiedTargets: verifiedTargets)",
            'passcodeThemeManager.restoreAll(basePath: "/tmp", verifiedTargets: verifiedTargets)',
        )
        with self.assertRaises(AssertionError):
            verify_screen_wiring(changed)

    def test_apply_requires_backup_preflight(self):
        changed = self.changed_once(
            "passcodeThemeManager.preflightFirstBackups(targetPaths: selectedPaths)",
            "passcodeThemeManager.skipBackups(targetPaths: selectedPaths)",
        )
        with self.assertRaises(AssertionError):
            verify_screen_wiring(changed)

    def test_screen_must_not_guess_generation(self):
        with self.assertRaises(AssertionError):
            verify_screen_wiring(self.screen + '\nlet otherCache = "TelephonyUI-16"\n')


if __name__ == "__main__":
    unittest.main()
