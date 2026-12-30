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
