import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET
from novel_android_e2e import (tap_source_action, find_label, find_bounds, catalog_fixture, select_download,
                               launcher_anr_close_button, verify_app_log, verify_local_book_ready)


class AccessibilityTests(unittest.TestCase):
    def test_grant_scroll_only_on_source_screen_and_tap_exact_app_label(self):
        first = ET.fromstring(
            '<hierarchy><node content-desc="Novel sources"/>'
            '<node package="com.github.wgh136.venera" scrollable="true" bounds="[0,80][400,720]"/>'
            '<node package="com.github.wgh136.venera" content-desc="Enable discovery: Other"/>'
            '</hierarchy>')
        second = ET.fromstring(
            '<hierarchy><node package="com.github.wgh136.venera" '
            'content-desc="Enable discovery: CI Primary" bounds="[0,80][400,160]"/></hierarchy>')
        with patch("novel_android_e2e.dump", side_effect=[first, second, ET.fromstring("<hierarchy/>")]), \
                patch("novel_android_e2e.adb") as adb, patch("novel_android_e2e.time.sleep"):
            tap_source_action(None, "grant", "Enable discovery: CI Primary")
            self.assertEqual(adb.call_count, 2)
            adb.assert_called_with("shell", "input", "tap", "200", "120")
            with self.assertRaises(AssertionError):
                tap_source_action(None, "missing", "Enable discovery: CI Primary")
            self.assertEqual(adb.call_count, 2)

    def test_label_in_semantics_and_center(self):
        data = ET.fromstring('<hierarchy><node content-desc="venera_ci_novel&#10;Page 2" bounds="[10,20][50,60]"/></hierarchy>')
        node = find_label(data, ["venera_ci_novel"])
        self.assertIsNotNone(node)
        self.assertEqual(find_bounds(node), ("30", "40"))

    def test_table_of_contents_uses_actual_expansion_tile_accessibility_label(self):
        # Replay actual CI new-20-contents.xml semantics and clickable bounds.
        data = ET.fromstring(
            '<hierarchy>'
            '<node class="android.view.View" package="com.github.wgh136.venera" '
            'content-desc="Collapsed" clickable="false" bounds="[42,1097][1038,1244]"/>'
            '<node class="android.view.View" package="com.github.wgh136.venera" '
            'content-desc="Table of contents, Collapsed" clickable="true" bounds="[42,1097][1038,1244]"/>'
            '</hierarchy>'
        )
        self.assertIsNone(find_label(data, ["Table of contents"]))
        node = find_label(data, ["Table of contents, Collapsed"])
        self.assertIs(node, data[1])
        self.assertEqual(node.get("clickable"), "true")
        self.assertEqual(find_bounds(node), ("540", "1170"))

    def test_local_reimport_requires_one_ready_page_two_record(self):
        tree = ET.fromstring(
            '<hierarchy>'
            '<node package="com.github.wgh136.venera" content-desc="Import TXT" enabled="true" clickable="true"/>'
            '<node package="com.github.wgh136.venera" content-desc="venera_ci_novel&#10;Page 2"/>'
            '</hierarchy>'
        )
        self.assertTrue(verify_local_book_ready(tree))
        tree[0].set("enabled", "false")
        self.assertFalse(verify_local_book_ready(tree))
        tree[0].set("enabled", "true")
        tree[1].set("content-desc", "venera_ci_novel\nPage 1")
        with self.assertRaises(AssertionError):
            verify_local_book_ready(tree)
        tree[1].set("content-desc", "venera_ci_novel\nPage 2")
        extra = ET.SubElement(tree, "node", package="com.github.wgh136.venera",
                              **{"content-desc": "venera_ci_novel\nPage 2"})
        with self.assertRaises(AssertionError):
            verify_local_book_ready(tree)
        tree.remove(extra)
        ET.SubElement(tree, "node", package="com.github.wgh136.venera",
                      **{"content-desc": "Dismiss import message"})
        with self.assertRaises(AssertionError):
            verify_local_book_ready(tree)

    def test_exact_matches_only(self):
        data = ET.fromstring('<hierarchy><node text="Previous page"/></hierarchy>')
        self.assertIsNone(find_label(data, ["Next page"]))

    def test_reject_empty_bounds(self):
        node = ET.fromstring('<node bounds="[0,0][0,0]"/>')
        with self.assertRaises(AssertionError):
            find_bounds(node)

    def test_catalog_fixture_is_disabled_and_has_no_credentials(self):
        data = catalog_fixture("Test catalog", "fixture")
        self.assertEqual(data["schemaVersion"], 1)
        self.assertEqual(data["sources"][0]["status"], "disabled")
        self.assertEqual(data["sources"][0]["checkMode"], "manual")
        self.assertEqual(data["sources"][0]["catalogUrl"], "https://example.org/catalog")

    @patch("novel_android_e2e.tap")
    @patch("novel_android_e2e.tap_label")
    @patch("novel_android_e2e.wait_label")
    def test_picker_fallback(self, wait, tap_label, tap):
        node = ET.fromstring('<node text="fixture.json" bounds="[0,0][10,10]"/>')
        wait.side_effect = [None, node]
        select_download(None, "picker", "fixture.json")
        self.assertEqual(tap_label.call_count, 2)
        tap.assert_called_once_with(node)

    def test_launcher_anr_is_narrowly_recognized(self):
        tree = ET.fromstring('<hierarchy><node package="android" resource-id="android:id/alertTitle" text="Pixel Launcher isn\'t responding"/><node package="android" resource-id="android:id/aerr_close" text="Close app"/></hierarchy>')
        self.assertIsNotNone(launcher_anr_close_button(tree))
        tree[0].set("text", "Venera isn't responding")
        self.assertIsNone(launcher_anr_close_button(tree))
        tree[0].set("text", "Pixel Launcher isn't responding")
        tree[0].set("package", "com.github.wgh136.venera")
        self.assertIsNone(launcher_anr_close_button(tree))

    def test_log_gate_masks_no_app_crash(self):
        verify_app_log(b"ANR in com.google.android.apps.nexuslauncher")
        for data in [
            b"ANR in com.github.wgh136.venera",
            b"FATAL EXCEPTION: main\nProcess: com.github.wgh136.venera, PID: 123",
            b"E flutter: Unhandled Exception",
        ]:
            with self.assertRaises(AssertionError):
                verify_app_log(data)

    def test_active_catalog_fixture_requires_review(self):
        entry = catalog_fixture("Test", "fixture", active=True)["sources"][0]
        self.assertEqual(entry["status"], "active")
        self.assertEqual(entry["format"], "opds2")
        self.assertEqual(entry["checkMode"], "manual")


if __name__ == "__main__":
    unittest.main()
