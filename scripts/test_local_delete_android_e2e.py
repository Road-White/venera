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
                                 f'<node package="{package}" text="ALLOW" enabled="true" bounds="[1,1][9,9]" resource-id="android:id/button1"/></hierarchy>')
        self.assertIsNotNone(probe.grant_target(dialog("S123abc"), "S123abc"))
        for wrong in ["Download/S123abc", "S123abc or Download", "Downloads", "S123abc4", "S123abc.old", "other-S123abc"]:
            self.assertIsNone(probe.grant_target(dialog(wrong), "S123abc"))
        self.assertIsNone(probe.grant_target(dialog("S123abc", "other.app"), "S123abc"))

    @patch.object(probe, "adb")
    @patch.object(probe, "app")
    def test_ambiguous_checkbox_aborts(self, app, adb):
        app.return_value = ET.fromstring('<node checked="false" checkable="true"/>')
        with self.assertRaises(AssertionError):
            probe.checkbox(None, "disk", probe.DISK, True)
        adb.assert_not_called()

    def test_documentsui_path_is_exact_and_unique(self):
        pkg = "com.google.android.documentsui"
        name = "S123abc"

        def screen(path, title, copies=1):
            tree = ET.Element("hierarchy")

            def node(parent, rid, text):
                return ET.SubElement(parent, "node", {"package": pkg, "resource-id": rid,
                    "enabled": "true", "bounds": "[1,1][90,90]", "text": text})

            for label in path:
                node(tree, pkg + ":id/breadcrumb_text", label)
            for _ in range(copies):
                card = node(tree, pkg + ":id/item_root", "")
                card.set("clickable", "true")
                node(card, "android:id/title", title)
            node(tree, "android:id/button1", "USE THIS FOLDER")
            return tree

        path = [probe.DEVICE, "Download", name]
        for depth, label in enumerate(["Download", name, "1.png"]):
            crumbs = path[:depth+1]
            tree = screen(crumbs, label)
            target = probe.picker_step(tree, name, depth)
            self.assertEqual(target.get("text"), label if depth < 2 else "USE THIS FOLDER")
            for bad in [screen(crumbs, label, 2), screen(crumbs, label+".old"),
                        screen(crumbs[:-1], label), screen(crumbs+["extra"], label)]:
                self.assertIsNone(probe.picker_step(bad, name, depth))
            for key, value in [("enabled","false"), ("visible-to-user","false"),
                               ("bounds","[0,0][0,0]"), ("package","other.app")]:
                original = target.get(key)
                target.set(key, value)
                self.assertIsNone(probe.picker_step(tree, name, depth))
                if original is None:
                    del target.attrib[key]
                else:
                    target.set(key, original)
        for wrong in ["Download", "S123abc.old", "S123abc4", "S000001"]:
            self.assertIsNone(probe.picker_step(screen(path, "1.png"), wrong, 2))
