#!/usr/bin/env python3
"""Prove the history-independent writer gate rejects unsafe source mutations."""
from pathlib import Path
import unittest

from verify_posterboard_safety import WRITER_PATH, verify_writer_structure


class WriterGateMutations(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.writer = (Path(__file__).resolve().parents[1] / WRITER_PATH).read_text()

    def changed(self, old, new):
        self.assertEqual(self.writer.count(old), 1, "Mutation target must be unique")
        return self.writer.replace(old, new, 1)

    def test_current_writer_passes(self):
        verify_writer_structure(self.writer)

    def test_missing_collision_check_is_rejected(self):
        mutant = self.changed("        try rejectExistingDestination(destination)\n", "")
        with self.assertRaisesRegex(AssertionError, "rejectExistingDestination"):
            verify_writer_structure(mutant)

    def test_dangling_symlink_blind_collision_check_is_rejected(self):
        mutant = self.changed("lstat($0, &state)", "stat($0, &state)")
        with self.assertRaisesRegex(AssertionError, "lstat"):
            verify_writer_structure(mutant)

    def test_unconditional_failed_import_cleanup_is_rejected(self):
        mutant = self.changed("if importAttempted && !importCompleted && canVerify {",
                              "if !importCompleted {")
        with self.assertRaisesRegex(AssertionError, "importAttempted"):
            verify_writer_structure(mutant)

    def test_saved_route_readback_claim_is_rejected(self):
        mutant = self.changed("canVerify: false", "canVerify: true")
        with self.assertRaisesRegex(AssertionError, "canVerify: false"):
            verify_writer_structure(mutant)


if __name__ == "__main__":
    unittest.main()
