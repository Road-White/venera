#!/usr/bin/env python3
"""Black-box test of the real release APK on the isolated API35 AVD."""
import datetime
import json
import os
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


def launcher_anr_close_button(tree):
    """Recognize only the specific Android OS Pixel Launcher ANR dialog."""
    title = find_label(tree, ["Pixel Launcher isn't responding"])
    button = find_label(tree, ["Close app"])
    if (title is not None and title.get("package") == "android"
            and title.get("resource-id") == "android:id/alertTitle"
            and button is not None and button.get("package") == "android"
            and button.get("resource-id") == "android:id/aerr_close"):
        return button
    return None


def wait_label(out, step, *labels, timeout=50, optional=False, recover_launcher=False):
    recovered_pid = None
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            tree = dump(out, step)
        except (subprocess.SubprocessError, ET.ParseError):
            time.sleep(1)
            continue
        node = find_label(tree, labels)
        if node is not None:
            if recovered_pid is not None and adb("shell", "pidof", PACKAGE).strip() != recovered_pid:
                raise AssertionError("Venera PID changed after launcher recovery")
            return node
        # The disposable AVD sometimes shows a system launcher ANR over the
        # already-running app. Never dismiss app ANRs or generic dialogs.
        button = launcher_anr_close_button(tree) if recover_launcher and recovered_pid is None else None
        if button is not None:
            log = adb("logcat", "-d", "-v", "threadtime", timeout=60)
            if b"ANR in com.google.android.apps.nexuslauncher" not in log:
                raise AssertionError("Launcher ANR dialog lacks matching system log")
            if b"ANR in " + PACKAGE.encode() in log:
                raise AssertionError("Venera ANR must not be dismissed")
            recovered_pid = adb("shell", "pidof", PACKAGE).strip()
            if not recovered_pid:
                raise AssertionError("Venera process not present")
            shot(out, "launcher-anr-before-dismiss")
            (out / "launcher-anr.xml").write_bytes(ET.tostring(tree))
            (out / "launcher-anr-logcat.txt").write_bytes(log)
            tap(button)
            time.sleep(2)
            if adb("shell", "pidof", PACKAGE).strip() != recovered_pid:
                raise AssertionError("Venera PID changed during launcher recovery")
            print("Recorded and dismissed unrelated Pixel Launcher ANR; Venera PID unchanged.")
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


