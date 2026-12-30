"""Observe the disposable API 35 Pixel launcher before adding APK install load."""
import os
import pathlib
import re
import secrets
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

from local_delete_android_e2e import require_disposable
from novel_android_e2e import PACKAGE, adb

LAUNCHER = "com.google.android.apps.nexuslauncher"


def interactive(xml):
    tree = ET.fromstring(xml)
    nodes = list(tree.iter("node"))
    if not nodes or any(n.get("package") != LAUNCHER for n in nodes):
        return False
    for node in nodes:
        if node.get("enabled") != "true" or node.get("clickable") != "true":
            continue
        bounds = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
        if bounds and node.get("visible-to-user") != "false":
            x, y, right, bottom = map(int, bounds.groups())
            if right > x and bottom > y:
                return True
    return False


REBOOT = object()


def launcher_dialog(xml):
    nodes = list(ET.fromstring(xml).iter("node"))
    if any(n.get("package") != "android" for n in nodes):
        return None
    expected = {"android:id/alertTitle": "Pixel Launcher isn't responding",
                "android:id/aerr_close": "Close app", "android:id/aerr_wait": "Wait"}
    labels = [n for n in nodes if n.get("text") or n.get("clickable") == "true"]
    if len(labels) != 3 or {n.get("resource-id"): n.get("text") for n in labels} != expected:
        return None
    button = next(n for n in labels if n.get("resource-id") == "android:id/aerr_wait")
    if (button.get("class") != "android.widget.Button" or button.get("enabled") != "true"
            or button.get("clickable") != "true" or button.get("visible-to-user") == "false"
            or not re.fullmatch(r"\[\d+,\d+\]\[\d+,\d+\]", button.get("bounds", ""))):
        return None
    return True


def current_focus(path):
    window = adb("shell", "dumpsys", "window", timeout=5).decode()
    lines = [line.strip() for line in window.splitlines() if "mCurrentFocus=" in line]
    path.write_text("\n".join(lines))
    return lines[0] if len(lines) == 1 else ""


def sample(out, attempt, allow_reboot=False):
    # Never reuse a previous dump if uiautomator fails during boot.
    remote = f"/data/local/tmp/venera-boot-{secrets.token_hex(8)}.xml"
    adb("shell", "uiautomator", "dump", remote, timeout=12)
    xml = adb("exec-out", "cat", remote, timeout=5)
    path = out / f"boot-{attempt}"
    path.with_suffix(".xml").write_bytes(xml)
    focus = current_focus(path.with_suffix(".txt"))
    if interactive(xml):
        return f" {LAUNCHER}/" in focus
    if not allow_reboot or not re.fullmatch(
            r"mCurrentFocus=Window\{[0-9a-f]+ u0 Application Not Responding: "
            + re.escape(LAUNCHER) + r"\}", focus):
        return False
    if not launcher_dialog(xml):
        return False
    log = adb("logcat", "-d", "-v", "threadtime", timeout=10)
    path.with_suffix(".log").write_bytes(log)
    window = focus.split("=", 1)[1].encode()
    event = (b" E ActivityManager: ANR in " + LAUNCHER.encode() + b" ("
             + LAUNCHER.encode() + b"/.NexusLauncherActivity)")
    reason = (b" E ActivityManager: Reason: Input dispatching timed out "
              b"(Application does not have a focused window).")
    start = log.rfind(event + b"\n")
    cause = log.find(reason + b"\n", start)
    marker = log.find(b" D CoreBackPreview: " + window + b":", cause)
    if start < 0 or cause < 0 or marker < 0 or PACKAGE.encode() in log:
        return False
    check_device()
    require_uninstalled()
    if current_focus(path.with_suffix(".recheck.txt")) != focus:
        return False
    return REBOOT


def check_device():
    if os.environ.get("ANDROID_SERIAL") != "emulator-5554":
        raise AssertionError("Unexpected CI serial")
    require_disposable()


def require_uninstalled():
    packages = adb("shell", "pm", "list", "packages", "--user", "0", timeout=8).splitlines()
    if b"package:android" not in packages or b"package:" + LAUNCHER.encode() not in packages:
        raise AssertionError("Incomplete package list")
    if b"package:" + PACKAGE.encode() in packages:
        raise AssertionError("Venera already installed")


def reboot_once(out):
    # Never retry an ambiguous reboot. Require a transport cycle and a fresh boot.
    adb("reboot", timeout=10)
    adb("wait-for-disconnect", timeout=20)
    adb("wait-for-device", timeout=60)
    check_device()
    for _ in range(30):
        if adb("shell", "getprop", "sys.boot_completed", timeout=5).strip() == b"1":
            check_device()
            require_uninstalled()
            (out / "after-reboot.log").write_bytes(adb("logcat", "-d", "-v", "threadtime", timeout=10))
            return
        time.sleep(3)
    raise AssertionError("AVD reboot did not complete")


def wait_ready(out):
    check_device()
    deadline = time.monotonic() + 120
    consecutive = 0
    attempt = 0
    rebooted = False
    while time.monotonic() < deadline:
        attempt += 1
        try:
            ready = sample(out, attempt, allow_reboot=not rebooted)
        except (ET.ParseError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"Boot sample {attempt}: {error}", flush=True)
            ready = False
        if ready is REBOOT:
            if rebooted or time.monotonic() >= deadline:
                raise AssertionError("No further AVD recovery allowed")
            rebooted = True
            print(f"Boot sample {attempt}: confirmed Launcher ANR, rebooting CI AVD once", flush=True)
            reboot_once(out)
            deadline = time.monotonic() + 120
            consecutive = 0
            continue
        consecutive = consecutive + 1 if ready else 0
        print(f"Boot sample {attempt}: {consecutive}/3 interactive launcher observations", flush=True)
        if consecutive == 3 and time.monotonic() < deadline:
            return
        time.sleep(5)
    raise AssertionError("Disposable AVD did not reach a stable interactive Pixel Launcher")


if __name__ == "__main__":
    wait_ready(pathlib.Path(sys.argv[1]))
