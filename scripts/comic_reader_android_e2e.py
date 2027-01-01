#!/usr/bin/env python3
"""Native comic E2E candidate. RUN ONLY on the fresh hosted venera-ci-test AVD.

This script is independent of novel/local deletion E2E. Do not reuse an AVD
containing earlier test records. No user files, sources or network are needed.
"""
import hashlib
import json
import pathlib
import re
import secrets
import struct
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
import zipfile
import zlib

from local_delete_android_e2e import ROOT, PICKERS, children, png, require, require_disposable
from novel_android_e2e import PACKAGE, adb, verify_app_log

COLORS = [(230, 30, 35), (31, 211, 45), (31, 65, 225)]
PNG_SIG = b"\x89PNG\r\n\x1a\n"
REMOTE_XML = f"/data/local/tmp/venera-comic-ci-{secrets.token_hex(6)}.xml"


def make_cbz(path, title):
    """Three original solid-color pages + a distinct original cover."""
    with zipfile.ZipFile(path, "x", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("cover.png", png(bytes((245, 210, 35))))
        for index, color in enumerate(COLORS, 1):
            archive.writestr(f"{index}.png", png(bytes(color)))
        archive.writestr("metadata.json", json.dumps({
            "title": title, "author": "original CI fixture",
            "tags": ["synthetic"], "chapters": None,
        }))
    with zipfile.ZipFile(path) as archive:
        require(archive.testzip() is None, "Fixture archive CRC failure")
        require(set(archive.namelist()) ==
                {"cover.png", "1.png", "2.png", "3.png", "metadata.json"},
                "Fixture archive member mismatch")


def paeth(a, b, c):
    p = a + b - c
    distances = abs(p - a), abs(p - b), abs(p - c)
    return (a, b, c)[distances.index(min(distances))]


def parse_png(data):
    """Decode Android screencap's ordinary non-interlaced 8-bit RGB/RGBA PNG."""
    require(data.startswith(PNG_SIG), "Invalid screenshot PNG")
    pos = len(PNG_SIG)
    payload = bytearray()
    header = None
    ended = False
    while pos + 12 <= len(data):
        n = struct.unpack_from(">I", data, pos)[0]
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + n]
        require(len(body) == n and pos + 12 + n <= len(data), "Truncated PNG")
        crc = struct.unpack_from(">I", data, pos + 8 + n)[0]
        require(zlib.crc32(kind + body) == crc, "PNG CRC mismatch")
        pos += n + 12
        if kind == b"IHDR":
            require(header is None and n == 13, "Invalid PNG header")
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            payload.extend(body)
        elif kind == b"IEND":
            ended = True
            break
    require(header is not None and ended, "Incomplete screenshot PNG")
    w, h, depth, color, compression, filtering, interlace = header
    require(0 < w <= 4096 and 0 < h <= 4096 and depth == 8 and color in (2, 6)
            and compression == filtering == interlace == 0, "Unsupported screenshot format")
    bpp = 3 if color == 2 else 4
    stride = w * bpp
    expected = h * (stride + 1)
    decompressor = zlib.decompressobj()
    raw = decompressor.decompress(payload, expected + 1)
    require(len(raw) == expected and decompressor.eof and not decompressor.unconsumed_tail,
            "Unexpected screenshot data size")
    previous = bytearray(stride)
    rows = []
    for y in range(h):
        offset = y * (stride + 1)
        filter_type = raw[offset]
        require(filter_type <= 4, "Invalid PNG filter")
        row = bytearray(raw[offset + 1:offset + 1 + stride])
        if filter_type == 1:
            for x in range(bpp, stride):
                row[x] = (row[x] + row[x-bpp]) & 255
        elif filter_type == 2:
            row = bytearray((a+b)&255 for a,b in zip(row, previous))
        elif filter_type in (3, 4):
            for x in range(stride):
                a = row[x-bpp] if x >= bpp else 0
                b = previous[x]
                c = previous[x-bpp] if x >= bpp else 0
                predictor = (a+b)//2 if filter_type == 3 else paeth(a,b,c)
                row[x] = (row[x]+predictor)&255
        rows.append(row)
        previous = row
    return w, h, bpp, rows


