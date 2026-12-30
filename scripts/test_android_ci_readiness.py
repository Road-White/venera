import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import android_ci_readiness as boot


HOME = (f'<hierarchy><node package="{boot.LAUNCHER}" clickable="true" '
        'enabled="true" bounds="[16,100][180,220]"/></hierarchy>').encode()
FOCUS = f"  mCurrentFocus=Window{{a12 u0 {boot.LAUNCHER}/.NexusLauncherActivity}}".encode()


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
LOG = b"D CoreBackPreview: " + WINDOW + b": Setting back callback"
PACKAGES = b"package:android\npackage:com.google.android.apps.nexuslauncher\n"


class WaitTests(unittest.TestCase):
    @patch.object(boot, "adb")
    def test_all_evidence_required(self, adb):
        with tempfile.TemporaryDirectory() as tmp:
            inputs = [b"", DIALOG, ANR, LOG, PACKAGES, ANR]
            adb.side_effect = inputs
            self.assertEqual(boot.sample(Path(tmp), 1, True), ("540", "1359"))
            for i, bad in [(1, DIALOG.replace(b"Pixel Launcher", b"Venera")),
                           (1, DIALOG.replace(b"android:id/aerr_wait", b"other")),
                           (1, DIALOG.replace(b'package="android"', b'package="other"')),
                           (1, DIALOG.replace(b'enabled="true"', b'enabled="false"')),
                           (2, FOCUS), (2, ANR+b"\n"+FOCUS), (3, b""),
                           (3, LOG.replace(b"1c40dec", b"abc")),
                           (3, LOG+b"\nANR in "+boot.PACKAGE.encode()),
                           (4, b""), (4, PACKAGES+b"package:"+boot.PACKAGE.encode()),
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
        adb.side_effect = home*2 + blocked + [LOG, PACKAGES, ANR, b""] + blocked + home*3
        with tempfile.TemporaryDirectory() as tmp:
            boot.wait_ready(Path(tmp))
        guard.assert_called_once()
        taps = [c.args for c in adb.call_args_list if "input" in c.args]
        self.assertEqual(taps, [("shell", "input", "tap", "540", "1359")])
        self.assertEqual(sleep.call_count, 6)

    @patch.object(boot, "require_disposable")
    @patch.object(boot, "sample", return_value=("540", "1359"))
    @patch.object(boot, "adb", side_effect=subprocess.TimeoutExpired("tap", 5))
    def test_uncertain_tap_aborts(self, adb, sample, guard):
        with self.assertRaises(subprocess.TimeoutExpired):
            boot.wait_ready(None)
        adb.assert_called_once()
