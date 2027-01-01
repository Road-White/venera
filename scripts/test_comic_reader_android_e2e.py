import pathlib
import struct
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile
import zlib

from unittest.mock import patch
import comic_reader_android_e2e as runner


def node(text="", box="[0,0][40,20]", package=runner.PACKAGE, click="true"):
    return ET.Element("node", {
        "text": text, "bounds": box, "package": package, "clickable": click,
        "enabled": "true", "visible-to-user": "true",
    })


def rgb_png(color, channels=3):
    w,h = 5,5
    row = bytes(color) * w
    previous = bytes(len(row))
    raw = bytearray()
    for mode in range(h):
        raw.append(mode)
        for x, value in enumerate(row):
            a = row[x-channels] if x >= channels else 0
            b = previous[x]
            c = previous[x-channels] if x >= channels else 0
            predictor = (0, a, b, (a+b)//2, runner.paeth(a,b,c))[mode]
            raw.append((value-predictor)&255)
        previous = row
    def chunk(name, data):
        return struct.pack(">I",len(data))+name+data+struct.pack(">I",zlib.crc32(name+data))
    return (runner.PNG_SIG + chunk(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2 if channels==3 else 6,0,0,0))
            + chunk(b"IDAT",zlib.compress(raw)) + chunk(b"IEND", b""))