def center_matches(parsed, rgb, tolerance=10):
    w, h, bpp, rows = parsed
    samples = []
    for yn in (46, 50, 54):
        for xn in (46, 50, 54):
            x, y = w * xn // 100, h * yn // 100
            samples.append(tuple(rows[y][x*bpp:x*bpp+3]))
    return sum(all(abs(a-b) <= tolerance for a,b in zip(sample, rgb))
               for sample in samples) >= 8


def bounds(node):
    raw = node.get("bounds", "")
    if not re.fullmatch(r"\[\d+,\d+\]\[\d+,\d+\]", raw):
        return None
    x1,y1,x2,y2 = map(int, re.findall(r"\d+", raw))
    return (x1,y1,x2,y2) if x2 > x1 and y2 > y1 else None


def center(node):
    x1,y1,x2,y2 = bounds(node)
    return (x1+x2)//2, (y1+y2)//2


def eligible(node, packages):
    return (node.get("package") in packages and node.get("enabled") == "true"
            and node.get("visible-to-user") != "false" and bounds(node) is not None)


def labels(node):
    return {s.strip() for key in ("text", "content-desc")
            for s in node.get(key, "").splitlines() if s.strip()}


def verified_click(node, packages, parents):
    # Android Flutter Tooltip may expose a non-clickable labelled wrapper
    # around one unlabelled actual button. Only its exact same-bounds,
    # same-package, enabled, clickable child can validate this label.
    if not eligible(node, packages):
        return False
    if node.get("clickable") == "true":
        return True
    children = [
        child for child in node
        if eligible(child, packages)
        and child.get("package") == node.get("package")
        and child.get("clickable") == "true"
        and child.get("class") == "android.widget.Button"
        and not labels(child)
        and bounds(child) == bounds(node)
    ]
    if len(children) == 1:
        return len(list(node)) == 1
    if children:
        return False
    # Text in a DocumentsUI file card can be non-clickable while its
    # containing card is clickable. Require that exact same-package card.
    parent = parents.get(node)
    nx, ny = center(node)
    while parent is not None and eligible(parent, packages):
        if parent.get("package") != node.get("package"):
            return False
        if parent.get("clickable") == "true":
            x1,y1,x2,y2 = bounds(parent)
            return x1 <= nx <= x2 and y1 <= ny <= y2
        parent = parents.get(parent)
    return False


def choose(tree, names, packages, *, clickable=False):
    parents = {child: parent for parent in tree.iter() for child in parent}
    candidates = [n for n in tree.iter("node") if eligible(n, packages)
                  and labels(n).intersection(names)
                  and (not clickable or verified_click(n, packages, parents))]
    # The reader renders the text twice (stroke/fill) at identical bounds. For
    # read-only proof, identical bounds are allowed; clicks require uniqueness.
    if len(candidates) == 1:
        return candidates[0]
    if not clickable and candidates and len({bounds(n) for n in candidates}) == 1:
        return candidates[0]
    return None


def row_action(tree, text, button_name=None):
    label = choose(tree, {text}, {PACKAGE})
    if label is None:
        return None
    x1,y1,x2,y2 = bounds(label)
    result = []
    parents = {child: parent for parent in tree.iter() for child in parent}
    for node in tree.iter("node"):
        if not eligible(node, {PACKAGE}):
            continue
        if button_name is None:
            if node.get("clickable") != "true":
                continue
        elif not verified_click(node, {PACKAGE}, parents):
            continue
        x,y = center(node)
        if x <= x2 or not y1 <= y <= y2:
            continue
        if button_name is None:
            if labels(node):
                continue
        elif button_name not in labels(node):
            continue
        result.append(node)
    return result[0] if len(result) == 1 else None


def dump(out, step):
    adb("shell", "uiautomator", "dump", REMOTE_XML)
    data = adb("exec-out", "cat", REMOTE_XML)
    (out / f"{step}.xml").write_bytes(data)
    return ET.fromstring(data)


def screen(out, step):
    data = adb("exec-out", "screencap", "-p")
    parsed = parse_png(data)
    (out / f"{step}.png").write_bytes(data)
    return parsed


