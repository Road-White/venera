"""Observe the disposable API 35 Pixel launcher before adding APK install load."""
import pathlib
import re
import secrets
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

from local_delete_android_e2e import require_disposable
from novel_android_e2e import adb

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


def sample(out, attempt):
    # Never reuse a previous dump if uiautomator fails during boot.
    remote = f"/data/local/tmp/venera-boot-{secrets.token_hex(8)}.xml"
    adb("shell", "uiautomator", "dump", remote, timeout=12)
    xml = adb("exec-out", "cat", remote, timeout=5)
    path = out / f"boot-{attempt}"
    path.with_suffix(".xml").write_bytes(xml)
    if not interactive(xml):
        return False
    window = adb("shell", "dumpsys", "window", timeout=5).decode()
    focus = [line.strip() for line in window.splitlines() if "mCurrentFocus=" in line]
    path.with_suffix(".txt").write_text("\n".join(focus))
    return len(focus) == 1 and f" {LAUNCHER}/" in focus[0]


def wait_ready(out):
    require_disposable()
    deadline = time.monotonic() + 120
    consecutive = 0
    attempt = 0
    while time.monotonic() < deadline:
        attempt += 1
        try:
            ready = sample(out, attempt)
        except (ET.ParseError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"Boot sample {attempt}: {error}", flush=True)
            ready = False
        consecutive = consecutive + 1 if ready else 0
        print(f"Boot sample {attempt}: {consecutive}/3 interactive launcher observations", flush=True)
        if consecutive == 3 and time.monotonic() < deadline:
            return
        time.sleep(5)
    raise AssertionError("Disposable AVD did not reach a stable interactive Pixel Launcher")


if __name__ == "__main__":
    wait_ready(pathlib.Path(sys.argv[1]))
