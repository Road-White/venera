import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import android_ci_readiness as boot


HOME = (f'<hierarchy><node package="{boot.LAUNCHER}" clickable="true" '
        'enabled="true" bounds="[16,100][180,220]"/></hierarchy>').encode()
FOCUS = f"  mCurrentFocus=Window{{a12 u0 {boot.LAUNCHER}/.NexusLauncherActivity}}".encode()


@patch.dict("os.environ", ANDROID_SERIAL="emulator-5554")
class BootTests(unittest.TestCase):
    def test_rejects_overlays_and_inert_windows(self):
        self.assertTrue(boot.interactive(HOME))
        for title in ["com.google.android.googlesdksetup", "Pixel Launcher", "Venera"]:
            dialog = f'<node package="android" text="{title} isn\'t responding"/>'.encode()
            self.assertFalse(boot.interactive(HOME.replace(b'</hierarchy>', dialog+b'</hierarchy>')))
        for bad in [HOME.replace(b'true', b'false'), HOME.replace(b'180', b'16'),
                    HOME.replace(boot.LAUNCHER.encode(), b'com.android.systemui')]:
            self.assertFalse(boot.interactive(bad))

    @patch.object(boot, "adb")
    def test_fresh_dump_and_unambiguous_focus(self, adb):
        with tempfile.TemporaryDirectory() as tmp:
            for focus, expected in [(FOCUS, True), (b"mCurrentFocus=null", False),
                                    (FOCUS+b"\nmCurrentFocus=Window{ANR}", False)]:
                adb.side_effect = [b"", HOME, focus]
                self.assertEqual(boot.sample(Path(tmp), 1), expected)
            calls = [c.args for c in adb.call_args_list]
            self.assertNotEqual(calls[0][-1], calls[3][-1])
            self.assertEqual(calls[0][-1], calls[1][-1])
            self.assertTrue(all(c[:2] in [('shell','uiautomator'), ('exec-out','cat'),
                                         ('shell','dumpsys')] for c in calls))

    @patch.object(boot, "require_disposable")
    @patch.object(boot.time, "sleep")
    @patch.object(boot, "sample")
    def test_blocker_resets_streak_and_timeout_fails(self, sample, sleep, guard):
        sample.side_effect = [True, True, subprocess.TimeoutExpired('dump', 12),
                              True, False, True, True, True]
        boot.wait_ready(None)
        guard.assert_called_once()
        self.assertEqual(sample.call_count, 8)
        sample.side_effect = [False]
        with patch.object(boot.time, 'monotonic', side_effect=[0, 1, 121]):
            with self.assertRaisesRegex(AssertionError, 'interactive'):
                boot.wait_ready(None)

    @patch.object(boot, 'sample')
    def test_guard_runs_before_first_sample(self, sample):
        with patch.object(boot, 'require_disposable', side_effect=AssertionError):
            with self.assertRaises(AssertionError):
                boot.wait_ready(None)
        sample.assert_not_called()

DIALOG = b"""<hierarchy>
<node package="android" resource-id="android:id/alertTitle" text="Pixel Launcher isn't responding"/>
<node package="android" resource-id="android:id/aerr_close" text="Close app" clickable="true"/>
<node package="android" resource-id="android:id/aerr_wait" text="Wait" clickable="true"
      enabled="true" class="android.widget.Button" bounds="[70,1296][1010,1422]"/>
</hierarchy>"""
WINDOW = b"Window{1c40dec u0 Application Not Responding: com.google.android.apps.nexuslauncher}"
ANR = b"mCurrentFocus=" + WINDOW
LOG = (b" E ActivityManager: ANR in com.google.android.apps.nexuslauncher "
       b"(com.google.android.apps.nexuslauncher/.NexusLauncherActivity)\n"
       b" E ActivityManager: Reason: Input dispatching timed out (Application does not have a focused window).\n"
       b" D CoreBackPreview: " + WINDOW + b": Setting back callback")
PACKAGES = b"package:android\npackage:com.google.android.apps.nexuslauncher\n"


