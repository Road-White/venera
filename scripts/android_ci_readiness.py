"""Observe the disposable API 35 Pixel launcher before adding APK install load."""
import pathlib
import re
import secrets
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

from local_delete_android_e2e import require_disposable
from novel_android_e2e import PACKAGE, adb, find_bounds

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


def launcher_wait(xml):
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
    return find_bounds(button)


def current_focus(path):
    window = adb("shell", "dumpsys", "window", timeout=5).decode()
    lines = [line.strip() for line in window.splitlines() if "mCurrentFocus=" in line]
    path.write_text("\n".join(lines))
    return lines[0] if len(lines) == 1 else ""


def sample(out, attempt, allow_wait=False):
    # Never reuse a previous dump if uiautomator fails during boot.
    remote = f"/data/local/tmp/venera-boot-{secrets.token_hex(8)}.xml"
    adb("shell", "uiautomator", "dump", remote, timeout=12)
    xml = adb("exec-out", "cat", remote, timeout=5)
    path = out / f"boot-{attempt}"
    path.with_suffix(".xml").write_bytes(xml)
    focus = current_focus(path.with_suffix(".txt"))
    if interactive(xml):
        return f" {LAUNCHER}/" in focus
    if not allow_wait or not re.fullmatch(
            r"mCurrentFocus=Window\{[0-9a-f]+ u0 Application Not Responding: "
            + re.escape(LAUNCHER) + r"\}", focus):
        return False
    point = launcher_wait(xml)
    if point is None:
        return False
    log = adb("logcat", "-d", "-v", "threadtime", timeout=10)
    path.with_suffix(".log").write_bytes(log)
    window = focus.split("=", 1)[1].encode()
    if b"CoreBackPreview: " + window + b":" not in log or PACKAGE.encode() in log:
        return False
    packages = adb("shell", "pm", "list", "packages", "--user", "0", timeout=8).splitlines()
    if b"package:android" not in packages or b"package:" + LAUNCHER.encode() not in packages:
        return False
    if b"package:" + PACKAGE.encode() in packages:
        return False
    if current_focus(path.with_suffix(".recheck.txt")) != focus:
        return False
    return point


def wait_ready(out):
    require_disposable()
    deadline = time.monotonic() + 120
    consecutive = 0
    attempt = 0
    waited = False
    while time.monotonic() < deadline:
        attempt += 1
        try:
            ready = sample(out, attempt, allow_wait=not waited)
        except (ET.ParseError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"Boot sample {attempt}: {error}", flush=True)
            ready = False
        if isinstance(ready, tuple):
            # Outside the retry handler: an uncertain tap must never be repeated.
            waited = True
            print(f"Boot sample {attempt}: verified launcher ANR, tapping Wait once", flush=True)
            adb("shell", "input", "tap", *ready, timeout=5)
            ready = False
        consecutive = consecutive + 1 if ready else 0
        print(f"Boot sample {attempt}: {consecutive}/3 interactive launcher observations", flush=True)
        if consecutive == 3 and time.monotonic() < deadline:
            return
        time.sleep(5)
    raise AssertionError("Disposable AVD did not reach a stable interactive Pixel Launcher")


if __name__ == "__main__":
    wait_ready(pathlib.Path(sys.argv[1]))