def wait_node(out, step, names, packages={PACKAGE}, *, click=False, timeout=45,
              optional=False):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            tree = dump(out, step)
            node = choose(tree, set(names), packages, clickable=click)
            if node is not None:
                return node
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(1)
    if optional:
        return None
    raise AssertionError(f"{step}: no unique eligible UI label {names}")


def tap(node):
    require(bounds(node) is not None, "Unsafe tap bounds")
    adb("shell", "input", "tap", *map(str, center(node)))


def action(out, step, *names, packages={PACKAGE}):
    tap(wait_node(out, step, names, packages, click=True))


def verified_row_action(out, step, text, button_name=None):
    wait_node(out, step, [text])
    target = row_action(dump(out, step), text, button_name)
    require(target is not None, f"Cannot identify a single action in row: {text}")
    screen(out, step)
    tap(target)


def folder_field(tree, expected_text="", *, focused=False):
    """Only resolve the single editable input in the exact New Folder dialog."""
    parents = {child: parent for parent in tree.iter() for child in parent}
    title = choose(tree, {"New Folder"}, {PACKAGE})
    create = choose(tree, {"Create"}, {PACKAGE}, clickable=True)
    importer = choose(tree, {"Import from file"}, {PACKAGE}, clickable=True)
    dismiss = choose(tree, {"Dismiss"}, {PACKAGE}, clickable=True)
    if any(node is None for node in (title, create, importer, dismiss)):
        return None
    parent = parents.get(title)
    if parent is None or not eligible(parent, {PACKAGE}):
        return None
    if parents.get(create) is not parent or parents.get(importer) is not parent:
        return None
    candidates = [node for node in tree.iter("node")
                  if node.get("class") == "android.widget.EditText"
                  and eligible(node, {PACKAGE})]
    if len(candidates) != 1:
        return None
    field = candidates[0]
    if (parents.get(field) is not parent
            or field.get("focusable") != "true"
            or field.get("clickable") != "true"
            or field.get("password") != "false"
            or field.get("text", "") != expected_text
            or field.get("content-desc", "") not in ("", "Folder Name")
            or field.get("focused") != ("true" if focused else "false")):
        return None
    return field


def wait_folder_field(out, step, expected_text="", *, focused=False):
    deadline = time.monotonic() + 45
    while time.monotonic() < deadline:
        try:
            field = folder_field(dump(out, step), expected_text, focused=focused)
            if field is not None:
                return field
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(1)
    raise AssertionError(f"{step}: cannot verify exact New Folder EditText and focus")


def select_fixture(out, filename):
    require(re.fullmatch(r"ComicCI[0-9a-f]{12}\.cbz", filename) is not None,
            "Unexpected fixture name")
    target = wait_node(out, "picker-recent", [filename], PICKERS, click=True,
                       timeout=8, optional=True)
    if target is None:
        action(out, "picker-roots", "Show roots", "Open navigation drawer", "Open from",
               packages=PICKERS)
        action(out, "picker-downloads", "Downloads", packages=PICKERS)
        target = wait_node(out, "picker-file", [filename], PICKERS, click=True)
    # Never click a generic file label or switch to any non-system picker.
    require(target.get("package") in PICKERS and filename in labels(target),
            "Unverified fixture picker")
    screen(out, "picker-selected")
    tap(target)


def immersive_button(tree):
    nodes = list(tree.iter("node"))
    if not nodes or any(n.get("package") != "android" for n in nodes):
        return None
    expected = {
        "android:id/immersive_cling_title": "Viewing full screen",
        "android:id/immersive_cling_description": "To exit, swipe down from the top of your screen",
        "android:id/ok": "Got it",
    }
    labelled = [n for n in nodes if labels(n) or n.get("clickable") == "true"]
    if len(labelled) != 3 or {n.get("resource-id"): n.get("text") for n in labelled} != expected:
        return None
    button = next(n for n in labelled if n.get("resource-id") == "android:id/ok")
    parents = {child: parent for parent in tree.iter() for child in parent}
    if (any(not eligible(n, {"android"}) or parents.get(n) is not parents.get(button)
            for n in labelled)
            or button.get("class") != "android.widget.Button"
            or button.get("clickable") != "true"):
        return None
    return button


