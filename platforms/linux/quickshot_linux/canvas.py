"""A native GTK drawing area for editing marks on a screenshot."""

from dataclasses import replace
from math import hypot

import cairo
from gi.repository import Gdk, Gtk

from .document import Mark
from .render import paint_image, text_size


class Canvas(Gtk.DrawingArea):
    def __init__(self, editor):
        super().__init__(hexpand=True, vexpand=True, focusable=True)
        self.editor = editor
        self.set_draw_func(self.draw)
        self.tool = "select"
        self.preview = None
        self.origin = None
        self.baseline = None
        self.handle = None
        self.set_content_width(480)
        self.set_content_height(320)
        drag = Gtk.GestureDrag.new()
        drag.set_button(1)
        drag.connect("drag-begin", self.begin)
        drag.connect("drag-update", self.drag)
        drag.connect("drag-end", self.end)
        drag.connect("cancel", lambda *_args: self.cancel())
        self.add_controller(drag)
        click = Gtk.GestureClick.new()
        click.set_button(1)
        click.connect("pressed", self.pressed)
        self.add_controller(click)
        keys = Gtk.EventControllerKey.new()
        keys.connect("key-pressed", self.key_pressed)
        self.add_controller(keys)

    def frame(self, width=None, height=None):
        image = self.editor.image
        if image is None:
            return 0, 0, 1
        width = self.get_width() if width is None else width
        height = self.get_height() if height is None else height
        image_width, image_height = image.get_width(), image.get_height()
        scale = max(0.01, min((width - 24) / image_width, (height - 24) / image_height, 1))
        return (width - image_width * scale) / 2, (height - image_height * scale) / 2, scale

    def draw(self, _widget, context, width, height):
        context.set_source_rgb(0.15, 0.17, 0.20)
        context.paint()
        if self.editor.image is None:
            return
        x, y, scale = self.frame(width, height)
        context.save()
        context.translate(x, y)
        context.scale(scale, scale)
        marks = list(self.editor.edits.marks)
        if self.preview:
            if self.tool == "select" and self.editor.selected is not None:
                marks[self.editor.selected] = self.preview
            else:
                marks.append(self.preview)
        paint_image(context, self.editor.image, marks)
        if self.editor.selected is not None:
            self.outline(context, marks[self.editor.selected], scale)
        context.restore()

    @staticmethod
    def outline(context, mark, scale):
        x, y, width, height = mark.bounds
        if mark.tool == "text":
            x, y = mark.start
            width, height = text_size(context, mark)
        gap = (mark.width / 2 if mark.tool != "text" else 0) + 3 / scale
        context.set_line_width(1 / scale)
        context.set_dash([4 / scale, 3 / scale])
        context.set_source_rgb(0.1, 0.55, 1)
        context.rectangle(x - gap, y - gap, width + 2 * gap, height + 2 * gap)
        context.stroke()
        context.set_dash([])
        for hx, hy in mark.handles():
            context.set_source_rgb(0.98, 0.98, 1)
            context.arc(hx, hy, 4 / scale, 0, 6.28319)
            context.fill_preserve()
            context.set_source_rgb(0.1, 0.55, 1)
            context.stroke()

    def image_point(self, x, y, clamp=False):
        ox, oy, scale = self.frame()
        px, py = (x - ox) / scale, (y - oy) / scale
        if clamp:
            image = self.editor.image
            px = min(max(px, 0), image.get_width())
            py = min(max(py, 0), image.get_height())
        return px, py

    def inside(self, point):
        image = self.editor.image
        return image is not None and 0 <= point[0] <= image.get_width() and 0 <= point[1] <= image.get_height()

    def pressed(self, _gesture, count, x, y):
        self.grab_focus()
        if self.editor.image is None:
            return
        point = self.image_point(x, y)
        if self.tool == "text" and count == 1 and self.inside(point):
            self.editor.add_text(point)
        elif self.tool == "select" and count == 2:
            index = self.pick(point)
            if index is not None and self.editor.edits.marks[index].tool == "text":
                self.editor.select(index)
                self.editor.edit_text()

    def pick(self, point):
        scale = self.frame()[2]
        context = cairo.Context(cairo.ImageSurface(cairo.FORMAT_ARGB32, 1, 1))
        marks = self.editor.edits.marks
        for index in range(len(marks) - 1, -1, -1):
            mark = marks[index]
            measured = text_size(context, mark) if mark.tool == "text" else (0, 0)
            if mark.hit(point, 6 / scale, measured):
                return index
        return None

    def begin(self, _gesture, x, y):
        self.cancel()
        if self.editor.image is None or self.tool == "text":
            return
        point = self.image_point(x, y)
        if self.tool == "select":
            selected = self.editor.selected_mark
            if selected:
                handles = selected.handles()
                if handles:
                    nearest = min(range(len(handles)), key=lambda index: hypot(point[0] - handles[index][0], point[1] - handles[index][1]))
                    if hypot(point[0] - handles[nearest][0], point[1] - handles[nearest][1]) <= 9 / self.frame()[2]:
                        self.handle = nearest
                        self.baseline = selected
                        self.origin = (x, y)
                        return
            self.editor.select(self.pick(point))
            self.baseline = self.editor.selected_mark
        elif self.inside(point):
            self.baseline = self.editor.styled_mark(self.tool, point, point)
        if self.baseline:
            self.origin = (x, y)

    def drag(self, _gesture, dx, dy):
        if self.origin is None:
            return
        x, y = self.origin
        point = self.image_point(x + dx, y + dy, clamp=True)
        if self.handle is not None:
            self.preview = self.baseline.resized(self.handle, point)
        elif self.tool == "select":
            scale = self.frame()[2]
            self.preview = self.baseline.moved(dx / scale, dy / scale)
        else:
            self.preview = replace(self.baseline, end=point)
        self.queue_draw()

    def end(self, gesture, dx, dy):
        self.drag(gesture, dx, dy)
        mark = self.preview
        self.cancel()
        if mark and mark.usable():
            self.editor.commit_mark(mark, replace_selected=self.tool == "select")

    def cancel(self):
        self.origin = self.preview = self.baseline = self.handle = None
        self.queue_draw()

    def key_pressed(self, _keys, keyval, _keycode, state):
        if state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SUPER_MASK):
            return False
        key = Gdk.keyval_name(keyval)
        if key == "Escape":
            self.cancel()
            self.editor.select(None)
            return True
        tools = {"v": "select", "a": "arrow", "b": "box", "t": "text"}
        if key in tools:
            self.editor.tools[tools[key]].set_active(True)
            return True
        return False
