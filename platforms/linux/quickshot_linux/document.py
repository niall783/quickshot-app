"""Editable screenshot marks stored in image pixel coordinates."""

from dataclasses import dataclass, replace
from math import hypot, isfinite
from typing import Literal

Tool = Literal["arrow", "box", "text"]
Point = tuple[float, float]
COLORS = {
    "Red": (0.95, 0.16, 0.20),
    "Orange": (1.0, 0.45, 0.08),
    "Yellow": (1.0, 0.85, 0.12),
    "Green": (0.12, 0.72, 0.34),
    "Blue": (0.12, 0.45, 1.0),
    "Black": (0.0, 0.0, 0.0),
    "White": (1.0, 1.0, 1.0),
}


@dataclass(frozen=True)
class Mark:
    tool: Tool
    start: Point
    end: Point
    color: str = "Red"
    width: float = 4
    font_size: float = 28
    text: str = ""

    def __post_init__(self):
        if self.tool not in ("arrow", "box", "text") or self.color not in COLORS:
            raise ValueError("Invalid annotation")
        if not all(len(point) == 2 and all(isfinite(x) for x in point) for point in (self.start, self.end)):
            raise ValueError("Invalid annotation position")
        if not (1 <= self.width <= 40 and 8 <= self.font_size <= 288):
            raise ValueError("Invalid annotation style")
        if not isinstance(self.text, str) or len(self.text) > 500:
            raise ValueError("Invalid annotation text")

    @property
    def bounds(self):
        sx, sy = self.start
        ex, ey = self.end
        return min(sx, ex), min(sy, ey), abs(ex - sx), abs(ey - sy)

    def usable(self):
        width, height = self.bounds[2:]
        if self.tool == "box":
            return width >= 2 and height >= 2
        if self.tool == "arrow":
            return hypot(width, height) >= 2
        return bool(self.text.strip())

    def moved(self, dx, dy):
        return replace(
            self,
            start=(self.start[0] + dx, self.start[1] + dy),
            end=(self.end[0] + dx, self.end[1] + dy),
        )

    def hit(self, point, tolerance, text_size):
        x, y = point
        if self.tool == "arrow":
            sx, sy = self.start
            dx, dy = self.end[0] - sx, self.end[1] - sy
            length_squared = dx * dx + dy * dy
            if not length_squared:
                return False
            t = max(0, min(1, ((x - sx) * dx + (y - sy) * dy) / length_squared))
            return hypot(x - sx - t * dx, y - sy - t * dy) <= tolerance + self.width / 2
        ox, oy, width, height = self.bounds
        if self.tool == "text":
            ox, oy = self.start
            width, height = text_size
        return ox - tolerance <= x <= ox + width + tolerance and oy - tolerance <= y <= oy + height + tolerance

    def handles(self):
        if self.tool == "arrow":
            return self.start, self.end
        if self.tool == "box":
            x, y, width, height = self.bounds
            return (x, y), (x + width, y), (x, y + height), (x + width, y + height)
        return ()

    def resized(self, handle, point):
        if self.tool == "arrow":
            return replace(self, start=point) if handle == 0 else replace(self, end=point)
        return replace(self, start=self.handles()[3 - handle], end=point)


class Edits:
    """Keep immutable edit snapshots so each completed gesture is one undo step."""

    def __init__(self, marks=()):
        self.marks = tuple(marks)
        self.undo_steps = []
        self.redo_steps = []

    def commit(self, marks):
        marks = tuple(marks)
        if marks == self.marks:
            return False
        self.undo_steps.append(self.marks)
        self.redo_steps.clear()
        self.marks = marks
        return True

    def undo(self):
        if not self.undo_steps:
            return False
        self.redo_steps.append(self.marks)
        self.marks = self.undo_steps.pop()
        return True

    def redo(self):
        if not self.redo_steps:
            return False
        self.undo_steps.append(self.marks)
        self.marks = self.redo_steps.pop()
        return True
