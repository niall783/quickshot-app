"""Shared drawing for the editor, full-resolution PNGs and printable PDFs."""

from dataclasses import dataclass
from io import BytesIO
from math import atan2, cos, pi, sin
import os
import stat

import cairo
import gi

gi.require_version("Gdk", "4.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Gdk, GdkPixbuf, GLib, Pango, PangoCairo

from .document import COLORS

MAX_IMAGE_BYTES = 64 * 1024 * 1024
MAX_IMAGE_PIXELS = 32_000_000
IMAGE_FORMATS = {"png", "jpeg", "tiff"}


def read_image(path):
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as file:
        if not stat.S_ISREG(os.fstat(file.fileno()).st_mode):
            raise ValueError("Choose a regular image file")
        return file.read(MAX_IMAGE_BYTES + 1)


def decode(original):
    if not original or len(original) > MAX_IMAGE_BYTES:
        raise ValueError("Image is empty or too large")
    loader = GdkPixbuf.PixbufLoader()
    too_large = False

    def limit_size(source, width, height):
        nonlocal too_large
        too_large = width * height > MAX_IMAGE_PIXELS
        if too_large:
            source.set_size(1, 1)

    loader.connect("size-prepared", limit_size)
    try:
        try:
            loader.write(original)
        finally:
            loader.close()
    except GLib.Error as error:
        raise ValueError("Invalid image") from error
    image_format = loader.get_format()
    image = loader.get_pixbuf()
    if too_large or image is None or image_format is None or image_format.get_name() not in IMAGE_FORMATS:
        raise ValueError("Unsupported image")
    return image.apply_embedded_orientation() or image


def layout_text(context, text, size, width=None):
    layout = PangoCairo.create_layout(context)
    font = Pango.FontDescription.from_string("Sans")
    font.set_absolute_size(round(size * Pango.SCALE))
    layout.set_font_description(font)
    layout.set_text(text, -1)
    if width is not None:
        layout.set_width(round(width * Pango.SCALE))
        layout.set_wrap(Pango.WrapMode.WORD_CHAR)
    return layout


def text_size(context, mark):
    return layout_text(context, mark.text, mark.font_size).get_pixel_size()


def paint_image(context, image, marks):
    context.save()
    context.rectangle(0, 0, image.get_width(), image.get_height())
    context.clip()
    Gdk.cairo_set_source_pixbuf(context, image, 0, 0)
    context.paint()
    for mark in marks:
        if mark.tool == "text" and not mark.text:
            continue
        context.set_source_rgb(*COLORS[mark.color])
        context.set_line_width(mark.width)
        context.set_line_cap(cairo.LINE_CAP_ROUND)
        context.set_line_join(cairo.LINE_JOIN_ROUND)
        if mark.tool == "box":
            context.rectangle(*mark.bounds)
            context.stroke()
        elif mark.tool == "arrow":
            sx, sy = mark.start
            ex, ey = mark.end
            angle = atan2(ey - sy, ex - sx)
            length = min(max(mark.width * 4, 10), max(1, ((ex - sx) ** 2 + (ey - sy) ** 2) ** 0.5 * 0.6))
            context.move_to(sx, sy)
            context.line_to(ex, ey)
            for direction in (-1, 1):
                wing = angle + direction * pi / 6
                context.move_to(ex, ey)
                context.line_to(ex - length * cos(wing), ey - length * sin(wing))
            context.stroke()
        else:
            context.move_to(*mark.start)
            PangoCairo.show_layout(context, layout_text(context, mark.text, mark.font_size))
    context.restore()


def png_bytes(image, marks):
    surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, image.get_width(), image.get_height())
    paint_image(cairo.Context(surface), image, marks)
    output = BytesIO()
    surface.write_to_png(output)
    return output.getvalue()


PAPER = {"A4": (595.28, 841.89), "A3": (841.89, 1190.55), "US Letter": (612, 792), "US Legal": (612, 1008)}
MARGINS = (10, 15, 20, 25)


@dataclass(frozen=True)
class PdfSettings:
    paper: str = "A4"
    landscape: bool = False
    margin_mm: int = 15
    header: str = ""
    footer: str = ""
    numbered: bool = True

    def __post_init__(self):
        if self.paper not in PAPER or self.margin_mm not in MARGINS:
            raise ValueError("Unsupported PDF settings")
        if len(self.header) > 250 or len(self.footer) > 250:
            raise ValueError("PDF text is too long")

    @property
    def size(self):
        width, height = PAPER[self.paper]
        return (height, width) if self.landscape else (width, height)


def paint_page(context, page, settings, number, total):
    image, marks = page
    page_width, page_height = settings.size
    margin = settings.margin_mm * 72 / 25.4
    available_width = page_width - 2 * margin
    top, bottom = margin, page_height - margin
    context.save()
    context.set_source_rgb(1, 1, 1)
    context.rectangle(0, 0, page_width, page_height)
    context.fill()
    context.set_source_rgb(0.10, 0.10, 0.10)
    if settings.header:
        header = layout_text(context, settings.header, 12, available_width)
        context.move_to(margin, top)
        PangoCairo.show_layout(context, header)
        top += header.get_pixel_size()[1] + 10
    if settings.numbered:
        label = layout_text(context, f"Page {number} of {total}", 9)
        width, height = label.get_pixel_size()
        bottom -= height
        context.move_to(page_width - margin - width, bottom)
        PangoCairo.show_layout(context, label)
        bottom -= 8
    if settings.footer:
        footer = layout_text(context, settings.footer, 10, available_width)
        bottom -= footer.get_pixel_size()[1]
        context.move_to(margin, bottom)
        PangoCairo.show_layout(context, footer)
        bottom -= 10
    if bottom <= top:
        context.restore()
        raise ValueError("PDF text leaves no room for the image")
    width, height = image.get_width(), image.get_height()
    scale = min(available_width / width, (bottom - top) / height)
    context.translate((page_width - width * scale) / 2, (top + bottom - height * scale) / 2)
    context.scale(scale, scale)
    paint_image(context, image, marks)
    context.restore()


def pdf_bytes(pages, settings):
    if not pages:
        raise ValueError("Select an image for PDF export")
    output = BytesIO()
    with cairo.PDFSurface(output, *settings.size) as surface:
        context = cairo.Context(surface)
        for number, page in enumerate(pages, 1):
            paint_page(context, page, settings, number, len(pages))
            context.show_page()
    return output.getvalue()
