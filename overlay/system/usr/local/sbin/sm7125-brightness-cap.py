#!/usr/bin/env python3
"""Restore automatic brightness when repowerd joins a running Lomiri session."""

import os

from gi.repository import Gio, GLib


def restore_auto(bus, name, owner):
    # The indicator replays the saved manual level. Send auto mode only to
    # this instance of repowerd, without waking or starting another one.
    if settings.get_boolean("auto-brightness"):
        bus.call(owner, "/com/canonical/Unity/Screen", name,
                 "userAutobrightnessEnable", GLib.Variant("(b)", (True,)),
                 None, Gio.DBusCallFlags.NO_AUTO_START, 2000, None)


if __name__ == "__main__":
    runtime = f"/run/user/{os.getuid()}"
    os.environ.update(XDG_RUNTIME_DIR=runtime,
                      DBUS_SESSION_BUS_ADDRESS=f"unix:path={runtime}/bus")
    session = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    session.set_exit_on_close(True)
    settings = Gio.Settings.new("com.lomiri.touch.system")
    system = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
    system.set_exit_on_close(True)
    Gio.bus_watch_name_on_connection(system, "com.canonical.Unity.Screen",
                                     Gio.BusNameWatcherFlags.NONE, restore_auto, None)
    GLib.MainLoop().run()
