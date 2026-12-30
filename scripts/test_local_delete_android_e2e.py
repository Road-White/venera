import os
import unittest
import xml.etree.ElementTree as ET
from unittest.mock import patch

import local_delete_android_e2e as probe


class GuardTests(unittest.TestCase):
    @patch.dict(os.environ, {}, clear=True)
    @patch.object(probe, "adb")
    def test_outside_ci_never_touches_adb(self, adb):
        with self.assertRaises(AssertionError):
            probe.require_disposable()
        adb.assert_not_called()

    @patch.dict(os.environ, GITHUB_ACTIONS="true", RUNNER_ENVIRONMENT="github-hosted")
    @patch.object(probe, "adb")
    def test_rejects_physical_and_wrong_avd(self, adb):
        adb.return_value = b"0\n"
        with self.assertRaisesRegex(AssertionError, "qemu"):
            probe.require_disposable()
        adb.side_effect = [b"1", b"35", b"x86_64", b"personal\nOK"]
        with self.assertRaisesRegex(AssertionError, "AVD"):
            probe.require_disposable()

    def test_header_stays_above_covers(self):
        node = ET.fromstring('<node content-desc="Local&#10;3" bounds="[23,647][1057,1277]"/>')
        x, y = map(int, probe.local_header(node))
        self.assertTrue(23 < x < 1057 and 647 < y < 794)

    def test_only_exact_documentsui_grant(self):
        def dialog(name, package="com.google.android.documentsui"):
            return ET.fromstring(f'<hierarchy><node package="{package}" '
                                 f'text="Allow venera to access files in {name}?"/>'
                                 f'<node package="{package}" text="ALLOW"/></hierarchy>')
        self.assertIsNotNone(probe.grant_target(dialog("S123"), "S123"))
        for wrong in ["Downloads", "S1234", "S123.old", "other-S123"]:
            self.assertIsNone(probe.grant_target(dialog(wrong), "S123"))
        self.assertIsNone(probe.grant_target(dialog("S123", "other.app"), "S123"))

    @patch.object(probe, "adb")
    @patch.object(probe, "app")
    def test_ambiguous_checkbox_aborts(self, app, adb):
        app.return_value = ET.fromstring('<node checked="false" checkable="true"/>')
        with self.assertRaises(AssertionError):
            probe.checkbox(None, "disk", probe.DISK, True)
        adb.assert_not_called()
