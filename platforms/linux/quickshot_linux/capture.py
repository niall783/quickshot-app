"""User-authorized interactive capture through the desktop's screenshot portal."""

from uuid import uuid4

from gi.repository import Gio, GLib

PORTAL = "org.freedesktop.portal.Desktop"
DESKTOP = "/org/freedesktop/portal/desktop"
SCREENSHOT = "org.freedesktop.portal.Screenshot"
REQUEST = "org.freedesktop.portal.Request"


class Capture:
    def __init__(self, complete):
        self.complete = complete
        self.connection = None
        self.handle = None
        self.subscription = 0
        self.timeout = GLib.timeout_add_seconds(180, self.expire)
        self.finished = False
        Gio.bus_get(Gio.BusType.SESSION, None, self.connected)

    def connected(self, _source, result, *_args):
        if self.finished:
            return
        try:
            self.connection = Gio.bus_get_finish(result)
        except GLib.Error:
            self.finish(None, "capture-unavailable")
            return
        token = f"quickshot_{uuid4().hex}"
        sender = self.connection.get_unique_name().lstrip(":").replace(".", "_")
        self.listen(f"{DESKTOP}/request/{sender}/{token}")
        options = {
            "interactive": GLib.Variant("b", True),
            "handle_token": GLib.Variant("s", token),
        }
        self.connection.call(
            PORTAL, DESKTOP, SCREENSHOT, "Screenshot", GLib.Variant("(sa{sv})", ("", options)),
            GLib.VariantType.new("(o)"), Gio.DBusCallFlags.NONE, 15_000, None, self.requested,
        )

    def listen(self, handle):
        if self.subscription:
            self.connection.signal_unsubscribe(self.subscription)
        self.handle = handle
        self.subscription = self.connection.signal_subscribe(
            PORTAL, REQUEST, "Response", handle, None, Gio.DBusSignalFlags.NONE, self.response,
        )

    def requested(self, connection, result, *_args):
        if self.finished:
            return
        try:
            handle, = connection.call_finish(result).unpack()
        except GLib.Error:
            self.finish(None, "capture-unavailable")
            return
        if handle != self.handle:
            self.listen(handle)

    def response(self, _connection, _sender, _path, _interface, _signal, parameters, *_data):
        status, values = parameters.unpack()
        if status == 1:
            self.finish(None, None)
            return
        uri = values.get("uri")
        if status != 0 or not isinstance(uri, str):
            self.finish(None, "capture-failed")
            return
        path = Gio.File.new_for_uri(uri).get_path()
        self.finish(path, None if path else "capture-failed")

    def expire(self):
        self.timeout = 0
        self.cancel("capture-unavailable")
        return GLib.SOURCE_REMOVE

    def cancel(self, error=None):
        if not self.finished and self.connection and self.handle:
            self.connection.call(
                PORTAL, self.handle, REQUEST, "Close", None, None,
                Gio.DBusCallFlags.NONE, 5000, None, None,
            )
        self.finish(None, error)

    def finish(self, path, error):
        if self.finished:
            return
        self.finished = True
        if self.timeout:
            GLib.source_remove(self.timeout)
        if self.subscription:
            self.connection.signal_unsubscribe(self.subscription)
        self.complete(path, error)
