"""QuickShot's Linux desktop window and application actions."""

from dataclasses import replace
from datetime import datetime
import sqlite3
import sys

import cairo
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, Gio, GLib, GObject, Gtk

from . import APP_ID, VERSION
from .canvas import Canvas
from .capture import Capture
from .dialogs import PdfPreview, ask_text, choose_file, labelled, message
from .document import COLORS, Edits, Mark
from .render import decode, png_bytes, read_image
from .storage import History, HistoryConflict, new_record, write_atomic

HISTORY_ERRORS = (OSError, sqlite3.Error, ValueError, TypeError, KeyError, OverflowError)
MESSAGES = {
    "capture-unavailable": "The desktop screenshot picker is unavailable. Try Open image, or use your desktop’s screenshot tool.",
    "capture-failed": "QuickShot couldn’t get the screenshot. Try Capture again or open a saved image.",
    "open-failed": "QuickShot couldn’t open that image. Choose a valid PNG, JPEG or TIFF under 64 MB and 32 megapixels.",
    "history-save": "History couldn’t save this image. Your work is still in the editor. Choose Retry history save to keep it.",
    "history-conflict": "This history entry changed in another session. Choose Save as new history entry to keep your edits.",
    "history-load": "QuickShot couldn’t open the selected history entries. Try again or choose a different entry.",
    "history-delete": "QuickShot couldn’t delete the selected history entries. Try again.",
    "png-failed": "QuickShot couldn’t save the PNG. Choose a writable location and try again.",
    "copy-failed": "QuickShot couldn’t copy the image. Try again or save it as a PNG.",
}


