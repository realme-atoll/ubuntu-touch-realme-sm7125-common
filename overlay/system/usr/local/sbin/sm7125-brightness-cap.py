#!/usr/bin/env python3
"""Follow Lomiri's automatic brightness setting on the two AMOLED models."""

import os
import pwd

CAP_NODE = "/sys/kernel/oppo_display/max_brightness"
AUTO_KEY = "auto-brightness"


def watch_mode(cap):
    # Open only the cap as root. Use the same dconf database and session bus
    # as Lomiri, without running the session client as root.
    user = pwd.getpwnam("phablet")
    os.setgroups([])
    os.setgid(user.pw_gid)
    os.setuid(user.pw_uid)
    runtime = f"/run/user/{user.pw_uid}"
    os.environ.update(HOME=user.pw_dir, USER=user.pw_name, LOGNAME=user.pw_name,
                      XDG_RUNTIME_DIR=runtime,
                      DBUS_SESSION_BUS_ADDRESS=f"unix:path={runtime}/bus")

    from gi.repository import Gio, GLib

    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    bus.set_exit_on_close(True)
    settings = Gio.Settings.new("com.lomiri.touch.system")
    loop = GLib.MainLoop()
    # Subscribe before the first read. A slider change while auto is enabled
    # only updates the saved manual value, so it must not engage the cap.
    settings.connect(f"changed::{AUTO_KEY}", lambda *_: loop.quit())
    previous = None
    while True:
        target = b"0\n" if settings.get_boolean(AUTO_KEY) else b"2047\n"
        if target != previous:
            # The kernel applies the cap under the backlight lock. Never
            # replay a stale brightness value across a screen-off event.
            cap.seek(0)
            if cap.write(target) != len(target):
                raise OSError("short write to the AMOLED brightness cap")
            previous = target
        loop.run()


if __name__ == "__main__":
    # systemd restarts the service on bus loss or sysfs failure.
    with open(CAP_NODE, "wb", buffering=0) as cap:
        watch_mode(cap)
