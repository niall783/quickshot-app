"""Native local file, text and PDF preview dialogs."""

import cairo
from gi.repository import Gio, GLib, Gtk

from .render import MARGINS, PAPER, PdfSettings, paint_page, pdf_bytes
from .storage import write_atomic


def labelled(label, widget):
    row = Gtk.Box(spacing=8)
    caption = Gtk.Label.new_with_mnemonic(label)
    caption.set_mnemonic_widget(widget)
    row.append(caption)
    row.append(widget)
    return row


def message(parent, title, action, callback, detail=""):
    dialog = Gtk.MessageDialog(
        transient_for=parent, modal=True, text=title, secondary_text=detail
    )
    dialog.add_button("Cancel", Gtk.ResponseType.CANCEL)
    dialog.add_button(action, Gtk.ResponseType.ACCEPT)

    def close(widget, response):
        widget.close()
        if response == Gtk.ResponseType.ACCEPT:
            callback()

    dialog.connect("response", close)
    dialog.present()


def ask_text(parent, title, initial, callback):
    dialog = Gtk.Dialog(title=title, transient_for=parent, modal=True)
    dialog.add_button("Cancel", Gtk.ResponseType.CANCEL)
    dialog.add_button("Apply", Gtk.ResponseType.ACCEPT)
    dialog.set_default_response(Gtk.ResponseType.ACCEPT)
    entry = Gtk.Entry(text=initial, max_length=500, activates_default=True, width_chars=40)
    area = dialog.get_content_area()
    area.set_margin_top(16)
    area.set_margin_bottom(16)
    area.set_margin_start(16)
    area.set_margin_end(16)
    area.append(labelled("_Text", entry))

    def close(widget, response):
        text = entry.get_text().strip()
        widget.close()
        if response == Gtk.ResponseType.ACCEPT and text:
            callback(text)

    dialog.connect("response", close)
    dialog.present()
    entry.grab_focus()


def choose_file(parent, title, callback, on_error, initial_name=None):
    dialog = Gtk.FileDialog(title=title, modal=True)
    saving = initial_name is not None
    if saving:
        dialog.set_initial_name(initial_name)
    else:
        images = Gtk.FileFilter(name="PNG, JPEG or TIFF")
        for mime in ("image/png", "image/jpeg", "image/tiff"):
            images.add_mime_type(mime)
        filters = Gio.ListStore.new(Gtk.FileFilter)
        filters.append(images)
        dialog.set_filters(filters)

    def chosen(picker, result, *_args):
        try:
            file = picker.save_finish(result) if saving else picker.open_finish(result)
            path = file.get_path()
        except GLib.Error as error:
            if not error.matches(Gtk.dialog_error_quark(), Gtk.DialogError.DISMISSED):
                on_error()
            return
        if path:
            callback(path)
        else:
            on_error()

    method = dialog.save if saving else dialog.open
    method(parent, None, chosen)


class PdfPreview(Gtk.Window):
    def __init__(self, parent, pages):
        super().__init__(title="Export PDF", transient_for=parent, modal=True)
        self.pages = tuple(pages)
        self.set_default_size(710, 720)
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        for setter in (root.set_margin_top, root.set_margin_bottom, root.set_margin_start, root.set_margin_end):
            setter(16)
        self.set_child(root)
        row = Gtk.Box(spacing=12)
        self.paper = Gtk.DropDown.new_from_strings(list(PAPER))
        self.margin = Gtk.DropDown.new_from_strings([f"{margin} mm" for margin in MARGINS])
        self.margin.set_selected(1)
        self.landscape = Gtk.CheckButton(label="Landscape")
        self.numbered = Gtk.CheckButton(label="Page numbers", active=True)
        self.reverse = Gtk.CheckButton(label="Reverse page order", visible=len(pages) > 1)
        for child in (labelled("_Paper", self.paper), labelled("_Margins", self.margin), self.landscape, self.numbered):
            row.append(child)
        root.append(row)
        text_row = Gtk.Box(spacing=12)
        self.header = Gtk.Entry(max_length=250, width_chars=18)
        self.footer = Gtk.Entry(max_length=250, width_chars=18)
        for child in (labelled("_Header", self.header), labelled("_Footer", self.footer), self.reverse):
            text_row.append(child)
        root.append(text_row)
        scroller = Gtk.ScrolledWindow(vexpand=True)
        scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        preview = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        preview.set_halign(Gtk.Align.CENTER)
        self.previews = []
        for index in range(len(pages)):
            area = Gtk.DrawingArea()
            area.set_draw_func(self.draw_page, index)
            self.previews.append(area)
            preview.append(area)
        scroller.set_child(preview)
        root.append(scroller)
        self.status = Gtk.Label(xalign=0, wrap=True)
        self.save = Gtk.Button(label="Save PDF", halign=Gtk.Align.END)
        self.save.add_css_class("suggested-action")
        self.save.connect("clicked", self.save_pdf)
        root.append(self.status)
        root.append(self.save)
        for widget in (self.paper, self.margin):
            widget.connect("notify::selected", self.refresh)
        for widget in (self.landscape, self.numbered, self.reverse):
            widget.connect("toggled", self.refresh)
        for widget in (self.header, self.footer):
            widget.connect("changed", self.refresh)
        self.refresh()

    def settings(self):
        return PdfSettings(
            paper=list(PAPER)[self.paper.get_selected()],
            landscape=self.landscape.get_active(),
            margin_mm=MARGINS[self.margin.get_selected()],
            header=self.header.get_text(),
            footer=self.footer.get_text(),
            numbered=self.numbered.get_active(),
        )

    def ordered_pages(self):
        return self.pages[::-1] if self.reverse.get_active() else self.pages

    def refresh(self, *_args):
        width, height = self.settings().size
        for area in self.previews:
            area.set_content_width(380)
            area.set_content_height(round(380 * height / width))
            area.queue_draw()

    def draw_page(self, _widget, context, width, _height, index):
        settings = self.settings()
        pages = self.ordered_pages()
        context.scale(width / settings.size[0], width / settings.size[0])
        try:
            paint_page(context, pages[index], settings, index + 1, len(pages))
        except (ValueError, cairo.Error):
            self.status.set_text("This page could not be previewed. Review the PDF settings and try again.")

    def save_pdf(self, *_args):
        try:
            output = pdf_bytes(self.ordered_pages(), self.settings())
        except (ValueError, cairo.Error, MemoryError):
            self.status.set_text("QuickShot couldn’t prepare the PDF. Review the settings and try again.")
            return

        def failed():
            self.status.set_text("QuickShot couldn’t save the PDF. Choose a writable location and try again.")

        def save(path):
            try:
                write_atomic(path, output)
            except OSError:
                failed()
                return
            self.get_transient_for().set_status("PDF saved.")
            self.close()

        choose_file(self, "Save PDF", save, failed, "QuickShot.pdf")