class QuickShotWindow(Gtk.ApplicationWindow):
    def __init__(self, application, history=None):
        super().__init__(application=application, title="QuickShot")
        self.set_default_size(1120, 760)
        self.set_icon_name(APP_ID)
        self.history = history if history is not None else History()
        self.image = self.record = self.capture = self.selected = None
        self.edits = Edits()
        self.stored = self.history_conflict = False
        self.unsaved = self.allow_close = self.updating_controls = False
        self.connect("close-request", self.close_request)

        header = Gtk.HeaderBar()
        self.set_titlebar(header)
        head_title = Gtk.Label(label="QuickShot")
        head_title.add_css_class("title")
        header.set_title_widget(head_title)
        for action, text in (("capture", "Capture"), ("open", "Open image"), ("history", "History")):
            button = self.action_button(action, text)
            if action == "capture":
                button.add_css_class("suggested-action")
            header.pack_start(button)
        for action, text in (("pdf", "Export PDF"), ("save", "Save PNG"), ("copy", "Copy image")):
            header.pack_end(self.action_button(action, text))

        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.set_child(body)
        self.toolbar = Gtk.Box(spacing=8)
        self.toolbar.add_css_class("toolbar")
        body.append(self.toolbar)
        self.tools = {}
        for tool, title in (("select", "Select"), ("arrow", "Arrow"), ("box", "Box"), ("text", "Text")):
            toggle = Gtk.ToggleButton(label=title)
            if self.tools:
                toggle.set_group(self.tools["select"])
            self.tools[tool] = toggle
            toggle.connect("toggled", self.toggle_tool, tool)
            self.toolbar.append(toggle)
        self.color = Gtk.DropDown.new_from_strings(list(COLORS))
        self.line_width = Gtk.SpinButton.new_with_range(1, 40, 1)
        self.line_width.set_value(4)
        self.font_size = Gtk.SpinButton.new_with_range(8, 288, 1)
        self.font_size.set_value(28)
        for child in (
            labelled("C_olour", self.color),
            labelled("Line _width", self.line_width),
            labelled("_Font size", self.font_size),
            self.action_button("edit-text", "Edit text"),
            self.action_button("delete", "Delete"),
            self.action_button("undo", "Undo"),
            self.action_button("redo", "Redo"),
        ):
            self.toolbar.append(child)
        self.color.connect("notify::selected", self.change_style, "color")
        self.line_width.connect("value-changed", self.change_style, "width")
        self.font_size.connect("value-changed", self.change_style, "font_size")

        self.canvas = Canvas(self)
        self.view = Gtk.Stack(vexpand=True)
        self.view.add_named(self.canvas, "editor")
        welcome = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18, valign=Gtk.Align.CENTER, halign=Gtk.Align.CENTER)
        title = Gtk.Label(label="Prepare screenshot evidence")
        title.add_css_class("title-1")
        welcome.append(title)
        welcome.append(Gtk.Label(label="Capture a screenshot or open an image to add arrows, boxes and text."))
        welcome_actions = Gtk.Box(spacing=10, halign=Gtk.Align.CENTER)
        capture_button = self.action_button("capture", "Capture")
        capture_button.add_css_class("suggested-action")
        welcome_actions.append(capture_button)
        welcome_actions.append(self.action_button("open", "Open image"))
        welcome.append(welcome_actions)
        self.view.add_named(welcome, "welcome")
        body.append(self.view)

        footer = Gtk.Box(spacing=8)
        self.status = Gtk.Label(xalign=0, wrap=True, hexpand=True)
        footer.append(self.status)
        self.retry = self.action_button("retry", "Retry history save")
        footer.append(self.retry)
        for setter in (footer.set_margin_top, footer.set_margin_bottom, footer.set_margin_start, footer.set_margin_end):
            setter(8)
        body.append(footer)

        self.actions = {}
        for name, handler, shortcut in (
            ("capture", self.start_capture, "<Control><Shift>4"),
            ("open", self.pick_image, "<Control>o"),
            ("history", self.show_history, "<Control>h"),
            ("copy", self.copy_image, "<Control>c"),
            ("save", self.save_png, "<Control>s"),
            ("pdf", self.export_pdf, None),
            ("edit-text", self.edit_text, None),
            ("delete", self.delete_mark, "Delete"),
            ("undo", self.undo, "<Control>z"),
            ("redo", self.redo, "<Control><Shift>z"),
            ("retry", self.retry_history, None),
        ):
            action = Gio.SimpleAction.new(name, None)
            action.connect("activate", lambda _action, _value, callback=handler: callback())
            self.add_action(action)
            self.actions[name] = action
            if shortcut:
                application.set_accels_for_action(f"win.{name}", [shortcut])
        self.tools["select"].set_active(True)
        self.update_actions()

    @staticmethod
    def action_button(action, label):
        return Gtk.Button(label=label, action_name=f"win.{action}")

    @property
    def selected_mark(self):
        return self.edits.marks[self.selected] if self.selected is not None else None

    def set_status(self, text):
        self.status.set_text(text)

    def report(self, code):
        self.set_status(MESSAGES[code])

    def toggle_tool(self, button, tool):
        if not button.get_active() or not hasattr(self, "canvas"):
            return
        self.canvas.tool = tool
        self.canvas.cancel()
        if tool != "select":
            self.select(None)

    def select(self, index):
        self.selected = index
        mark = self.selected_mark
        if mark:
            self.updating_controls = True
            try:
                self.color.set_selected(list(COLORS).index(mark.color))
                self.line_width.set_value(mark.width)
                self.font_size.set_value(mark.font_size)
            finally:
                self.updating_controls = False
        self.canvas.queue_draw()
        self.update_actions()

    def update_actions(self):
        has_image = self.image is not None
        image_actions = ("copy", "save", "pdf")
        for action in image_actions:
            self.actions[action].set_enabled(has_image)
        self.actions["capture"].set_enabled(self.capture is None)
        self.actions["open"].set_enabled(self.capture is None)
        self.actions["history"].set_enabled(self.capture is None)
        self.actions["edit-text"].set_enabled(self.selected_mark is not None and self.selected_mark.tool == "text")
        self.actions["delete"].set_enabled(self.selected is not None)
        self.actions["undo"].set_enabled(bool(self.edits.undo_steps))
        self.actions["redo"].set_enabled(bool(self.edits.redo_steps))
        self.actions["retry"].set_enabled(self.unsaved)
        self.retry.set_label("Save as new history entry" if self.history_conflict else "Retry history save")
        self.retry.set_visible(self.unsaved)
        self.toolbar.set_visible(has_image)
        self.view.set_visible_child_name("editor" if has_image else "welcome")

    def styled_mark(self, tool, start, end, text=""):
        return Mark(
            tool, start, end, list(COLORS)[self.color.get_selected()],
            self.line_width.get_value(), self.font_size.get_value(), text,
        )

    def change_style(self, widget, *args):
        if self.updating_controls or self.selected is None:
            return
        field = args[-1]
        value = list(COLORS)[widget.get_selected()] if field == "color" else widget.get_value()
        self.commit_mark(replace(self.selected_mark, **{field: value}), replace_selected=True)

    def commit_mark(self, mark, replace_selected=False):
        marks = list(self.edits.marks)
        if replace_selected and self.selected is not None:
            index = self.selected
            marks[index] = mark
        else:
            index = len(marks)
            marks.append(mark)
        if self.edits.commit(marks):
            self.select(index)
            self.persist()

    def add_text(self, point):
        def apply(value):
            self.commit_mark(self.styled_mark("text", point, point, value))

        ask_text(self, "Add text", "", apply)

    def edit_text(self):
        mark = self.selected_mark
        if mark and mark.tool == "text":
            ask_text(self, "Edit text", mark.text, lambda value: self.commit_mark(replace(mark, text=value), True))

    def delete_mark(self):
        if self.selected is None:
            return
        marks = list(self.edits.marks)
        del marks[self.selected]
        self.edits.commit(marks)
        self.select(None)
        self.persist()

    def undo(self):
        if self.edits.undo():
            self.select(None)
            self.persist()

    def redo(self):
        if self.edits.redo():
            self.select(None)
            self.persist()

    def show_record(self, record, image, stored=True):
        self.image = image
        self.record = record
        self.edits = Edits(record.marks)
        self.selected = None
        self.unsaved = False
        self.history_conflict = False
        self.stored = stored
        self.canvas.cancel()
        self.update_actions()
        self.canvas.queue_draw()
        self.canvas.grab_focus()

    def persist(self):
        if self.record is None:
            return
        draft = replace(self.record, marks=self.edits.marks)
        try:
            self.history.save(draft, self.record.marks if self.stored else None)
        except HistoryConflict:
            self.unsaved = self.history_conflict = True
            self.report("history-conflict")
        except HISTORY_ERRORS:
            self.unsaved = True
            self.report("history-save")
        else:
            if self.unsaved:
                self.set_status("Saved to history.")
            self.record = draft
            self.stored = True
            self.unsaved = self.history_conflict = False
        self.update_actions()

    def retry_history(self):
        if self.history_conflict:
            self.record = new_record(self.record.original)
            self.stored = self.history_conflict = False
        self.persist()

    def keep_or_replace(self, callback):
        if self.unsaved:
            message(self, "Leave this image without saving it to history?", "Discard unsaved edits", callback,
                    "You can cancel and choose Retry history save to keep your work.")
        else:
            callback()

    def open_path(self, path, status="Image opened."):
        try:
            original = read_image(path)
            image = decode(original)
        except (OSError, ValueError, MemoryError):
            self.report("open-failed")
            return
        def show():
            self.show_record(new_record(original), image, stored=False)
            self.set_status(status)
            self.persist()

        self.keep_or_replace(show)

    def pick_image(self):
        choose_file(self, "Open image", self.open_path, lambda: self.report("open-failed"))

    def start_capture(self):
        if self.capture is None:
            self.set_status("Choose what to capture in your desktop’s screenshot picker.")
            self.capture = Capture(self.capture_complete)
            self.update_actions()

    def capture_complete(self, path, error):
        self.capture = None
        self.update_actions()
        if error:
            self.report(error)
        elif path:
            self.present()
            self.open_path(path, "Screenshot opened.")
        else:
            self.set_status("Capture cancelled.")

    def copy_image(self):
        if self.image is None:
            return
        try:
            image = Gdk.Texture.new_from_bytes(GLib.Bytes.new(png_bytes(self.image, self.edits.marks)))
            value = GObject.Value()
            value.init(Gdk.Texture)
            value.set_object(image)
            provider = Gdk.ContentProvider.new_for_value(value)
            if not self.get_display().get_clipboard().set_content(provider):
                raise ValueError("Clipboard rejected the image")
        except (ValueError, cairo.Error, GLib.Error, MemoryError):
            self.report("copy-failed")
            return
        self.set_status("Image copied.")

    def save_png(self):
        if self.image is None:
            return
        image, marks = self.image, self.edits.marks

        def save(path):
            try:
                write_atomic(path, png_bytes(image, marks))
            except (OSError, cairo.Error, MemoryError):
                self.report("png-failed")
                return
            self.set_status("PNG saved.")

        choose_file(self, "Save PNG", save, lambda: self.report("png-failed"), "QuickShot.png")

    def export_pdf(self):
        if self.image is not None:
            PdfPreview(self, [(self.image, self.edits.marks)]).present()

    def show_history(self):
        try:
            entries = self.history.list()
        except HISTORY_ERRORS:
            self.report("history-load")
            return
        dialog = Gtk.Dialog(title="Screenshot history", modal=True, transient_for=self)
        dialog.set_default_size(530, 420)
        dialog.add_button("Close", Gtk.ResponseType.CLOSE)
        open_button = dialog.add_button("Open", Gtk.ResponseType.ACCEPT)
        pdf_button = dialog.add_button("Export PDF", Gtk.ResponseType.APPLY)
        delete_button = dialog.add_button("Delete selected", Gtk.ResponseType.REJECT)
        content = dialog.get_content_area()
        note = Gtk.Label(label="Select an image to reopen or select several to export a PDF.", wrap=True)
        note.set_margin_top(12)
        note.set_margin_bottom(12)
        content.append(note)
        scroller = Gtk.ScrolledWindow(vexpand=True)
        rows = Gtk.ListBox(selection_mode=Gtk.SelectionMode.MULTIPLE)
        scroller.set_child(rows)
        content.append(scroller)

        def selection_changed(listbox):
            count = len(listbox.get_selected_rows())
            open_button.set_sensitive(count == 1)
            pdf_button.set_sensitive(count > 0)
            delete_button.set_sensitive(count > 0)

        for record_id, created in entries:
            timestamp = datetime.fromtimestamp(created / 1e9).astimezone()
            label = Gtk.Label(label=timestamp.strftime("%d %b %Y at %H:%M:%S"), xalign=0)
            label.set_margin_start(16)
            label.set_margin_top(10)
            label.set_margin_bottom(10)
            row = Gtk.ListBoxRow(child=label)
            row.record_id = record_id
            rows.append(row)
        if not entries:
            note.set_text("Screenshots you capture or open will appear here.")
        selection_handler = rows.connect("selected-rows-changed", selection_changed)
        selection_changed(rows)

        def disconnect_selection(*_args):
            if rows.handler_is_connected(selection_handler):
                rows.disconnect(selection_handler)

        # GTK can emit selection changes as it destroys rows during dialog teardown.
        dialog.connect("unmap", disconnect_selection)
        dialog.connect("close-request", disconnect_selection)

        def delete(record_ids):
            try:
                self.history.delete(record_ids)
            except HISTORY_ERRORS:
                note.set_text(MESSAGES["history-delete"])
                return
            if self.record and self.record.id in record_ids:
                self.image = self.record = self.selected = None
                self.unsaved = False
                self.history_conflict = self.stored = False
                self.edits = Edits()
                self.update_actions()
            for row in rows.get_selected_rows():
                if row.record_id in record_ids:
                    rows.remove(row)
            note.set_text("Selected screenshots deleted.")

        def respond(_dialog, response):
            if response not in (Gtk.ResponseType.ACCEPT, Gtk.ResponseType.APPLY, Gtk.ResponseType.REJECT):
                dialog.close()
                return
            selected = sorted(rows.get_selected_rows(), key=lambda row: row.get_index(), reverse=True)
            record_ids = [row.record_id for row in selected]
            if not record_ids:
                return
            if response == Gtk.ResponseType.REJECT:
                message(dialog, "Delete the selected screenshots?", "Delete", lambda: delete(record_ids),
                        "This removes the original images and editable annotations from QuickShot history.")
                return
            try:
                records = self.history.load_many(record_ids)
                images = []
                pixels = 0
                for record in records:
                    image = decode(record.original)
                    pixels += image.get_width() * image.get_height()
                    if pixels > 80_000_000:
                        raise ValueError("Selected images are too large")
                    images.append(image)
            except (*HISTORY_ERRORS, MemoryError):
                note.set_text(MESSAGES["history-load"])
                return
            dialog.close()
            if response == Gtk.ResponseType.ACCEPT:
                self.keep_or_replace(lambda: self.show_record(records[0], images[0]))
            else:
                PdfPreview(self, [(image, record.marks) for image, record in zip(images, records)]).present()

        dialog.connect("response", respond)
        dialog.present()

    def close_request(self, _window):
        if self.capture:
            self.capture.cancel()
        if self.unsaved and not self.allow_close:
            def confirm():
                self.allow_close = True
                self.close()

            message(self, "Close without saving to history?", "Close without saving", confirm,
                    "You can cancel and choose Retry history save to keep your work.")
            return True
        return False


class QuickShot(Gtk.Application):
    def __init__(self):
        super().__init__(application_id=APP_ID, flags=Gio.ApplicationFlags.HANDLES_OPEN)

    def do_activate(self):
        self.editor_window().present()

    def editor_window(self):
        window = next((window for window in self.get_windows() if isinstance(window, QuickShotWindow)), None)
        if window is None:
            window = QuickShotWindow(self)
        return window

    def do_open(self, files, *_details):
        window = self.editor_window()
        window.present()
        path = files[0].get_path()
        if path:
            window.open_path(path)
        else:
            window.report("open-failed")


def main():
    if sys.argv[1:] == ["--version"]:
        print(f"QuickShot {VERSION}")
        return 0
    return QuickShot().run(sys.argv)
