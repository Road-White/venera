"""Release APK black-box checks. Only run on the workflow's disposable AVD."""
import hashlib
import os
import pathlib
import re
import secrets
import struct
import sys
import zlib

from novel_android_e2e import (PACKAGE, adb, dump, find_bounds, find_label,
                               shot, tap, verify_app_log, wait_label)

ROOT = f"/sdcard/Android/data/{PACKAGE}/files/local"
DISK = "Also remove files on disk"
RELATED = "Remove local favorite and history"
REFUSAL = "Cannot verify a private comic folder. Uncheck disk removal to remove only the record."
PICKERS = {"com.google.android.documentsui", "com.android.documentsui"}


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def require_disposable():
    require(os.getenv("GITHUB_ACTIONS") == "true" and
            os.getenv("RUNNER_ENVIRONMENT") == "github-hosted", "Requires a hosted CI runner")
    for key, expected in [("ro.kernel.qemu", b"1"), ("ro.build.version.sdk", b"35"),
                          ("ro.product.cpu.abi", b"x86_64")]:
        require(adb("shell", "getprop", key).strip() == expected, f"Unexpected {key}")
    require(adb("emu", "avd", "name").splitlines()[0] == b"venera-ci-test", "Wrong AVD")


def png(color):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    return (b"\x89PNG\r\n\x1a\n" +
            chunk(b"IHDR", struct.pack(">IIBBBBB", 64, 96, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress((b"\0" + color * 64) * 96)) + chunk(b"IEND", b""))


def children(path):
    return set(adb("shell", "ls", "-A1", path).decode().splitlines())


def fixture(out, parent, name):
    # mkdir without -p must succeed: never adopt an existing directory.
    path = f"{parent}/{name}"
    data = png(secrets.token_bytes(3))
    local = out / f"{name}.png"
    local.write_bytes(data)
    adb("shell", "mkdir", path)
    adb("push", str(local), path + "/1.png")
    verify_file(out, path, data)
    return data


def verify_file(out, path, data):
    require(children(path) == {"1.png"}, "Unexpected folder contents")
    require(adb("exec-out", "cat", path + "/1.png") == data, "Image bytes changed")
    with (out / "disk.txt").open("a") as log:
        print(path, hashlib.sha256(data).hexdigest(), file=log)


def app(out, step, label):
    node = wait_label(out, step, label)
    require(node.get("package") == PACKAGE, f"Not Venera at {step}")
    return node


def local_header(home):
    # The Local semantics bounds include the horizontal list. Tap its header.
    find_bounds(home)
    x, y, right, bottom = map(int, re.findall(r"\d+", home.get("bounds")))
    return str(x + (right-x)//4), str(y + (bottom-y)//8)


def library(out, step, names, absent=(), restart=False):
    if restart:
        adb("shell", "am", "force-stop", PACKAGE)
        adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    home = app(out, step + "-home", "Local")
    require(home.get("content-desc", "").split() == ["Local", str(len(names))],
            f"Unexpected home count at {step}")
    adb("shell", "input", "tap", *local_header(home))
    app(out, step, "Sort")
    tree = dump(out, step)
    for name in names:
        require(find_label(tree, [name]) is not None, f"Missing {name}")
    for name in absent:
        require(find_label(tree, [name]) is None, f"Unexpected {name}")
    shot(out, step)


def checkbox(out, step, label, checked):
    node = app(out, step, label)
    require(node.get("checkable") == "true" and node.get("checked") == "true",
            f"Expected enabled default for {label}")
    if not checked:
        tap(node)
        changed = app(out, step + "-off", label)
        require(changed.get("checked") == "false", f"Did not uncheck {label}")


def delete(out, name, files, *, refused=False):
    item = app(out, name + "-item", name)
    x, y = find_bounds(item)
    adb("shell", "input", "swipe", x, y, x, y, "900")
    app(out, name + "-selection", "Invert Selection")
    tree = dump(out, name + "-selection")
    require(find_label(tree, ["1"]) is not None and find_label(tree, [name]) is not None,
            "Expected one selected fixture")
    tap(app(out, name + "-more", "more"))
    tap(app(out, name + "-menu", "Delete"))
    checkbox(out, name + "-related", RELATED, False)
    checkbox(out, name + "-files", DISK, files)
    confirm = app(out, name + "-confirm", "Confirm")
    shot(out, name + "-confirm")
    tap(confirm)
    if refused:
        app(out, name + "-failure", "Deleted: 0/1")
        tree = dump(out, name + "-failure")
        require(find_label(tree, [name]) is not None and find_label(tree, [REFUSAL]) is not None,
                "Missing named unsafe-directory feedback")
        shot(out, name + "-failure")
        tap(app(out, name + "-ack", "OK"))
    else:
        # Wait until the selection toolbar has closed before killing the process.
        app(out, name + "-after", "Sort")
        tree = dump(out, name + "-after")
        require(find_label(tree, [name, "Deleted: 0/1"]) is None, "Item not removed")
        shot(out, name + "-after")


def picker(out, step, *labels):
    node = wait_label(out, step, *labels, timeout=8, optional=True)
    if node is not None and node.get("package") in PICKERS:
        return node
    return None


def grant_target(tree, name):
    allow = find_label(tree, ["Allow", "ALLOW"])
    if allow is None or allow.get("package") not in PICKERS:
        return None
    for node in tree.iter("node"):
        text = node.get("text", "")
        if (node.get("package") == allow.get("package") and re.search(r"(?<![\w.-])" + re.escape(name) + r"(?![\w.-])", text)
                and re.search(r"\bvenera\b", text, re.I) and "access" in text.lower()):
            return allow
    return None


def saf(out, name, retained):
    # Only an in-place import. Changing the app's storage root migrates and
    # clears the old library, which is outside the scope of this probe.
    data = fixture(out, "/sdcard/Download", name)
    adb("shell", "am", "force-stop", PACKAGE)
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    tap(app(out, "saf-home", "Import"))
    app(out, "saf-single", "Single Comic")
    checkbox(out, "saf-copy", "Copy to app local path", False)
    tap(app(out, "saf-import", "Select"))
    folder = picker(out, "saf-start", name)
    if folder is None:
        drawer = picker(out, "saf-drawer", "Show roots", "Open navigation drawer", "Open from")
        if drawer is None:
            return "NOT RUN: no safe picker navigation"
        tap(drawer)
        downloads = picker(out, "saf-downloads", "Downloads")
        if downloads is None:
            return "NOT RUN: no Downloads root"
        tap(downloads)
        folder = picker(out, "saf-folder", name)
    if folder is None:
        return "NOT RUN: exact test folder unavailable"
    tap(folder)
    use = picker(out, "saf-use", "Use this folder", "USE THIS FOLDER")
    tree = dump(out, "saf-target")
    if use is None or find_label(tree, [name]) is None or find_label(tree, ["1.png"]) is None:
        return "NOT RUN: could not verify selected folder"
    shot(out, "saf-target")
    tap(use)
    picker(out, "saf-grant", "Allow", "ALLOW")
    button = grant_target(dump(out, "saf-grant"), name)
    if button is None:
        return "NOT RUN: grant prompt did not identify both app and fixture"
    shot(out, "saf-grant")
    tap(button)
    app(out, "saf-imported", "Import")
    library(out, "saf-library", [retained, name])
    delete(out, name, True, refused=True)
    library(out, "saf-restart", [retained, name], restart=True)
    verify_file(out, f"/sdcard/Download/{name}", data)
    return "PASS: SAF in-place import refused external deletion; file and record retained"


def run(out):
    (out / "saf.txt").write_text("NOT RUN: managed SAF root migration excluded; external probe pending\n")
    wait_label(out, "home", "Import", recover_launcher=True)
    require(app(out, "initial", "Local").get("content-desc") == "Local\n0", "Library not empty")
    require(children(ROOT) == {".nomedia"}, "Expected the fresh app-created library only")
    suffix = secrets.token_hex(3)
    keep, remove, missing, moved = [letter + suffix for letter in "KRMX"]
    data = {n: fixture(out, ROOT, n) for n in (keep, remove, missing)}
    require(children(ROOT) == set(data) | {".nomedia"}, "Unexpected directory before scan")
    tap(app(out, "home-import", "Import"))
    tap(app(out, "restore", "Restore local downloads"))
    tap(app(out, "select", "Select"))
    app(out, "imported", "Import")
    library(out, "all", [keep, remove, missing])
    delete(out, keep, False)
    library(out, "kept", [remove, missing], [keep], restart=True)
    verify_file(out, f"{ROOT}/{keep}", data[keep])
    verify_file(out, f"{ROOT}/{remove}", data[remove])
    delete(out, remove, True)
    library(out, "removed", [missing], [keep, remove], restart=True)
    listing = children(ROOT)
    require(listing == {keep, missing, ".nomedia"}, "Unexpected disk state")
    (out / "after-delete.txt").write_text("\n".join(sorted(listing)))
    verify_file(out, f"{ROOT}/{keep}", data[keep])
    verify_file(out, f"{ROOT}/{missing}", data[missing])
    # Simulate external storage loss without removing a single file via adb.
    adb("shell", "mv", f"{ROOT}/{missing}", f"{ROOT}/{moved}")
    delete(out, missing, True, refused=True)
    library(out, "failure-restart", [missing], [keep, remove], restart=True)
    verify_file(out, f"{ROOT}/{moved}", data[missing])
    verify_file(out, f"{ROOT}/{keep}", data[keep])
    (out / "ordinary.txt").write_text("PASS: restore, record-only, files, missing folder and cold restarts\n")
    result = saf(out, "S" + suffix, missing)
    (out / "saf.txt").write_text(result + "\nNOT RUN: managed SAF root migration/deletion\n")
    print(result)
    verify_app_log(adb("logcat", "-d", "-v", "threadtime", timeout=60))
    print((out / "ordinary.txt").read_text().strip())


if __name__ == "__main__":
    require_disposable()
    output = pathlib.Path(sys.argv[1])
    output.mkdir(parents=True, exist_ok=True)
    try:
        run(output)
    finally:
        (output / "logcat.txt").write_bytes(adb("logcat", "-d", "-v", "threadtime", timeout=60))
        shot(output, "final")