class Helpers(unittest.TestCase):
    def test_fixture_crc_and_three_original_colors(self):
        with tempfile.TemporaryDirectory() as temp:
            path = pathlib.Path(temp)/"fixture.cbz"
            runner.make_cbz(path, "ComicCI012345abcdef")
            with zipfile.ZipFile(path) as archive:
                self.assertIsNone(archive.testzip())
                for i, expected in enumerate(runner.COLORS,1):
                    parsed = runner.parse_png(archive.read(f"{i}.png"))
                    self.assertTrue(runner.center_matches(parsed, expected))
                    self.assertFalse(runner.center_matches(parsed, runner.COLORS[i%3]))
            with self.assertRaises(FileExistsError):
                runner.make_cbz(path, "would-overwrite")

    def test_screenshot_rgb_rgba_all_filters(self):
        for sample, channels in [((23,118,241),3), ((32,155,210,255),4)]:
            parsed = runner.parse_png(rgb_png(sample, channels))
            self.assertTrue(runner.center_matches(parsed, sample[:3]))
            self.assertFalse(runner.center_matches(parsed, (0,0,0)))
            self.assertEqual(parsed[:3], (5,5,channels))
            corrupt = bytearray(rgb_png(sample,channels))
            corrupt[-1] ^= 1
            with self.assertRaises(AssertionError):
                runner.parse_png(bytes(corrupt))

    def test_unique_controls_only(self):
        tree = ET.Element("hierarchy")
        good = node("Select")
        tree.append(good)
        tree.append(node("Select", package="untrusted.other"))
        self.assertIs(runner.choose(tree, {"Select"}, {runner.PACKAGE}, clickable=True), good)
        tree.append(node("Select", box="[70,0][100,20]"))
        self.assertIsNone(runner.choose(tree, {"Select"}, {runner.PACKAGE}, clickable=True))

    def test_picker_file_child_requires_same_package_card(self):
        tree = ET.Element("hierarchy")
        picker = sorted(runner.PICKERS)[0]
        parent = node("", box="[0,0][100,50]", package=picker)
        file = node("ComicCI012345abcdef.cbz", package=picker, click="false")
        parent.append(file)
        tree.append(parent)
        self.assertIs(runner.choose(tree, {"ComicCI012345abcdef.cbz"}, runner.PICKERS,
                                    clickable=True), file)
        parent.set("package","untrusted")
        self.assertIsNone(runner.choose(tree, {"ComicCI012345abcdef.cbz"}, runner.PICKERS,
                                      clickable=True))

    def test_only_an_action_in_verified_row(self):
        tree = ET.Element("hierarchy")
        tree.append(node("Local", click="false"))
        more = node("more", box="[60,0][90,20]")
        tree.append(more)
        tree.append(node("more", box="[60,30][90,50]"))
        self.assertIs(runner.row_action(tree,"Local","more"),more)
        tree.append(node("more", box="[100,0][130,20]"))
        self.assertIsNone(runner.row_action(tree,"Local","more"))

    def test_actual_ci_tooltip_wrapper_exact_replay(self):
        path = pathlib.Path(__file__).parent / "fixtures/comic_ci_folders.xml"
        tree = ET.parse(path).getroot()
        target = runner.choose(tree, {"Folders"}, {runner.PACKAGE}, clickable=True)
        self.assertIsNotNone(target)
        self.assertEqual(target.get("content-desc"), "Folders")
        self.assertEqual(runner.bounds(target), (21,406,147,532))
        child = list(target)[0]
        # No click when geometry, package, enablement or uniqueness differs.
        original = dict(child.attrib)
        for attr, value in [
            ("bounds", "[22,406][147,532]"),
            ("enabled", "false"), ("package", "other"),
            ("content-desc", "different action"),
        ]:
            child.set(attr,value)
            self.assertIsNone(runner.choose(tree, {"Folders"}, {runner.PACKAGE}, clickable=True))
            child.attrib.clear()
            child.attrib.update(original)
        target.append(ET.Element("node",original))
        self.assertIsNone(runner.choose(tree, {"Folders"}, {runner.PACKAGE}, clickable=True))

    def test_named_row_menu_tooltip_can_validate_same_bounds_action(self):
        tree = ET.Element("hierarchy")
        tree.append(node("Local", click="false"))
        tooltip = node("more", box="[60,0][90,20]", click="false")
        button = node("", box="[60,0][90,20]")
        button.set("class","android.widget.Button")
        tooltip.append(button)
        tree.append(tooltip)
        self.assertIs(runner.row_action(tree,"Local","more"),tooltip)
        button.set("bounds","[61,0][90,20]")
        self.assertIsNone(runner.row_action(tree,"Local","more"))

    def test_old_local_row_is_not_a_proven_folder_menu_target(self):
        path = pathlib.Path(__file__).parent / "fixtures/comic_ci_local_merged.xml"
        tree = ET.parse(path).getroot()
        self.assertIsNone(runner.choose(tree, {"Local folder options"}, {runner.PACKAGE}, clickable=True))
        self.assertIsNone(runner.row_action(tree, "Local", "more"))

    def test_actual_new_folder_dialog_scope_and_focus(self):
        path = pathlib.Path(__file__).parent / "fixtures/comic_ci_new_folder.xml"
        tree = ET.parse(path).getroot()
        field = runner.folder_field(tree)
        self.assertIsNotNone(field)
        self.assertEqual(runner.bounds(field), (84,1133,996,1259))
        self.assertIsNone(runner.folder_field(tree, focused=True))
        field.set("focused", "true")
        self.assertIs(runner.folder_field(tree, focused=True), field)
        field.set("text", "FavoriteCI012345abcdef")
        self.assertIsNone(runner.folder_field(tree, focused=True))
        self.assertIs(runner.folder_field(tree, "FavoriteCI012345abcdef", focused=True), field)
        self.assertIsNone(runner.folder_field(tree, "wrong name", focused=True))

    def test_new_folder_dialog_rejects_wrong_context_and_duplicate_field(self):
        path = pathlib.Path(__file__).parent / "fixtures/comic_ci_new_folder.xml"
        for label in ("New Folder", "Create", "Import from file", "Dismiss"):
            tree = ET.parse(path).getroot()
            match = next(n for n in tree.iter("node") if n.get("content-desc") == label)
            match.set("content-desc", "wrong " + label)
            self.assertIsNone(runner.folder_field(tree), label)
        for key,value in [
            ("package", "untrusted"), ("enabled", "false"), ("focusable", "false"),
            ("clickable", "false"), ("password", "true"), ("text", "existing"),
            ("content-desc", "unrelated"), ("bounds", "[0,0][0,0]"),
        ]:
            tree = ET.parse(path).getroot()
            field = next(n for n in tree.iter("node") if n.get("class") == "android.widget.EditText")
            field.set(key,value)
            self.assertIsNone(runner.folder_field(tree), key)
        tree = ET.parse(path).getroot()
        field = runner.folder_field(tree)
        parent = next(p for p in tree.iter() if field in list(p))
        parent.append(ET.Element("node", dict(field.attrib)))
        self.assertIsNone(runner.folder_field(tree))

    def test_actual_immersive_xml_requires_exact_system_prompt(self):
        path = pathlib.Path(__file__).parent / "fixtures/comic_ci_immersive_prompt.xml"
        tree = ET.parse(path).getroot()
        button = runner.immersive_button(tree)
        self.assertIsNotNone(button)
        self.assertEqual(runner.bounds(button), (835,564,1017,690))
        for key, value in [
            ("resource-id", "android:id/other"), ("text", "Close app"),
            ("package", "other"), ("enabled", "false"), ("clickable", "false"),
            ("bounds", "[0,0][0,0]"),
        ]:
            tree = ET.parse(path).getroot()
            button = runner.immersive_button(tree)
            button.set(key,value)
            self.assertIsNone(runner.immersive_button(tree), key)
        tree = ET.parse(path).getroot()
        button = runner.immersive_button(tree)
        parent = next(p for p in tree.iter() if button in list(p))
        parent.append(ET.Element("node", dict(button.attrib)))
        self.assertIsNone(runner.immersive_button(tree))

    def test_immersive_context_requires_exact_focus_visible_window_and_log(self):
        # Live failure provided actual XML and CoreBackPreview token; the
        # dumpsys window replay here is a synthetic shape, not a device dump.
        token = "Window{e4dc2c5 u0 ImmersiveModeConfirmation}"
        log = "01-01 08:50:54.642 555 589 D CoreBackPreview: " + token + ": Setting back callback"
        app_focus = ("mCurrentFocus=Window{12ab u0 " + runner.PACKAGE +
                     "/" + runner.PACKAGE + ".MainActivity}")
        def window(focus=app_focus, surface="true", visible="true"):
            return (focus+"\n  Window #2 "+token+":\n"
                    "    mHasSurface="+surface+" isOnScreen="+visible+"\n")
        self.assertEqual(runner.immersive_context(window(), log), (token,app_focus))
        exact_focus = "mCurrentFocus="+token
        self.assertEqual(runner.immersive_context(window(exact_focus),log),
                         (token, exact_focus))
        for bad in (window("mCurrentFocus=Window{1 u0 other/.Activity}"),
                    window(surface="false"), window(visible="false"),
                    window().replace("ImmersiveModeConfirmation","UnknownDialog"),
                    window()+window(), window().replace("Window #2","Window #unknown")):
            self.assertIsNone(runner.immersive_context(bad,log))
        self.assertIsNone(runner.immersive_context(window(), "wrong log"))

    def test_immersive_ack_never_repeats_or_taps_unverified_context(self):
        path = pathlib.Path(__file__).parent / "fixtures/comic_ci_immersive_prompt.xml"
        tree = ET.parse(path).getroot()
        with tempfile.TemporaryDirectory() as temp, \
             patch.object(runner, "require_disposable") as guard, \
             patch.object(runner, "app_pid", return_value=b"123"), \
             patch.object(runner, "verify_comic_log"), \
             patch.object(runner, "adb", side_effect=[b"wrong focus", b"wrong log"]), \
             patch.object(runner, "tap") as tap:
            with self.assertRaises(AssertionError):
                runner.acknowledge_immersive(pathlib.Path(temp), tree, b"123", {"attempted": True})
            guard.assert_not_called()
            with self.assertRaises(AssertionError):
                runner.acknowledge_immersive(pathlib.Path(temp), tree, b"123", {"attempted": False})
            tap.assert_not_called()

    def test_immersive_ack_once_with_rechecked_same_pid_and_focus(self):
        path = pathlib.Path(__file__).parent / "fixtures/comic_ci_immersive_prompt.xml"
        tree = ET.parse(path).getroot()
        token = "Window{e4dc2c5 u0 ImmersiveModeConfirmation}"
        app_focus = ("mCurrentFocus=Window{12ab u0 " + runner.PACKAGE +
                     "/" + runner.PACKAGE + ".MainActivity}")
        window = (app_focus+"\n  Window #2 "+token+
                  ":\n mHasSurface=true isOnScreen=true\n").encode()
        log = (" D CoreBackPreview: "+token+": Setting back callback").encode()
        after = ET.Element("hierarchy")
        after.append(node("1/3", click="false"))
        with tempfile.TemporaryDirectory() as temp, \
             patch.object(runner,"require_disposable") as guard, \
             patch.object(runner,"app_pid",return_value=b"123"), \
             patch.object(runner,"dump",side_effect=[tree,after]), \
             patch.object(runner,"screen"), \
             patch.object(runner,"adb",side_effect=[window,log,window,app_focus.encode()]), \
             patch.object(runner,"tap") as tap:
            ack = {"attempted": False}
            runner.acknowledge_immersive(pathlib.Path(temp),tree,b"123",ack)
            self.assertTrue(ack["attempted"])
            tap.assert_called_once()
            guard.assert_called_once()
            with self.assertRaises(AssertionError):
                runner.acknowledge_immersive(pathlib.Path(temp),tree,b"123",ack)
            tap.assert_called_once()

    def test_import_byte_proof_only_reads_unique_synthetic_files(self):
        with tempfile.TemporaryDirectory() as temp:
            out = pathlib.Path(temp)
            name = "ComicCI012345abcdef"
            archive = out/"fixture.cbz"
            runner.make_cbz(archive,name)
            expected = {"cover.png","1.png","2.png","3.png"}
            root = runner.ROOT
            folder = root+"/"+name
            def listing(path):
                return {".nomedia",name} if path == root else expected
            with zipfile.ZipFile(archive) as z:
                def command(*args):
                    if args[:2] == ("exec-out","cat"):
                        self.assertIn(args[2], {folder+"/"+f for f in expected})
                        return z.read(args[2].split("/")[-1])
                    self.assertEqual(args[:3], ("shell","test","!"))
                    self.assertEqual(args[3], "-L")
                    self.assertIn(args[4],{folder+"/"+f for f in expected})
                    return b""
                with patch.object(runner,"children",side_effect=listing), patch.object(runner,"adb",side_effect=command):
                    runner.verify_imported_bytes(out,name,archive)
                    self.assertIn("PASS", (out/"imported-bytes.txt").read_text())
            with patch.object(runner,"children",return_value={".nomedia",name,"other"}), patch.object(runner,"adb") as adb:
                with self.assertRaises(AssertionError):
                    runner.verify_imported_bytes(out,name,archive)
                adb.assert_not_called()
            error = subprocess.CalledProcessError(1, "ls", output=b"Permission denied")
            with patch.object(runner,"children",side_effect=error):
                runner.verify_imported_bytes(out,name,archive)
                self.assertIn("NOT RUN", (out/"imported-bytes.txt").read_text())

    def test_actual_follow_callback_log_signature_fails_native_gate(self):
        log = (b"I flutter : type 'Null' is not a subtype of type 'String'\n"
               b"I flutter : #0 LocalFavoritesManager.markAsRead (favorites.dart:1233)")
        with self.assertRaises(AssertionError):
            runner.verify_comic_log(log)
        runner.verify_comic_log(b"ordinary log")

    def test_guard_precedes_device_and_fixture_actions(self):
        with patch.object(runner, "require_disposable", side_effect=AssertionError("wrong runner")), \
             patch.object(runner, "children") as children, patch.object(runner, "adb") as adb:
            with self.assertRaisesRegex(AssertionError,"wrong runner"):
                runner.run(pathlib.Path("/not-used"))
            children.assert_not_called()
            adb.assert_not_called()


if __name__ == "__main__":
    unittest.main()
