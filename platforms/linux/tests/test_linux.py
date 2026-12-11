"""Installed Linux runtime checks using an isolated display and synthetic inputs."""

from io import BytesIO
import gc
import os
from pathlib import Path
import sqlite3
import stat
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

import cairo

from quickshot_linux.app import QuickShot, QuickShotWindow
from quickshot_linux.capture import DESKTOP, PORTAL, REQUEST, SCREENSHOT
from quickshot_linux.document import Edits, Mark
from quickshot_linux.render import PdfSettings, decode, pdf_bytes, png_bytes, read_image
from quickshot_linux.storage import History, HistoryConflict, new_record, write_atomic
from gi.repository import Gio, GLib, Gtk

PORTAL_XML = f"""<node>
  <interface name="{SCREENSHOT}">
    <method name="Screenshot">
      <arg type="s" direction="in"/>
      <arg type="a{{sv}}" direction="in"/>
      <arg type="o" direction="out"/>
    </method>
  </interface>
</node>"""


def fixture(width=240, height=160):
    surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, width, height)
    context = cairo.Context(surface)
    context.set_source_rgb(0.9, 0.94, 0.97)
    context.paint()
    stream = BytesIO()
    surface.write_to_png(stream)
    return stream.getvalue()


def pump_until(condition):
    context = GLib.MainContext.default()
    end = time.monotonic() + 8
    while time.monotonic() < end:
        while context.pending():
            context.iteration(False)
        if condition():
            return
        time.sleep(0.01)
    raise AssertionError("The GTK operation did not finish")


class PortalFixture:
    def __init__(self, path):
        self.path = path
        self.code = 0
        self.seen = []
        self.ready = False
        self.defer = False
        self.pending = None
        self.connection = Gio.DBusConnection.new_for_address_sync(
            os.environ["DBUS_SESSION_BUS_ADDRESS"],
            Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
            None, None,
        )
        self.description = Gio.DBusNodeInfo.new_for_xml(PORTAL_XML)
        self.registration = self.connection.register_object(
            DESKTOP, self.description.interfaces[0], self.screenshot, None, None
        )
        self.owner = Gio.bus_own_name_on_connection(
            self.connection, PORTAL, Gio.BusNameOwnerFlags.NONE, self.acquired, None
        )
        pump_until(lambda: self.ready)

    def acquired(self, *_args):
        self.ready = True

    def close(self):
        Gio.bus_unown_name(self.owner)
        self.connection.unregister_object(self.registration)
        self.connection.close_sync(None)

    def screenshot(self, connection, sender, _path, _interface, _method, inputs, invocation):
        parent, options = inputs.unpack()
        self.seen.append((parent, options))
        safe_sender = sender.lstrip(":").replace(".", "_")
        handle = f"{DESKTOP}/request/{safe_sender}/{options['handle_token']}"
        self.pending = sender, handle
        if not self.defer:
            # The portal can respond before the method return reaches the client.
            self.deliver()
        invocation.return_value(GLib.Variant("(o)", (handle,)))

    def deliver(self):
        sender, handle = self.pending
        result = {"uri": GLib.Variant("s", self.path.as_uri())} if self.code == 0 else {}
        self.connection.emit_signal(sender, handle, REQUEST, "Response", GLib.Variant("(ua{sv})", (self.code, result)))
        self.pending = None


