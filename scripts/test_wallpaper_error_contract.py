#!/usr/bin/env python3
"""Mutations that the wallpaper error contract must reject."""
from pathlib import Path
import unittest

from eagle_project_paths import app_source_path
from eagle_wallpaper_error_contract import verify_error_source


class WallpaperErrorContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = (Path(__file__).resolve().parents[1] /
                      app_source_path("EagleCore/Wallpapers/EagleAnimatedWallpaperError.swift")).read_text()

    def changed(self, old, new):
        self.assertEqual(self.source.count(old), 1, "Mutation target must be unique")
        return self.source.replace(old, new, 1)

    def test_current_error_source(self):
        verify_error_source(self.source)

    def test_false_no_change_claim_is_rejected(self):
        mutant = self.changed(
            "Eagle could not confirm whether the system collection changed. Check it before trying again.",
            "The existing collection was not changed.",
        )
        with self.assertRaisesRegex(AssertionError, "uncertain installation"):
            verify_error_source(mutant)

    def test_missing_localization_is_rejected(self):
        mutant = self.changed('case .cancelled:\n            return EagleLocalization.text(',
                              'case .cancelled:\n            return fallbackText(')
        with self.assertRaisesRegex(AssertionError, "Every wallpaper error"):
            verify_error_source(mutant)

    def test_missing_case_is_rejected(self):
        mutant = self.changed("    case invalidDescriptor\n", "")
        with self.assertRaisesRegex(AssertionError, "error cases"):
            verify_error_source(mutant)


if __name__ == "__main__":
    unittest.main()