APP_FOCUS = (r"mCurrentFocus=Window\{[0-9a-f]+ u0 "
             + re.escape(PACKAGE) + r"/(?:\.MainActivity|"
             + re.escape(PACKAGE) + r"\.MainActivity)\}")


def focus_line(window_dump):
    lines = [line.strip() for line in window_dump.splitlines() if "mCurrentFocus=" in line]
    return lines[0] if len(lines) == 1 else ""


def immersive_context(window_dump, log):
    """Require one live Android confirmation window corroborated by its log."""
    focus = focus_line(window_dump)
    prefix = re.compile(r"^\s*Window #\d+ Window\{([0-9a-f]+) u0 (.+?)\}:\s*$", re.M)
    windows = list(prefix.finditer(window_dump))
    candidates = [(i, m) for i, m in enumerate(windows)
                  if m.group(2) == "ImmersiveModeConfirmation"]
    if len(candidates) != 1:
        return None
    index, match = candidates[0]
    token = "Window{" + match.group(1) + " u0 ImmersiveModeConfirmation}"
    block = window_dump[match.end(): windows[index+1].start() if index+1 < len(windows) else len(window_dump)]
    # The system education overlay may be non-focusable. In that case exact
    # Venera activity focus is required in addition to the visible live window.
    if focus != "mCurrentFocus=" + token and not re.fullmatch(APP_FOCUS, focus):
        return None
    if ("mHasSurface=true" not in block
            or not ("isOnScreen=true" in block or "isVisible=true" in block)):
        return None
    if " D CoreBackPreview: " + token + ":" not in log:
        return None
    return token, focus


def verify_comic_log(data):
    verify_app_log(data)
    text = data.decode("utf-8", errors="replace")
    # The existing global gate recognizes fatal/ANR and Unhandled Exception.
    # Catch the actual logged Reader callback regression too.
    if (re.search(r"type .+ is not a subtype of type 'String'", text)
            and "LocalFavoritesManager.markAsRead" in text):
        raise AssertionError("Reader follow-up favorite callback type error")


def app_pid():
    pid = adb("shell", "pidof", PACKAGE).strip()
    require(re.fullmatch(rb"[0-9]+", pid) is not None, "Expected a unique Venera PID")
    return pid


def acknowledge_immersive(out, tree, pid, ack):
    require(not ack["attempted"], "No second immersive prompt acknowledgement")
    require_disposable()
    require(app_pid() == pid, "Reader PID changed before immersive confirmation")
    first = immersive_button(tree)
    require(first is not None, "Unrecognized system overlay")
    (out / "immersive-before.xml").write_bytes(ET.tostring(tree))
    windows = adb("shell", "dumpsys", "window", timeout=10).decode()
    log = adb("logcat", "-d", "-v", "threadtime", timeout=60)
    (out / "immersive-window-before.txt").write_text(windows)
    (out / "immersive-log-before.txt").write_bytes(log)
    verify_comic_log(log)
    context = immersive_context(windows, log.decode("utf-8", errors="replace"))
    require(context is not None, "Unverified ImmersiveModeConfirmation window or focus")
    screen(out, "immersive-before")
    # Recheck exact UI, window, focus and PID immediately before the one tap.
    second = immersive_button(dump(out, "immersive-recheck"))
    recheck = adb("shell", "dumpsys", "window", timeout=10).decode()
    (out / "immersive-window-recheck.txt").write_text(recheck)
    require(second is not None and bounds(second) == bounds(first)
            and immersive_context(recheck, log.decode("utf-8", errors="replace")) == context
            and app_pid() == pid, "Immersive confirmation changed before tap")
    ack["attempted"] = True
    tap(second)
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        after = dump(out, "immersive-after")
        windows_after = adb("shell", "dumpsys", "window", timeout=10).decode()
        (out / "immersive-window-after.txt").write_text(windows_after)
        require(app_pid() == pid, "Reader PID changed after immersive acknowledgement")
        if (immersive_button(after) is None and re.fullmatch(APP_FOCUS, focus_line(windows_after))
                and any(n.get("package") == PACKAGE for n in after.iter("node"))):
            screen(out, "immersive-after")
            return
        time.sleep(1)
    raise AssertionError("Immersive confirmation did not return to the same reader")


