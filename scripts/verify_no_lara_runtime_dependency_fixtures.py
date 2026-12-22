#!/usr/bin/env python3
"""Exercise the packaged Lara guard with nested binaries, assets, and symlinks."""

from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import verify_no_lara_runtime_dependency as guard


MACHO = b"\xcf\xfa\xed\xfe" + bytes(28)


class PackagedLaraGuardTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="eagle-lara-guard-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.app = self.root / "Eagle.app"
        self.app.mkdir()
        (self.app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": guard.CURRENT_BUNDLE_ID,
            "CFBundleExecutable": "Eagle",
        }))
        self.binary("Eagle")

    def binary(self, relative):
        path = self.app / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(MACHO)
        return path

    def test_rejects_lara_import_in_cpp_source(self):
        source_root = self.root / "EagleSources"
        source_root.mkdir()
        (source_root / "Bridge.cpp").write_text("#include <Lara/Manager.h>\n")
        with patch.object(guard, "ROOT", self.root), patch.object(guard, "SOURCES", source_root):
            with self.assertRaisesRegex(AssertionError, "Lara module import"):
                guard.verify_sources()

    def check_with_loads(self, linked_by_path=None):
        linked_by_path = linked_by_path or {}
        checked = []

        def fake_otool(command, text):
            self.assertEqual(command[:2], ["otool", "-L"])
            self.assertTrue(text)
            path = Path(command[2])
            checked.append(path.relative_to(self.app).as_posix())
            return f"{path}:\n\t{linked_by_path.get(path, '/usr/lib/libSystem.B.dylib')} (compatibility version 1.0.0)\n"

        with patch.object(guard.subprocess, "check_output", side_effect=fake_otool):
            guard.verify_app(self.app)
        return set(checked)

    def test_scans_nested_framework_extension_and_tools_but_skips_assets(self):
        self.binary("Frameworks/Neutral.framework/Neutral")
        self.binary("PlugIns/Share.appex/Share")
        self.binary("Resources/Helper")
        asset = self.app / "Resources/large.car"
        with asset.open("wb") as stream:
            stream.truncate(128 * 1024 * 1024)
        self.assertEqual(self.check_with_loads(), {
            "Eagle", "Frameworks/Neutral.framework/Neutral",
            "PlugIns/Share.appex/Share", "Resources/Helper",
        })

    def test_rejects_lara_framework_link_inside_nested_binary(self):
        framework = self.binary("Frameworks/Neutral.framework/Neutral")
        with self.assertRaisesRegex(AssertionError, "Lara dynamic load command"):
            self.check_with_loads({framework: "@rpath/Lara.framework/Lara"})

    def test_rejects_lara_dylib_link_inside_extension(self):
        extension = self.binary("PlugIns/Share.appex/Share")
        with self.assertRaisesRegex(AssertionError, "Lara dynamic load command"):
            self.check_with_loads({extension: "@rpath/libLaraKit.dylib"})

    def test_rejects_named_component_even_without_macho(self):
        (self.app / "Frameworks/LaraKit.framework").mkdir(parents=True)
        with self.assertRaisesRegex(AssertionError, "Lara component in app"):
            self.check_with_loads()

    def test_rejects_symlink_that_escapes_bundle(self):
        outside = self.root / "outside.dylib"
        outside.write_bytes(MACHO)
        (self.app / "Frameworks").mkdir()
        (self.app / "Frameworks/Hidden.dylib").symlink_to(outside)
        with self.assertRaisesRegex(AssertionError, "Bundle symlink escapes app"):
            self.check_with_loads()

    def test_rejects_symlinked_info_before_reading_it(self):
        outside = self.root / "Info.plist"
        (self.app / "Info.plist").rename(outside)
        (self.app / "Info.plist").symlink_to(outside)
        with self.assertRaisesRegex(AssertionError, "Bundle symlink escapes app"):
            self.check_with_loads()

    def test_accepts_internal_symlink_and_scans_physical_target(self):
        self.binary("Frameworks/Neutral.dylib")
        (self.app / "Frameworks/AlsoNeutral.dylib").symlink_to("Neutral.dylib")
        self.assertEqual(self.check_with_loads(), {"Eagle", "Frameworks/Neutral.dylib"})

    def test_parent_directory_name_does_not_count_as_load_command(self):
        renamed = self.root / "Lara archive" / "Eagle.app"
        renamed.parent.mkdir()
        self.app.rename(renamed)
        self.app = renamed
        self.assertEqual(self.check_with_loads(), {"Eagle"})

    def test_main_executable_must_be_macho(self):
        (self.app / "Eagle").write_bytes(b"ordinary asset")
        with self.assertRaisesRegex(AssertionError, "Expected Mach-O executable missing"):
            self.check_with_loads()

    def test_legacy_identity_requires_transfer_executable(self):
        (self.app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": guard.LEGACY_BUNDLE_ID,
            "CFBundleExecutable": "Eagle",
        }))
        with self.assertRaisesRegex(AssertionError, "main/transfer role"):
            self.check_with_loads()

    def test_accepts_export_only_bridge_identity(self):
        (self.app / "Eagle").rename(self.app / "EagleTransfer")
        (self.app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": guard.LEGACY_BUNDLE_ID,
            "CFBundleExecutable": "EagleTransfer",
        }))
        self.assertEqual(self.check_with_loads(), {"EagleTransfer"})

    def test_rejects_unrelated_bundle_identity(self):
        (self.app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "org.example.unrelated", "CFBundleExecutable": "Eagle",
        }))
        with self.assertRaisesRegex(AssertionError, "Unexpected application bundle identity"):
            self.check_with_loads()


if __name__ == "__main__":
    unittest.main()
