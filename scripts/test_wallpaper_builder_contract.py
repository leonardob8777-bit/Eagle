#!/usr/bin/env python3
"""Prove the Eagle builder gate rejects representative unsafe regressions."""
from pathlib import Path
import unittest

from eagle_project_paths import app_source_path
from eagle_wallpaper_builder_contract import verify_builder_source


class WallpaperBuilderContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = (Path(__file__).resolve().parents[1] /
                      app_source_path("EagleServices/Wallpapers/EagleWallpaperBuilder.swift")).read_text()

    def changed(self, old, new, *, expected=1, all_occurrences=False):
        self.assertEqual(self.source.count(old), expected, "Mutation target changed")
        return self.source.replace(old, new, expected if all_occurrences else 1)

    def test_current_builder(self):
        verify_builder_source(self.source)

    def test_selected_video_must_survive_old_draft_pruning(self):
        mutant = self.changed("pruneOrphans(in: fm.temporaryDirectory, preserving: video)",
                              "pruneOrphans(in: fm.temporaryDirectory)")
        with self.assertRaisesRegex(AssertionError, "preserving: video"):
            verify_builder_source(mutant)

    def test_failed_build_must_clean_by_captured_identity(self):
        mutant = self.changed("EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)",
                              "try? fm.removeItem(at: workingRoot)", expected=3)
        with self.assertRaisesRegex(AssertionError, "removeOwnedDirectory"):
            verify_builder_source(mutant)

    def test_jpeg_must_stay_one_pixel_per_target_point(self):
        mutant = self.changed("format.scale = 1\n        format.opaque = true",
                              "format.scale = 2\n        format.opaque = true")
        with self.assertRaisesRegex(AssertionError, "format.scale = 1"):
            verify_builder_source(mutant)

    def test_video_duration_limit_must_remain(self):
        mutant = self.changed("guard duration <= maximumDuration else",
                              "guard duration <= 1000 else")
        with self.assertRaisesRegex(AssertionError, "maximumDuration"):
            verify_builder_source(mutant)

    def test_video_frame_budget_must_remain(self):
        mutant = self.changed("let frameCount = min(maximumFrames, max(2, Int(floor(duration * requestedFPS))))",
                              "let frameCount = max(2, Int(floor(duration * requestedFPS)))")
        with self.assertRaisesRegex(AssertionError, "maximumFrames"):
            verify_builder_source(mutant)

    def test_video_cancellation_must_remain_inside_frame_loop(self):
        mutant = self.changed("if isCancelled() { throw AnimatedWallpaperError.cancelled }", "")
        with self.assertRaisesRegex(AssertionError, "isCancelled"):
            verify_builder_source(mutant)

    def test_both_routes_need_lock_screen_role(self):
        mutant = self.changed('"PRPosterRoleLockScreen"', '"PRPosterRoleHomeScreen"',
                              expected=2, all_occurrences=True)
        with self.assertRaisesRegex(AssertionError, "PRPosterRoleLockScreen"):
            verify_builder_source(mutant)

    def test_opaque_provider_archive_cannot_change_silently(self):
        mutant = self.changed('providerInfoBase64 = "YnBsaXN0MDDU',
                              'providerInfoBase64 = "YnBsaXN0MDDV')
        with self.assertRaisesRegex(AssertionError, "providerInfo payload changed"):
            verify_builder_source(mutant)


if __name__ == "__main__":
    unittest.main()
