import unittest
import xml.etree.ElementTree as ET
from novel_android_e2e import find_label, find_bounds


class AccessibilityTests(unittest.TestCase):
    def test_label_in_semantics_and_center(self):
        data = ET.fromstring('<hierarchy><node content-desc="venera_ci_novel&#10;Page 2" bounds="[10,20][50,60]"/></hierarchy>')
        node = find_label(data, ["venera_ci_novel"])
        self.assertIsNotNone(node)
        self.assertEqual(find_bounds(node), ("30", "40"))

    def test_exact_matches_only(self):
        data = ET.fromstring('<hierarchy><node text="Previous page"/></hierarchy>')
        self.assertIsNone(find_label(data, ["Next page"]))

    def test_reject_empty_bounds(self):
        node = ET.fromstring('<node bounds="[0,0][0,0]"/>')
        with self.assertRaises(AssertionError):
            find_bounds(node)


if __name__ == "__main__":
    unittest.main()