class LinuxChecks(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name)

    def test_edit_geometry_and_history(self):
        box = Mark("box", (10, 15), (90, 60), "Blue")
        marks = Edits()
        self.assertTrue(marks.commit([box]))
        self.assertFalse(marks.commit([box]))
        self.assertEqual(box.resized(0, (5, 6)).bounds, (5, 6, 85, 54))
        self.assertTrue(box.hit((15, 20), 2, (0, 0)))
        self.assertTrue(marks.commit([box.moved(3, -4)]))
        self.assertTrue(marks.undo())
        self.assertEqual(marks.marks, (box,))
        self.assertTrue(marks.redo())
        self.assertEqual(marks.marks[0].start, (13, 11))

    def test_private_history_transaction_and_reopen(self):
        path = self.root / "private"
        history = History(path)
        original = fixture()
        entry = new_record(original)
        mark = Mark("text", (12, 14), (12, 14), text="Sample")
        history.save(entry)
        changed = type(entry)(entry.id, entry.created, original, (mark,))
        history.save(changed, ())
        reopened = History(path)
        self.assertEqual(reopened.load(entry.id).marks, (mark,))
        self.assertEqual(reopened.load(entry.id).original, original)
        self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(reopened.path.stat().st_mode), 0o600)
        with self.assertRaises(ValueError):
            reopened.load_many([entry.id, "missing"])
        with self.assertRaises(HistoryConflict):
            reopened.save(entry, ())
        reopened.delete([entry.id])
        with self.assertRaises(HistoryConflict):
            reopened.save(entry, (mark,))
        self.assertEqual(reopened.list(), [])
        alternate = self.root / "foreign.sqlite3"
        alternate.write_bytes(b"untouched")
        reopened.path.unlink()
        reopened.path.symlink_to(alternate)
        with self.assertRaises(OSError):
            reopened.list()
        self.assertEqual(alternate.read_bytes(), b"untouched")

    def test_bad_history_metadata_and_non_regular_images_fail(self):
        history = History(self.root / "private")
        entry = new_record(fixture())
        history.save(entry)
        with history.connect() as db:
            db.execute("UPDATE screenshots SET marks = '{}' WHERE id = ?", (entry.id,))
        with self.assertRaises(ValueError):
            history.load(entry.id)
        pipe = self.root / "input.png"
        os.mkfifo(pipe)
        with self.assertRaises(ValueError):
            read_image(pipe)

    def test_full_size_png_and_ordered_printable_pdf(self):
        image = decode(fixture())
        mark = Mark("text", (12, 14), (12, 14), text="First image")
        loaded = decode(png_bytes(image, (mark,)))
        self.assertEqual((loaded.get_width(), loaded.get_height()), (240, 160))
        self.assertNotEqual(bytes(loaded.get_pixels()), bytes(image.get_pixels()))
        second = Mark("text", (12, 14), (12, 14), text="Second image")
        target = self.root / "attachment.pdf"
        settings = PdfSettings("US Letter", True, header="Test evidence", footer="Sample footer")
        write_atomic(target, pdf_bytes([(image, (mark,)), (image, (second,))], settings))
        info = subprocess.check_output(["pdfinfo", str(target)], text=True)
        self.assertRegex(info, r"Pages:\s+2")
        self.assertRegex(info, r"Page size:\s+792 x 612 pts")
        words = subprocess.check_output(["pdftotext", str(target), "-"], text=True)
        self.assertIn("Page 1 of 2", words)
        self.assertIn("Page 2 of 2", words)
        self.assertEqual(words.count("Test evidence"), 2)
        self.assertLess(words.index("First image"), words.index("Second image"))

    def test_atomic_save_preserves_previous_output_on_failure(self):
        target = self.root / "previous.png"
        target.write_bytes(b"previous")
        with patch("quickshot_linux.storage.os.replace", side_effect=OSError):
            with self.assertRaises(OSError):
                write_atomic(target, b"new")
        self.assertEqual(target.read_bytes(), b"previous")
        self.assertEqual(list(self.root.iterdir()), [target])

    def test_installed_gtk_capture_edit_and_recovery(self):
        original = self.root / "synthetic.png"
        original.write_bytes(fixture())
        portal = PortalFixture(original)
        self.addCleanup(portal.close)
        with patch.dict(os.environ, {"XDG_DATA_HOME": str(self.root / "user-data")}):
            app = QuickShot()
            failures = []
            completed = []

            def drive():
                window = app.editor_window()
                try:
                    self.assertIsInstance(window, QuickShotWindow)
                    self.exercise_editor(app, window, portal, original)
                    completed.append(True)
                except Exception as error:
                    failures.append(error)
                finally:
                    window.close()
                    if failures:
                        app.quit()
                return GLib.SOURCE_REMOVE

            app.connect("activate", lambda *_args: GLib.idle_add(drive))
            self.assertEqual(app.run(["quickshot-linux"]), 0)
            if failures:
                raise failures[0]
            self.assertEqual(completed, [True])
        pump_until(lambda: not Gtk.Window.list_toplevels())
        gc.collect()

    def exercise_editor(self, app, window, portal, original):
        self.assertTrue(window.activate_action("win.capture", None))
        pump_until(lambda: window.record is not None)
        self.assertEqual(window.status.get_text(), "Screenshot opened.")
        self.assertTrue(portal.seen[0][1]["interactive"])
        self.assertTrue(window.history.path.is_relative_to(self.root))
        pump_until(lambda: window.canvas.get_width() > 0)

        window.tools["arrow"].set_active(True)
        x, y, scale = window.canvas.frame()
        window.canvas.begin(None, x + 20 * scale, y + 20 * scale)
        window.canvas.end(None, 70 * scale, 60 * scale)
        self.assertEqual(window.edits.marks[0].tool, "arrow")
        self.assertEqual(window.history.load(window.record.id).marks, window.edits.marks)
        window.activate_action("win.undo", None)
        self.assertEqual(window.edits.marks, ())
        window.activate_action("win.redo", None)
        self.assertEqual(len(window.edits.marks), 1)
        window.activate_action("win.copy", None)
        self.assertEqual(window.status.get_text(), "Image copied.")
        textures = []
        clipboard = window.get_display().get_clipboard()
        clipboard.read_texture_async(None, lambda source, result: textures.append(source.read_texture_finish(result)))
        pump_until(lambda: bool(textures))
        self.assertEqual((textures[0].get_width(), textures[0].get_height()), (240, 160))

        exported = self.root / "editor-output.png"
        with patch("quickshot_linux.app.choose_file", side_effect=lambda _parent, _title, callback, *_args: callback(exported)):
            window.activate_action("win.save", None)
        self.assertEqual(window.status.get_text(), "PNG saved.")
        self.assertEqual(exported.read_bytes(), png_bytes(window.image, window.edits.marks))

        wanted = window.record.id
        portal.code = 1
        window.activate_action("win.capture", None)
        pump_until(lambda: window.capture is None)
        self.assertEqual(window.record.id, wanted)
        self.assertEqual(window.status.get_text(), "Capture cancelled.")

        portal.code = 0
        portal.defer = True
        window.activate_action("win.capture", None)
        pump_until(lambda: portal.pending is not None)
        with patch.object(window.history, "save", side_effect=sqlite3.OperationalError):
            if window.selected is not None:
                window.delete_mark()
            else:
                window.undo()
            self.assertTrue(window.retry.get_visible())
            self.assertEqual(len(window.history.load(wanted).marks), 1)
        portal.deliver()
        pump_until(lambda: window.capture is None)
        confirmation = next(item for item in Gtk.Window.list_toplevels() if isinstance(item, Gtk.MessageDialog) and item.is_visible())
        self.assertEqual(window.record.id, wanted)
        self.assertFalse(window.edits.marks)
        confirmation.response(Gtk.ResponseType.CANCEL)
        window.activate_action("win.retry", None)
        self.assertFalse(window.retry.get_visible())
        self.assertEqual(window.history.load(wanted).marks, ())

        app.open([Gio.File.new_for_path(str(original))], "")
        self.assertNotEqual(window.record.id, wanted)
        self.assertEqual(window.status.get_text(), "Image opened.")
        window.activate_action("win.pdf", None)
        preview = next(item for item in Gtk.Window.list_toplevels() if item.get_title() == "Export PDF")
        self.assertEqual(len(preview.pages), 1)
        pump_until(lambda: preview.previews[0].get_width() > 0)
        preview.close()
        window.activate_action("win.history", None)
        history = next(item for item in Gtk.Window.list_toplevels() if item.get_title() == "Screenshot history")
        pump_until(history.get_mapped)
        scroller = history.get_content_area().get_last_child()
        listbox = scroller.get_child()
        if isinstance(listbox, Gtk.Viewport):
            listbox = listbox.get_child()
        row = listbox.get_last_child()
        self.assertEqual(row.record_id, wanted)
        listbox.unselect_all()
        listbox.select_row(row)
        self.assertEqual(listbox.get_selected_rows(), [row])
        open_button = history.get_widget_for_response(Gtk.ResponseType.ACCEPT)
        pump_until(open_button.get_sensitive)
        history.response(Gtk.ResponseType.ACCEPT)
        self.assertEqual(window.record.id, wanted)
        self.assertTrue(clipboard.set_content(None))