def tap_source_action(out, step, label):
    # Long pinned URLs can push the second source below the fold on Pixel 6.
    for attempt in range(4):
        tree = dump(out, f"{step}-{attempt}")
        node = find_label(tree, [label])
        if node is not None and node.get("package") == PACKAGE:
            tap(node)
            return
        if attempt == 3 or find_label(tree, ["Novel sources"]) is None:
            break
        panel = next((n for n in tree.iter("node") if n.get("scrollable") == "true"
                      and n.get("package") == PACKAGE), None)
        if panel is None:
            break
        x, y = map(int, find_bounds(panel))
        adb("shell", "input", "swipe", str(x), str(y), str(x), str(y // 2), "400")
        time.sleep(1)
    raise AssertionError(f"Missing source action: {label}")


def select_download(out, prefix, filename):
    file_node = wait_label(out, prefix + "-recent", filename, timeout=10, optional=True)
    if file_node is None:
        tap_label(out, prefix + "-roots", "Show roots", "Open navigation drawer", "Open from")
        tap_label(out, prefix + "-downloads", "Downloads")
        file_node = wait_label(out, prefix + "-file", filename)
    tap(file_node)


def catalog_fixture(name, key, active=False):
    return {
        "schemaVersion": 1,
        "sources": [{
            "key": key, "name": name, "version": "1.0.0",
            "catalogUrl": "https://example.org/catalog", "format": "opds2" if active else "opds1",
            "rightsUrl": "https://example.org/terms", "status": "active" if active else "disabled",
            "checkMode": "manual", "lastReviewed": str(datetime.date.today() - datetime.timedelta(days=1)) if active else "2025-01-01",
        }],
    }


def push_catalog(out, filename, name, key, active=False):
    fixture = out / filename
    fixture.write_text(json.dumps(catalog_fixture(name, key, active)), encoding="utf-8")
    adb("push", str(fixture), f"/sdcard/Download/{filename}")


def run_catalog_test(out):
    # A local descriptor points to a reserved documentation hostname. No
    # network request is required or allowed by the offline UI.
    push_catalog(out, "venera_ci_catalog.json", "CI offline catalog", "ci_catalog")
    push_catalog(out, "venera_ci_replacement.json", "CI cancelled catalog", "ci_cancelled")
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    tap_label(out, "15-source-page", "Source management")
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
    tap_label(out, "28-catalog-relaunch", "Novels")
    tap_label(out, "29-reopen-catalog", "Source management")
    wait_label(out, "30-restored-catalog", "CI offline catalog")
    wait_label(out, "31-restored-disabled", "Disabled")
    shot(out, "catalog-restored")
    tap_label(out, "31-bookshelf", "Bookshelf")
    tap_label(out, "32-book-still-present", "venera_ci_novel")
    wait_label(out, "33-progress-still-present", "2 / 2")
    shot(out, "catalog-and-book-preserved")
    # Reviewed synthetic descriptor offers preview; cancelling must not fetch.
    push_catalog(out, "venera_ci_active.json", "CI reviewed catalog", "ci_active", active=True)
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    tap_label(out, "34-active-source-page", "Source management")
    tap_label(out, "35-active-import", "Import source JSON")
    select_download(out, "36-active-picker", "venera_ci_active.json")
    tap_label(out, "37-active-confirm", "Import")
    wait_label(out, "38-active-loaded", "CI reviewed catalog")
    tap_label(out, "39-preview-button", "Preview metadata")
    wait_label(out, "40-preview-consent", "Preview OPDS catalog?")
    shot(out, "preview-consent")
    tap_label(out, "41-preview-cancel", "Cancel")
    wait_label(out, "42-preview-cancelled", "CI reviewed catalog")
    shot(out, "preview-cancelled")


def run_online_test(out, ref):
    """Exercise the production HTTPS transport on our own public original fixture."""
    if not re.fullmatch(r"[0-9a-f]{40}", ref):
        raise AssertionError("Expected pinned Git commit for online fixture")
    url = f"https://raw.githubusercontent.com/Road-White/venera/{ref}/examples/novel-source/index-ci.json"
    tap_label(out, "43-url-import", "Import source URL")
    wait_label(out, "44-url-dialog", "Import source URL")
    adb("shell", "input", "text", url)
    tap_label(out, "45-fetch-config", "Fetch configuration")
    node = wait_label(out, "46-replace-online", "Replace source catalog?", "Source import failed", timeout=45)
    if "Source import failed" in (node.get("content-desc", "") + node.get("text", "")):
        tree = dump(out, "46-online-error")
        details = [(n.get('text', ''), n.get('content-desc', '')) for n in tree.iter('node')]
        shot(out, 'online-import-error')
        raise AssertionError(f'URL import failed with visible diagnostic: {details}')
    tap_label(out, "47-confirm-online", "Import")
    wait_label(out, "48-online-source", "CI online sample")
    tap_source_action(out, "49-browse-online", "Browse online novels")
    tap_label(out, "50-load-online", "Load online catalog")
    wait_label(out, "51-fetch-consent", "Access online source?")
    tap_label(out, "52-consent", "Continue")
    tap_label(out, "53-online-book", "窗前的黎明")
    tap_label(out, "54-toc-consent", "Continue")
    tap_label(out, "55-chapter-one", "第一章：微光")
    tap_label(out, "56-text-consent", "Continue")
    wait_label(out, "57-page", "1 / 1")
    wait_label(out, "58-original-body", "第一章　微光")
    shot(out, "online-chapter-one")
    tap_label(out, "59-next-chapter", "Next chapter")
    tap_label(out, "60-next-consent", "Continue")
    wait_label(out, "61-page", "1 / 1")
    wait_label(out, "62-original-body", "第二章　归途")
    shot(out, "online-chapter-two")
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    tap_label(out, "63-favorite", "Toggle online favorite")
    shot(out, "online-favorite-before-restart")
    adb("shell", "am", "force-stop", PACKAGE)
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    tap_label(out, "64-relaunch-online", "Novels")
    tap_label(out, "64-relaunch-bookshelf", "Bookshelf")
    tap_label(out, "65-saved-online-book", "窗前的黎明")
    tap_label(out, "66-toc-resume-consent", "Continue")
    wait_label(out, "67-saved-chapter", "Continue at page 1")
    tap_label(out, "68-reopen-chapter-two", "第二章：归途")
    tap_label(out, "69-resume-text-consent", "Continue")
    wait_label(out, "70-resumed-text", "第二章　归途")
    shot(out, "online-chapter-restored")
    (out / "online-result.txt").write_text(
        f"PASS: actual public HTTPS import, online catalog, TOC, chapter text, "
        f"next chapter, and saved book/chapter reopen after restart. Source ref: {ref}\\n"
    )


def run_integrated_novel_test(out, ref):
    """Use only original synthetic content from the exact candidate commit."""
    # Import a distinct batch while preserving the old online fixture.
    if not re.fullmatch(r"[0-9a-f]{40}", ref):
        raise AssertionError("Expected pinned Git commit for integration fixtures")
    raw = f"https://raw.githubusercontent.com/Road-White/venera/{ref}/examples/novel-source/"
    reviewed = str(datetime.date.today() - datetime.timedelta(days=1))
    sources = []
    for suffix, name in (("primary", "CI Primary"), ("alternate", "CI Alternate"),
                         ("unmatched", "CI Unmatched")):
        sources.append({
            "key": "ci_switch_" + suffix, "name": name, "version": "1.0.0",
            "catalogUrl": raw + "switch-" + suffix + ".json",
            "format": "chapter-json", "rightsUrl": raw + "README.md",
            "status": "active", "checkMode": "manual", "lastReviewed": reviewed,
        })
    fixture = out / "venera_ci_switch.json"
    fixture.write_text(json.dumps({"schemaVersion": 1, "sources": sources}), encoding="utf-8")
    adb("push", str(fixture), "/sdcard/Download/" + fixture.name)
    # Existing chapter journey ends in its reader; force a real cold navigation.
    adb("shell", "am", "force-stop", PACKAGE)
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    tap_label(out, "new-01-novels", "Novels")
    tap_label(out, "new-02-sources", "Source management")
    tap_label(out, "new-03-import", "Import source JSON")
    select_download(out, "new-04-picker", fixture.name)
    tap_label(out, "new-05-add-batch", "Add new sources")
    wait_label(out, "new-06-added", "CI Primary")
    tap_source_action(out, "new-06-enable-primary", "Enable discovery: CI Primary")
    wait_label(out, "new-06-grant-dialog", "Enable discovery and search?")
    tap_label(out, "new-06-grant", "Enable")
    wait_label(out, "new-06-enabled", "Revoke discovery: CI Primary")
    tap_label(out, "new-07-home", "Home")
    wait_label(out, "new-08-home", "Novel home")
    tap_label(out, "new-09-search", "Search online novels")
    wait_label(out, "new-10-search-page", "Search novels")
    adb("shell", "input", "text", "PrimaryKey")
    tap_label(out, "new-11-submit", "Search")
    # The exact tag occurs only in the primary edition; never guess among same-title items.
    wait_label(out, "new-14-primary-result", "CI Switch Work", timeout=75)
    wait_label(out, "new-15-source-marker", "Completed · CI Primary")
    shot(out, "novel-search-primary")
    tap_label(out, "new-16-open-detail", "CI Switch Work")
    wait_label(out, "new-17-detail", "Book details")
    tap_label(out, "new-18-add", "Add to bookshelf")
    wait_label(out, "new-19-added", "Added to bookshelf")
    # Android exposes ExpansionTile title together with its collapsed state.
    tap_label(out, "new-20-contents", "Table of contents, Collapsed")
    tap_label(out, "new-21-load-toc", "Load chapters")
    tap_label(out, "new-22-toc-consent", "Continue")
    wait_label(out, "new-23-chapter", "CI Switch One")
    shot(out, "novel-book-detail")
    tap_label(out, "new-24-start-reading", "Start reading")
    tap_label(out, "new-25-text-consent", "Continue")
    wait_label(out, "new-26-body", "Original synthetic first chapter for integration testing.")
    wait_label(out, "new-27-primary", "CI Primary")
    tap_label(out, "new-28-next-chapter", "Next chapter")
    tap_label(out, "new-29-next-consent", "Continue")
    wait_label(out, "new-30-second-body", "Original synthetic second chapter for integration testing.")
    # Same title and author are deliberately insufficient to identify another work.
    tap_label(out, "new-31-choose-unmatched", "Choose source")
    tap_label(out, "new-32-unmatched", "CI Unmatched")
    tap_label(out, "new-33-check-unmatched", "Continue")
    wait_label(out, "new-34-refused", "No verified matching work in that source.")
    wait_label(out, "new-35-primary-unchanged", "CI Primary")
    wait_label(out, "new-36-primary-body-unchanged", "Original synthetic second chapter for integration testing.")
    tap_label(out, "new-37-choose-alternate", "Choose source")
    tap_label(out, "new-38-alternate", "CI Alternate")
    tap_label(out, "new-39-catalog-consent", "Continue")
    tap_label(out, "new-40-alternate-toc-consent", "Continue")
    tap_label(out, "new-41-alternate-text-consent", "Continue")
    wait_label(out, "new-42-alternate", "CI Alternate")
    wait_label(out, "new-43-alternate-matched-chapter", "Original synthetic second chapter for integration testing.")
    shot(out, "novel-matched-source-switch")
    adb("shell", "am", "force-stop", PACKAGE)
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    tap_label(out, "new-44-relaunch", "Novels")
    tap_label(out, "new-45-bookshelf", "Bookshelf")
    wait_label(out, "new-46-primary-saved", "CI Primary")
    wait_label(out, "new-47-alternate-saved", "CI Alternate")
    tap_label(out, "new-48-reopen-alternate", "CI Alternate")
    tap_label(out, "new-49-alternate-resume-consent", "Continue")
    wait_label(out, "new-50-alternate-resume", "Continue at page 1")
    tap_label(out, "new-51-chapter-two", "CI Switch Two")
    tap_label(out, "new-52-resume-text-consent", "Continue")
    wait_label(out, "new-53-alternate-resumed-body", "Original synthetic second chapter for integration testing.")
    adb("shell", "am", "force-stop", PACKAGE)
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    tap_label(out, "new-54-novels", "Novels")
    tap_label(out, "new-55-sources", "Source management")
    wait_label(out, "new-55-sources-ready", "CI online sample")
    tap_source_action(out, "new-56-delete-primary", "Remove source: CI Primary")
    wait_label(out, "new-57-confirm-delete", "Remove source?")
    tap_label(out, "new-58-delete", "Remove source")
    wait_label(out, "new-59-deleted", "Source removed. Saved books kept.")
    tap_label(out, "new-60-return-bookshelf", "Bookshelf")
    wait_label(out, "new-61-missing-source", "Source unavailable; record kept")
    wait_label(out, "new-62-saved-book-title", "CI Switch Work")
    wait_label(out, "new-63-alternate-kept", "CI Alternate")
    # Two independent shelf records must survive (do not collapse equal titles).
    tree = dump(out, "new-64-shelf-after-removal")
    records = [node for node in tree.iter("node")
               if find_label(node, ["CI Switch Work"]) is node]
    if len(records) != 2:
        raise AssertionError("Expected two independent same-work records after deletion")
    shot(out, "novel-source-removed-shelf-kept")
    tap_label(out, "new-65-home", "Home")
    tap_label(out, "new-66-search", "Search online novels")
    wait_label(out, "new-67-history", "Recent searches")
    wait_label(out, "new-68-history-key", "PrimaryKey")
    (out / "integrated-novel-result.txt").write_text(
        "PASS: synthetic HTTPS home search, detail, shelf, TOC, reading, refused mismatched source, "
        "matched source switch, cold alternate chapter restoration and source removal preserving books; persistent search history.\n"
    )


def verify_app_log(data):
    text = data.decode("utf-8", errors="replace")
    if f"ANR in {PACKAGE}" in text:
        raise AssertionError("Venera ANR in logcat")
    if re.search(r"FATAL EXCEPTION[^\n]*\n(?:[^\n]*\n){0,2}[^\n]*Process: " +
                 re.escape(PACKAGE) + r"(?:,|:|\s)", text):
        raise AssertionError("Venera fatal exception in logcat")
    if re.search(r"E flutter[^\n]*Unhandled Exception", text):
        raise AssertionError("Unhandled Flutter exception in logcat")


def verify_local_book_ready(tree):
    """Only accept a completed native import with one saved page-2 title."""
    button = find_label(tree, ["Import TXT"])
    if (button is None or button.get("package") != PACKAGE
            or button.get("enabled") != "true"
            or button.get("clickable") != "true"):
        return False
    if find_label(tree, ["Dismiss import message"]) is not None:
        raise AssertionError("TXT reimport returned an import failure or missing-book message")
    titles = []
    for node in tree.iter("node"):
        if node.get("package") != PACKAGE:
            continue
        lines = [line.strip() for value in (node.get("text", ""), node.get("content-desc", ""))
                 for line in value.splitlines()]
        if "venera_ci_novel" in lines:
            titles.append(lines)
    if not titles:
        return False
    if len(titles) != 1 or "Page 2" not in titles[0]:
        raise AssertionError("TXT reimport duplicated a book or lost the saved page")
    return True


def wait_local_book_ready(out, step, timeout=50):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            tree = dump(out, step)
        except (subprocess.SubprocessError, ET.ParseError):
            time.sleep(1)
            continue
        if verify_local_book_ready(tree):
            return
        time.sleep(1)
    raise AssertionError("Timed out waiting for local TXT reimport to complete")


def run(out):
    if adb("shell", "getprop", "ro.kernel.qemu").strip() != b"1":
        raise AssertionError("Refusing to test a non-emulator device")
    # Created fixture, not copyrighted/user data; force two logical pages.
    fixture = out / "venera_ci_novel.txt"
    fixture.write_text("Venera CI first page.\n" + "A" * 1780 +
                       "\nVenera CI second page.\n" + "B" * 20, encoding="utf-8")
    adb("shell", "mkdir", "-p", "/sdcard/Download")
    adb("push", str(fixture), "/sdcard/Download/venera_ci_novel.txt")
    tap(wait_label(out, "01-home", "Novels", recover_launcher=True))
    wait_label(out, "02-novel-main", "Novel home")
    tap_label(out, "02-bookshelf", "Bookshelf")
    wait_label(out, "02-library", "Novel library")
    tap_label(out, "02a-switch-comics", "Comics")
    wait_label(out, "02b-comic-home", "Home")
    tap_label(out, "02c-switch-novels", "Novels")
    wait_label(out, "02d-novel-home", "Novel library")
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
    tap_label(out, "12-relaunch-home", "Novels")
    wait_label(out, "12-novel-main", "Novel home")
    tap_label(out, "12-bookshelf", "Bookshelf")
    tap_label(out, "13-reloaded-book", "venera_ci_novel")
    wait_label(out, "14-restored-page", "2 / 2")
    shot(out, "reader-restored-page")
    # Reimport the exact same local fixture after marking favorite. Neither
    # storage identity, page 2 nor favorite state may be replaced by reimport.
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    tap_label(out, "14a-favorite-local", "Toggle favorite")
    wait_local_book_ready(out, "14b-favorite-save-complete")
    tap_label(out, "14c-favorites-before", "Favorites")
    wait_label(out, "14c-favorites-screen", "Novel favorites")
    wait_label(out, "14d-favorite-visible", "venera_ci_novel")
    tap_label(out, "14e-back-bookshelf", "All books")
    wait_label(out, "14e-library-screen", "Novel library")
    tap_label(out, "14f-reimport-same-txt", "Import TXT")
    select_download(out, "14g-reimport-picker", "venera_ci_novel.txt")
    wait_local_book_ready(out, "14h-reimport-one-book-page-two")
    tap_label(out, "14i-favorites-after", "Favorites")
    wait_label(out, "14i-favorites-screen", "Novel favorites")
    tap_label(out, "14j-favorite-book-retained", "venera_ci_novel")
    wait_label(out, "14k-reimport-restored-page", "2 / 2")
    shot(out, "reader-reimport-page-and-favorite")
    run_catalog_test(out)
    online_ref = os.environ.get('VENERA_ONLINE_FIXTURE_REF')
    if online_ref:
        run_online_test(out, online_ref)
        run_integrated_novel_test(out, online_ref)
    else:
        (out / 'online-result.txt').write_text('NOT RUN: no authorized pinned fixture ref provided\\n')
    log = adb("logcat", "-d", "-v", "threadtime", timeout=60)
    (out / "logcat.txt").write_bytes(log)
    verify_app_log(log)
    (out / "result.txt").write_text(
        "PASS: real TXT import, page navigation, cold restoration and same-TXT reimport preserving favorite/page; "
        "real JSON import, disabled descriptor, cancelled replacement, "
        "cold catalog restoration, unchanged book progress and preview consent cancellation.\n"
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