@patch.dict("os.environ", ANDROID_SERIAL="emulator-5554")
class RecoveryTests(unittest.TestCase):
    @patch.object(boot, "adb")
    @patch.object(boot, "require_disposable")
    def test_all_evidence_required(self, guard, adb):
        with tempfile.TemporaryDirectory() as tmp:
            inputs = [b"", DIALOG, ANR, LOG, PACKAGES, ANR]
            adb.side_effect = inputs
            self.assertEqual(boot.sample(Path(tmp), 1, True), boot.REBOOT)
            for i, bad in [(1, DIALOG.replace(b"Pixel Launcher", b"Venera")),
                           (1, DIALOG.replace(b"android:id/aerr_wait", b"other")),
                           (1, DIALOG.replace(b'package="android"', b'package="other"')),
                           (1, DIALOG.replace(b'enabled="true"', b'enabled="false"')),
                           (2, FOCUS), (2, ANR+b"\n"+FOCUS), (3, b""),
                           (3, LOG.replace(b"1c40dec", b"abc")),
                           (3, LOG+b"\nANR in "+boot.PACKAGE.encode()),
                           (3, LOG.replace(b"ActivityManager", b"other")),
                           (3, LOG.replace(b"focused window", b"other")),
                           (5, FOCUS)]:
                adb.side_effect = inputs[:i] + [bad] + inputs[i+1:]
                self.assertFalse(boot.sample(Path(tmp), 2, True))
            adb.side_effect = inputs
            self.assertFalse(boot.sample(Path(tmp), 3, False))

    @patch.object(boot, "require_disposable")
    @patch.object(boot.time, "sleep")
    @patch.object(boot, "adb")
    def test_once_then_three_fresh_samples(self, adb, sleep, guard):
        home = [b"", HOME, FOCUS]
        blocked = [b"", DIALOG, ANR]
        cycle = [b"", b"", b"", b"0", b"1", PACKAGES, b"log"]
        adb.side_effect = home*2 + blocked + [LOG, PACKAGES, ANR] + cycle + blocked + home*3
        with tempfile.TemporaryDirectory() as tmp:
            boot.wait_ready(Path(tmp))
            self.assertTrue((Path(tmp)/"after-reboot.log").exists())
            self.assertTrue((Path(tmp)/"boot-7.xml").exists())
        self.assertEqual(guard.call_count, 4)
        calls = [c.args for c in adb.call_args_list]
        self.assertEqual(calls.count(("reboot",)), 1)
        self.assertFalse(any("input" in args for args in calls))

    @patch.object(boot, "adb")
    def test_invalid_serial_and_package_state(self, adb):
        with patch.dict("os.environ", ANDROID_SERIAL="phone"):
            with self.assertRaisesRegex(AssertionError, "serial"):
                boot.wait_ready(None)
        adb.assert_not_called()
        for data in [b"", PACKAGES+b"package:"+boot.PACKAGE.encode()]:
            adb.return_value = data
            with self.assertRaises(AssertionError):
                boot.require_uninstalled()

    @patch.object(boot, "require_disposable")
    @patch.object(boot, "sample", return_value=boot.REBOOT)
    @patch.object(boot, "adb", side_effect=subprocess.TimeoutExpired("reboot", 10))
    def test_uncertain_reboot_aborts(self, adb, sample, guard):
        with self.assertRaises(subprocess.TimeoutExpired):
            boot.wait_ready(None)
        adb.assert_called_once_with("reboot", timeout=10)

    @patch.object(boot, "require_disposable")
    @patch.object(boot, "sample", return_value=boot.REBOOT)
    @patch.object(boot, "reboot_once")
    def test_second_recovery_forbidden(self, reboot, sample, guard):
        with self.assertRaisesRegex(AssertionError, "further"):
            boot.wait_ready(None)
        reboot.assert_called_once()

    @patch.object(boot.time, "sleep")
    @patch.object(boot, "require_disposable")
    @patch.object(boot, "adb", return_value=b"0")
    def test_incomplete_boot_or_changed_avd_aborts(self, adb, guard, sleep):
        with self.assertRaisesRegex(AssertionError, "did not complete"):
            boot.reboot_once(None)
        guard.side_effect = AssertionError("Wrong AVD")
        with self.assertRaisesRegex(AssertionError, "Wrong AVD"):
            boot.reboot_once(None)