def check_page(out, step, number, pid, ack):
    deadline = time.monotonic() + 45
    while time.monotonic() < deadline:
        require(app_pid() == pid, "Reader PID changed during page verification")
        try:
            tree = dump(out, step)
        except (subprocess.SubprocessError, ET.ParseError):
            time.sleep(1)
            continue
        if immersive_button(tree) is not None:
            require(number == 1 and not ack["attempted"],
                    "Unexpected repeated or late immersive prompt")
            # A failed acknowledgement cannot be retried as a normal page poll.
            acknowledge_immersive(out, tree, pid, ack)
            deadline = time.monotonic() + 45
            continue
        node = choose(tree, {f"{number}/3"}, {PACKAGE})
        if node is not None:
            parsed = screen(out, step)
            if center_matches(parsed, COLORS[number-1]):
                return parsed[:2]
        time.sleep(1)
    raise AssertionError(f"Reader {step}: page number and real colored image do not agree")


def wait_single_import(out):
    deadline = time.monotonic() + 45
    while time.monotonic() < deadline:
        try:
            home = choose(dump(out, "import-count"), {"Local"}, {PACKAGE})
            if home is not None and home.get("content-desc") == "Local\n1":
                return
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(1)
    raise AssertionError("Fresh library did not register exactly the synthetic import")


def sandbox_denied(error):
    return isinstance(error, subprocess.CalledProcessError) and b"Permission denied" in (error.output or b"")


def verify_imported_bytes(out, title, archive):
    """Read only the fresh AVD's sole synthetic imported comic directory."""
    require(re.fullmatch(r"ComicCI[0-9a-f]{12}", title) is not None,
            "Unexpected generated local comic name")
    evidence = out / "imported-bytes.txt"
    try:
        require(children(ROOT) == {".nomedia", title},
                "Library directory does not identify the sole synthetic import")
        parent = ROOT + "/" + title
        expected_names = {"cover.png", "1.png", "2.png", "3.png"}
        require(children(parent) == expected_names, "Imported page file set differs")
        with zipfile.ZipFile(archive) as source:
            rows = []
            for name in sorted(expected_names):
                path = parent + "/" + name
                adb("shell", "test", "!", "-L", path)
                actual = adb("exec-out", "cat", path)
                expected = source.read(name)
                require(actual == expected, f"Imported image bytes differ: {name}")
                rows.append(f"{name} {hashlib.sha256(actual).hexdigest()}")
        evidence.write_text("PASS: original CBZ pages and cover copied exactly\n" + "\n".join(rows) + "\n")
    except subprocess.CalledProcessError as error:
        if not sandbox_denied(error):
            raise
        evidence.write_text("NOT RUN: normal release sandbox denied read; UI proof remains mandatory\n")


