#!/usr/bin/env python3
"""Black-box test of the real release APK on the isolated API35 AVD."""
import json
import pathlib
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

PACKAGE = "com.github.wgh136.venera"
ADB = ["adb", "-s", "emulator-5554"]


def adb(*args, timeout=25):
    return subprocess.check_output(ADB + list(args), timeout=timeout)


def dump(out, step):
    path = "/sdcard/venera_novel_e2e.xml"
    adb("shell", "uiautomator", "dump", path)
    data = adb("exec-out", "cat", path)
    (out / f"{step}.xml").write_bytes(data)
    return ET.fromstring(data)


def find_label(tree, labels):
    for node in tree.iter("node"):
        values = (node.get("text", ""), node.get("content-desc", ""))
        if any(label == line.strip() for value in values for line in value.splitlines()
               for label in labels):
            return node
    return None


def find_bounds(node):
    bounds = tuple(map(int, re.findall(r"\d+", node.get("bounds", ""))))
    if len(bounds) != 4 or bounds[2] <= bounds[0] or bounds[3] <= bounds[1]:
        raise AssertionError(f"Invalid UI bounds for {node.attrib}")
    x1, y1, x2, y2 = bounds
    return str((x1 + x2) // 2), str((y1 + y2) // 2)


def wait_label(out, step, *labels, timeout=50, optional=False):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            tree = dump(out, step)
            node = find_label(tree, labels)
            if node is not None:
                return node
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(1)
    if optional:
        return None
    raise AssertionError(f"UI {step}: none of {labels} became visible")


def tap(node):
    adb("shell", "input", "tap", *find_bounds(node))


def shot(out, step):
    data = adb("exec-out", "screencap", "-p")
    if not data.startswith(b"\x89PNG"):
        raise AssertionError("Invalid screenshot")
    (out / f"{step}.png").write_bytes(data)


def tap_label(out, step, *labels):
    node = wait_label(out, step, *labels)
    tap(node)


def select_download(out, prefix, filename):
    file_node = wait_label(out, prefix + "-recent", filename, timeout=10, optional=True)
    if file_node is None:
        tap_label(out, prefix + "-roots", "Show roots", "Open navigation drawer", "Open from")
        tap_label(out, prefix + "-downloads", "Downloads")
        file_node = wait_label(out, prefix + "-file", filename)
    tap(file_node)


def catalog_fixture(name, key):
    return {
        "schemaVersion": 1,
        "sources": [{
            "key": key, "name": name, "version": "1.0.0",
            "catalogUrl": "https://example.org/catalog", "format": "opds1",
            "rightsUrl": "https://example.org/terms", "status": "disabled",
            "checkMode": "manual", "lastReviewed": "2025-01-01",
        }],
    }


def push_catalog(out, filename, name, key):
    fixture = out / filename
    fixture.write_text(json.dumps(catalog_fixture(name, key)), encoding="utf-8")
    adb("push", str(fixture), f"/sdcard/Download/{filename}")


def run_catalog_test(out):
    # A local descriptor points to a reserved documentation hostname. No
    # network request is required or allowed by the offline UI.
    push_catalog(out, "venera_ci_catalog.json", "CI offline catalog", "ci_catalog")
    push_catalog(out, "venera_ci_replacement.json", "CI cancelled catalog", "ci_cancelled")
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    tap_label(out, "15-source-page", "Novel sources")
    tap_label(out, "16-source-import", "Import source JSON")
    select_download(out, "17-catalog-picker", "venera_ci_catalog.json")
    wait_label(out, "18-confirm-dialog", "Replace source catalog?")
    tap_label(out, "19-confirm", "Import")
    wait_label(out, "20-imported", "CI offline catalog")
    wait_label(out, "21-disabled", "Disabled")
    shot(out, "catalog-imported")
    tap_label(out, "22-replacement", "Import source JSON")
    select_download(out, "23-replacement-picker", "venera_ci_replacement.json")
    wait_label(out, "24-replacement-dialog", "Replace source catalog?")
    tap_label(out, "25-cancel", "Cancel")
    wait_label(out, "26-cancel-preserved", "CI offline catalog")
    if find_label(dump(out, "27-no-replacement"), ["CI cancelled catalog"]) is not None:
        raise AssertionError("Cancelled descriptor was applied")
    adb("shell", "am", "force-stop", PACKAGE)
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    tap_label(out, "28-catalog-relaunch", "Novel library")
    tap_label(out, "29-reopen-catalog", "Novel sources")
    wait_label(out, "30-restored-catalog", "CI offline catalog")
    wait_label(out, "31-restored-disabled", "Disabled")
    shot(out, "catalog-restored")
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    tap_label(out, "32-book-still-present", "venera_ci_novel")
    wait_label(out, "33-progress-still-present", "2 / 2")
    shot(out, "catalog-and-book-preserved")


def run(out):
    if adb("shell", "getprop", "ro.kernel.qemu").strip() != b"1":
        raise AssertionError("Refusing to test a non-emulator device")
    # Created fixture, not copyrighted/user data; force two logical pages.
    fixture = out / "venera_ci_novel.txt"
    fixture.write_text("Venera CI first page.\n" + "A" * 1780 +
                       "\nVenera CI second page.\n" + "B" * 20, encoding="utf-8")
    adb("shell", "mkdir", "-p", "/sdcard/Download")
    adb("push", str(fixture), "/sdcard/Download/venera_ci_novel.txt")
    tap_label(out, "01-home", "Novel library")
    wait_label(out, "02-library", "Novel library")
    tap_label(out, "03-import", "Import TXT")
    select_download(out, "04-picker", "venera_ci_novel.txt")
    tap_label(out, "08-imported-book", "venera_ci_novel")
    wait_label(out, "09-reader-page-one", "1 / 2")
    shot(out, "reader-page-one")
    tap_label(out, "10-next-page", "Next page")
    wait_label(out, "11-reader-page-two", "2 / 2")
    shot(out, "reader-page-two")
    # A real cold launch must reload the saved logical page from disk.
    adb("shell", "am", "force-stop", PACKAGE)
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    tap_label(out, "12-relaunch-home", "Novel library")
    tap_label(out, "13-reloaded-book", "venera_ci_novel")
    wait_label(out, "14-restored-page", "2 / 2")
    shot(out, "reader-restored-page")
    run_catalog_test(out)
    (out / "result.txt").write_text(
        "PASS: real TXT import, page navigation and cold restoration; "
        "real JSON import, disabled descriptor, cancelled replacement, "
        "cold catalog restoration and unchanged book progress.\n"
    )
    print((out / "result.txt").read_text(), end="")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: novel_android_e2e.py <evidence directory>")
    output = pathlib.Path(sys.argv[1])
    output.mkdir(parents=True, exist_ok=True)
    try:
        run(output)
    finally:
        try:
            shot(output, "final")
            (output / "logcat.txt").write_bytes(adb("logcat", "-d", "-v", "threadtime", timeout=60))
        except (subprocess.SubprocessError, AssertionError):
            pass
