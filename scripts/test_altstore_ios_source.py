import hashlib
from pathlib import Path
import plistlib
import tempfile
import unittest
import zipfile

from generate_altstore_source import make_source


class SourceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.ipa = self.root / "Venera-1.6.3-personal.7-iOS.ipa"
        self.info = {
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "CFBundleIdentifier": "com.github.wgh136.venera",
            "CFBundleShortVersionString": "1.6.3",
            "CFBundleVersion": "163",
            "MinimumOSVersion": "14.0",
            "NSPhotoLibraryUsageDescription": "Choose images",
        }
        self.report = self.root / "signing.txt"
        self.report.write_text("code object is not signed at all\nUnsigned application; requires personal signing.\n")
        self.pack()

    def pack(self, extra=None):
        with zipfile.ZipFile(self.ipa, "w") as z:
            z.writestr("Payload/Runner.app/Info.plist", plistlib.dumps(self.info))
            if extra:
                z.writestr(extra, b"fixture")

    def generate(self, **kwargs):
        params = dict(ipa=self.ipa, repository="Road-White/venera",
                      tag="v1.6.3-personal.7", commit="a"*40, signing_report=self.report)
        return make_source(**(params | kwargs))

    def test_actual_archive_metadata(self):
        # Cover the final partial chunk in the streamed archive checksum.
        with zipfile.ZipFile(self.ipa, "a") as archive:
            archive.writestr("Payload/Runner.app/fixture.bin", b"x" * (1024 * 1024))
        app = self.generate()["apps"][0]
        self.assertEqual(app["bundleIdentifier"], self.info["CFBundleIdentifier"])
        self.assertEqual(app["appPermissions"], {"entitlements": [], "privacy": {"NSPhotoLibraryUsageDescription": "Choose images"}})
        version = app["versions"][0]
        self.assertEqual(version["version"], "1.6.3")
        self.assertEqual(version["buildVersion"], "163")
        self.assertEqual(version["minOSVersion"], "14.0")
        self.assertEqual(version["size"], self.ipa.stat().st_size)
        self.assertEqual(version["sha256"], hashlib.sha256(self.ipa.read_bytes()).hexdigest())
        self.assertEqual(version["downloadURL"], "https://github.com/Road-White/venera/releases/download/v1.6.3-personal.7/Venera-1.6.3-personal.7-iOS.ipa")
        self.assertIn("a"*40, app["iconURL"])

    def test_reject_wrong_version(self):
        with self.assertRaisesRegex(ValueError, "tag"):
            self.generate(tag="v1.6.4-personal.7")

    def test_extension_and_profile_fail_closed(self):
        for name in ("Payload/Runner.app/PlugIns/Extra.appex/Info.plist", "Payload/Runner.app/embedded.mobileprovision"):
            with self.subTest(name=name):
                self.pack(name)
                with self.assertRaisesRegex(ValueError, "extension or embedded"):
                    self.generate()

    def test_reject_simulator(self):
        self.info["CFBundleSupportedPlatforms"] = ["iPhoneSimulator"]
        self.pack()
        with self.assertRaisesRegex(ValueError, "iPhoneOS"):
            self.generate()

    def test_unknown_signing_and_privacy_fail_closed(self):
        self.report.write_text("unrecognized error")
        with self.assertRaisesRegex(ValueError, "signing"):
            self.generate()
        self.report.write_text("code object is not signed at all\nUnsigned application; requires personal signing.\n")
        self.info["NSLocationTemporaryUsageDescriptionDictionary"] = {"x": "y"}
        self.pack()
        with self.assertRaisesRegex(ValueError, "privacy"):
            self.generate()

    def test_adhoc_requires_evidence(self):
        self.report.write_text("Signature=adhoc\n")
        with self.assertRaisesRegex(ValueError, "evidence"):
            self.generate()
        entitlements = self.root / "entitlements.plist"
        entitlements.write_bytes(plistlib.dumps({"com.apple.developer.siri": True}))
        app = self.generate(entitlements=entitlements)["apps"][0]
        self.assertEqual(app["appPermissions"]["entitlements"], ["com.apple.developer.siri"])


if __name__ == "__main__":
    unittest.main()