def open_library(out, step, title):
    home = wait_node(out, step + "-local", ["Local"])
    require(home.get("content-desc", "").split() == ["Local", "1"],
            "Fresh library did not contain exactly the single imported book")
    x1,y1,x2,y2 = bounds(home)
    adb("shell", "input", "tap", str(x1+(x2-x1)//4), str(y1+(y2-y1)//8))
    wait_node(out, step + "-grid", ["Sort"])
    action(out, step + "-book", title)


def run(out):
    require_disposable()
    require(children(ROOT) == {".nomedia"}, "Expected untouched fresh app library")
    wait_node(out, "mode", ["Comics"])
    wait_node(out, "home", ["Import"])
    home = wait_node(out, "fresh-local", ["Local"])
    require(home.get("content-desc") == "Local\n0", "Expected empty library")

    suffix = secrets.token_hex(6)
    title = "ComicCI" + suffix
    folder = "FavoriteCI" + suffix
    filename = title + ".cbz"
    archive = out / filename
    make_cbz(archive, title)
    target = "/sdcard/Download/" + filename
    adb("shell", "test", "!", "-e", target)
    adb("push", str(archive), target)
    require(adb("exec-out", "cat", target) == archive.read_bytes(), "Fixture changed")
    (out / "fixture-sha256.txt").write_text(hashlib.sha256(archive.read_bytes()).hexdigest() + "\n")

    action(out, "favorites-tab", "Favorites")
    action(out, "folder-selector", "Folders")
    action(out, "local-folder-menu", "Local folder options")
    action(out, "create-folder", "Create Folder")
    wait_node(out, "new-folder-dialog", ["New Folder"])
    field = wait_folder_field(out, "folder-name-empty")
    tap(field)
    wait_folder_field(out, "folder-name-focused", focused=True)
    require(re.fullmatch(r"FavoriteCI[0-9a-f]{12}", folder) is not None,
            "Unexpected generated folder name")
    adb("shell", "input", "text", folder)
    wait_folder_field(out, "folder-name-entered", folder, focused=True)
    action(out, "folder-create-confirm", "Create")
    action(out, "folder-created", folder)
    action(out, "home-again", "Home")
    action(out, "import", "Import")
    action(out, "import-archive", "An archive file")
    action(out, "favorite-selector", "Select a folder")
    action(out, "favorite-folder-selected", folder)
    action(out, "import-select", "Select")
    select_fixture(out, filename)
    wait_node(out, "import-finished", ["Import"])
    wait_single_import(out)
    verify_imported_bytes(out, title, archive)
    reader_pid = app_pid()
    ack = {"attempted": False}
    open_library(out, "open-import", title)
    w,h = check_page(out, "reader-page-one", 1, reader_pid, ack)
    # Fresh app defaults to left-to-right gallery with tap-to-turn. Prove the
    # first actual image and page before sending the edge tap.
    adb("shell", "input", "tap", str(85*w//100), str(h//2))
    check_page(out, "reader-page-two", 2, reader_pid, ack)
    # History write debounce is 1s. Wait before the actual app force-stop.
    time.sleep(3)
    before = adb("shell", "pidof", PACKAGE).strip()
    require(bool(before), "Reader process missing before restart")
    require_disposable()
    adb("shell", "am", "force-stop", PACKAGE)
    started = adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    (out / "restart.txt").write_bytes(started)
    require(b"Status: ok" in started, "App restart failed")
    after = adb("shell", "pidof", PACKAGE).strip()
    require(bool(after) and before != after, "App PID did not change")
    wait_node(out, "restart-mode", ["Comics"])
    action(out, "restart-favorites", "Favorites")
    # The previously selected folder may already be visible. If not, use its
    # explicit folder selector, never an arbitrary coordinate.
    if wait_node(out, "favorite-book", [title], timeout=8, optional=True) is None:
        action(out, "restart-folders", "Folders")
        action(out, "restart-folder-name", folder)
        wait_node(out, "favorite-book", [title])
    screen(out, "favorite-persisted")
    action(out, "restart-home", "Home")
    open_library(out, "restart-local", title)
    check_page(out, "reader-resumed-page-two", 2, after, ack)


if __name__ == "__main__":
    require(len(sys.argv) == 2, "Usage: comic_reader_android_e2e.py output-dir")
    # Check before performing any device mutation. No cleanup or permission
    # changes on a device; the CI runner destroys its own disposable AVD.
    require_disposable()
    evidence = pathlib.Path(sys.argv[1])
    evidence.mkdir(parents=True, exist_ok=False)
    try:
        run(evidence)
        log = adb("logcat", "-d", "-v", "threadtime", timeout=60)
        (evidence / "comic-logcat.txt").write_bytes(log)
        verify_comic_log(log)
        (evidence / "comic-result.txt").write_text(
            "PASS: actual CBZ import, rendered colored pages 1 and 2, user-created favorite folder, "
            "force-stop/relaunch with different PID, favorite and page 2 restored.\n"
        )
    except Exception:
        try:
            screen(evidence, "failed")
            dump(evidence, "failed")
            (evidence / "comic-logcat.txt").write_bytes(
                adb("logcat", "-d", "-v", "threadtime", timeout=60))
        except Exception as capture_error:
            (evidence / "capture-error.txt").write_text(str(capture_error))
        raise
