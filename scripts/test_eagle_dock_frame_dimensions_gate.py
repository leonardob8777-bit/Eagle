#!/usr/bin/env python3
"""Prove the Dock dimension contract rejects eager and non-equality changes."""
from pathlib import Path
import unittest

from eagle_dock_frame_dimensions_contract import verify_dimensions_source
from eagle_project_paths import app_source_path


class DockFrameDimensionGateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = (Path(__file__).resolve().parents[1] /
                      app_source_path("EagleCore/DockGallery/EagleDockGalleryFrameDimensions.swift")).read_text()

    def changed(self, old, new):
        self.assertEqual(self.source.count(old), 1)
        return self.source.replace(old, new, 1)

    def test_current_rule(self):
        verify_dimensions_source(self.source)

    def test_or_instead_of_and_rejected(self):
        with self.assertRaisesRegex(AssertionError, "equality or lazy"):
            verify_dimensions_source(self.changed("width == expectedWidth &&", "width == expectedWidth ||"))

    def test_eager_height_rejected(self):
        with self.assertRaises(AssertionError):
            verify_dimensions_source(self.changed("height: @autoclosure () -> Int?", "height: Int?"))

    def test_eager_expected_height_rejected(self):
        with self.assertRaises(AssertionError):
            verify_dimensions_source(self.changed("expectedHeight: @autoclosure () -> Int", "expectedHeight: Int"))

    def test_ui_dependency_rejected(self):
        with self.assertRaises(AssertionError):
            verify_dimensions_source(self.changed("/// The public frame-dimension equality rule", "import UIKit\n/// The public frame-dimension equality rule"))


if __name__ == "__main__":
    unittest.main()
