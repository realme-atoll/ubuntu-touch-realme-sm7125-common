#!/usr/bin/env python3
"""Watch Android CameraService logcat and signal front camera (cameraId=1) state.

Single-threaded select.poll() loop over logcat stdout and libsystemd sd-bus
(zero polling, 0% CPU when idle). Mirrors state to /run/sm7125-cutout/active,
toggles /run/sm7125-cutout/front-active for FolderListModel watchers, owns
org.sm7125.Cutout on the system D-Bus, answers Introspect/GetActive, and
emits org.sm7125.Cutout.FrontCameraChanged(boolean).
"""

import ctypes
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import time

STATE_DIR = "/run/sm7125-cutout"
STATE_FILE = os.path.join(STATE_DIR, "active")
ACTIVE_MARKER = os.path.join(STATE_DIR, "front-active")
DBUS_SERVICE = b"org.sm7125.Cutout"
DBUS_PATH = b"/org/sm7125/Cutout"
DBUS_IFACE = b"org.sm7125.Cutout"
DBUS_SIGNAL = b"FrontCameraChanged"
INTROSPECT_XML = (
    b'<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"\n'
    b'"http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">\n'
    b"<node>\n"
    b'  <interface name="org.sm7125.Cutout">\n'
    b'    <method name="GetActive">\n'
    b'      <arg name="active" type="b" direction="out"/>\n'
    b"    </method>\n"
    b'    <signal name="FrontCameraChanged">\n'
    b'      <arg name="active" type="b" direction="out"/>\n'
    b"    </signal>\n"
    b"  </interface>\n"
    b'  <interface name="org.freedesktop.DBus.Introspectable">\n'
    b'    <method name="Introspect">\n'
    b'      <arg name="xml_data" type="s" direction="out"/>\n'
    b"    </method>\n"
    b"  </interface>\n"
    b'  <interface name="org.freedesktop.DBus.Peer">\n'
    b'    <method name="Ping"/>\n'
    b"  </interface>\n"
    b"</node>\n"
)
PROTECTED_CAMERA_ID = os.environ.get("SM7125_PROTECTED_CAMERA_ID", "1")

OPEN_RE = re.compile(rf"Camera\s+{re.escape(PROTECTED_CAMERA_ID)}:\s+Opened\.")
CLOSE_RE = re.compile(
    rf"(?:Closed Camera\s+{re.escape(PROTECTED_CAMERA_ID)}\."
    rf"|Camera\s+{re.escape(PROTECTED_CAMERA_ID)}:\s+Closed\b"
    rf"|Disconnected client for camera\s+{re.escape(PROTECTED_CAMERA_ID)}\b)"
)

_OBJ_HANDLER_TYPE = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p)

_running = True
_active = None
_sd_lib = None
_sd_bus = None
_sd_slot = None
_sd_cb_ref = None
_stop_r, _stop_w = os.pipe()
os.set_blocking(_stop_r, False)
os.set_blocking(_stop_w, False)


def _handle_stop(_signum, _frame):
    global _running
    _running = False
    try:
        os.write(_stop_w, b"\x01")
    except OSError:
        pass


def _on_dbus_msg(msg, _userdata, _ret_err):
    try:
        if _sd_lib.sd_bus_message_is_method_call(msg, b"org.freedesktop.DBus.Introspectable", b"Introspect"):
            _sd_lib.sd_bus_reply_method_return_s(msg, b"s", INTROSPECT_XML)
            return 1
        if _sd_lib.sd_bus_message_is_method_call(msg, DBUS_IFACE, b"GetActive"):
            _sd_lib.sd_bus_reply_method_return_b(msg, b"b", ctypes.c_int(1 if _active else 0))
            return 1
    except Exception as exc:
        print(f"sm7125-cutout-watch: dbus handler error: {exc}", file=sys.stderr, flush=True)
    return 0


def _init_sdbus():
    global _sd_lib, _sd_bus, _sd_slot, _sd_cb_ref
    try:
        lib = ctypes.CDLL("libsystemd.so.0")
        lib.sd_bus_open_system.argtypes = [ctypes.POINTER(ctypes.c_void_p)]
        lib.sd_bus_open_system.restype = ctypes.c_int
        lib.sd_bus_request_name.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint64]
        lib.sd_bus_request_name.restype = ctypes.c_int
        lib.sd_bus_add_object.argtypes = [
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p),
            ctypes.c_char_p, _OBJ_HANDLER_TYPE, ctypes.c_void_p,
        ]
        lib.sd_bus_add_object.restype = ctypes.c_int
        lib.sd_bus_message_is_method_call.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        lib.sd_bus_message_is_method_call.restype = ctypes.c_int
        reply_addr = ctypes.cast(lib.sd_bus_reply_method_return, ctypes.c_void_p).value
        lib.sd_bus_reply_method_return_s = ctypes.CFUNCTYPE(
            ctypes.c_int, ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p
        )(reply_addr)
        lib.sd_bus_reply_method_return_b = ctypes.CFUNCTYPE(
            ctypes.c_int, ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int
        )(reply_addr)
        lib.sd_bus_emit_signal.argtypes = [
            ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p,
            ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int,
        ]
        lib.sd_bus_emit_signal.restype = ctypes.c_int
        lib.sd_bus_get_fd.argtypes = [ctypes.c_void_p]
        lib.sd_bus_get_fd.restype = ctypes.c_int
        lib.sd_bus_get_events.argtypes = [ctypes.c_void_p]
        lib.sd_bus_get_events.restype = ctypes.c_int
        lib.sd_bus_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p)]
        lib.sd_bus_process.restype = ctypes.c_int
        lib.sd_bus_flush.argtypes = [ctypes.c_void_p]
        lib.sd_bus_flush.restype = ctypes.c_int
        lib.sd_bus_slot_unref.argtypes = [ctypes.c_void_p]
        lib.sd_bus_slot_unref.restype = ctypes.c_void_p
        lib.sd_bus_unref.argtypes = [ctypes.c_void_p]
        lib.sd_bus_unref.restype = ctypes.c_void_p

        bus = ctypes.c_void_p()
        rc = lib.sd_bus_open_system(ctypes.byref(bus))
        if rc < 0:
            print(f"sm7125-cutout-watch: sd_bus_open_system failed: {rc}", file=sys.stderr, flush=True)
            return
        _sd_cb_ref = _OBJ_HANDLER_TYPE(_on_dbus_msg)
        _sd_lib = lib
        _sd_bus = bus
        slot = ctypes.c_void_p()
        rc = lib.sd_bus_add_object(bus, ctypes.byref(slot), DBUS_PATH, _sd_cb_ref, None)
        if rc < 0:
            print(f"sm7125-cutout-watch: sd_bus_add_object failed: {rc}", file=sys.stderr, flush=True)
            _close_sdbus()
            return
        _sd_slot = slot
        rc = lib.sd_bus_request_name(bus, DBUS_SERVICE, 0)
        if rc < 0:
            print(f"sm7125-cutout-watch: sd_bus_request_name failed: {rc}", file=sys.stderr, flush=True)
            _close_sdbus()
            return
    except Exception as exc:
        print(f"sm7125-cutout-watch: sd-bus unavailable ({exc}); falling back to dbus-send", file=sys.stderr, flush=True)
        _close_sdbus()


def _close_sdbus():
    global _sd_lib, _sd_bus, _sd_slot
    if _sd_lib is not None:
        if _sd_slot is not None:
            _sd_lib.sd_bus_slot_unref(_sd_slot)
        if _sd_bus is not None:
            _sd_lib.sd_bus_unref(_sd_bus)
    _sd_slot = None
    _sd_bus = None
    _sd_lib = None


def _drain_sdbus():
    if _sd_lib is None or _sd_bus is None:
        return
    while True:
        rc = _sd_lib.sd_bus_process(_sd_bus, None)
        if rc < 0:
            print(f"sm7125-cutout-watch: sd_bus_process error: {rc}; closing bus", file=sys.stderr, flush=True)
            _close_sdbus()
            return
        if rc == 0:
            break
    _sd_lib.sd_bus_flush(_sd_bus)


def _resolve_logcat_cmd():
    for path in (
        "/usr/libexec/droid-hybris/system/bin/logcat",
        "/system/bin/logcat",
    ):
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return [path, "-b", "main", "-T", "1", "*:S", "Camera2ClientBase:I", "CameraService:I"]
    if shutil.which("lxc-attach"):
        return [
            "lxc-attach", "-n", "android", "--",
            "/system/bin/logcat", "-b", "main", "-T", "1",
            "*:S", "Camera2ClientBase:I", "CameraService:I",
        ]
    return None


def _publish(active: bool) -> None:
    global _active
    if _active is active:
        return
    _active = active
    os.makedirs(STATE_DIR, mode=0o755, exist_ok=True)
    tmp = STATE_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write("1\n" if active else "0\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, STATE_FILE)
    if active:
        fd = os.open(ACTIVE_MARKER, os.O_CREAT | os.O_WRONLY, 0o644)
        os.close(fd)
        os.chmod(ACTIVE_MARKER, 0o644)
    else:
        try:
            os.unlink(ACTIVE_MARKER)
        except FileNotFoundError:
            pass

    if _sd_lib is not None and _sd_bus is not None:
        rc = _sd_lib.sd_bus_emit_signal(
            _sd_bus, DBUS_PATH, DBUS_IFACE, DBUS_SIGNAL, b"b", ctypes.c_int(1 if active else 0)
        )
        if rc >= 0:
            _sd_lib.sd_bus_flush(_sd_bus)
            return
        print(f"sm7125-cutout-watch: sd_bus_emit_signal failed: {rc}", file=sys.stderr, flush=True)

    dbus_send = shutil.which("dbus-send")
    if dbus_send:
        subprocess.run(
            [
                dbus_send, "--system", "--type=signal",
                DBUS_PATH.decode(),
                f"{DBUS_IFACE.decode()}.{DBUS_SIGNAL.decode()}",
                f"boolean:{'true' if active else 'false'}",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )


def _classify_line(line: str):
    if OPEN_RE.search(line):
        return True
    if CLOSE_RE.search(line):
        return False
    return None


def _sleep_servicing_dbus(seconds: float) -> None:
    deadline = time.monotonic() + seconds
    while _running:
        rem = deadline - time.monotonic()
        if rem <= 0:
            return
        poller = select.poll()
        poller.register(_stop_r, select.POLLIN)
        bus_fd = -1
        if _sd_lib is not None and _sd_bus is not None:
            _drain_sdbus()
            if _sd_lib is not None and _sd_bus is not None:
                bus_fd = _sd_lib.sd_bus_get_fd(_sd_bus)
                ev_mask = _sd_lib.sd_bus_get_events(_sd_bus)
                if bus_fd >= 0 and ev_mask >= 0:
                    poller.register(bus_fd, ev_mask | select.POLLHUP | select.POLLERR)
                else:
                    _close_sdbus()
                    bus_fd = -1
        events = poller.poll(max(1, int(rem * 1000)))
        for fd, ev in events:
            if fd == _stop_r:
                return
            if fd == bus_fd:
                if ev & (select.POLLHUP | select.POLLERR):
                    _close_sdbus()
                else:
                    _drain_sdbus()


def main() -> int:
    signal.signal(signal.SIGTERM, _handle_stop)
    signal.signal(signal.SIGINT, _handle_stop)

    _init_sdbus()
    _publish(False)

    try:
        while _running:
            cmd = _resolve_logcat_cmd()
            if not cmd:
                _sleep_servicing_dbus(2.0)
                continue

            proc = None
            try:
                proc = subprocess.Popen(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    bufsize=0,
                )
                assert proc.stdout is not None
                log_fd = proc.stdout.fileno()
                os.set_blocking(log_fd, False)
                buf = b""

                while _running:
                    _drain_sdbus()
                    poller = select.poll()
                    poller.register(_stop_r, select.POLLIN)
                    poller.register(log_fd, select.POLLIN | select.POLLHUP | select.POLLERR)
                    bus_fd = -1
                    if _sd_lib is not None and _sd_bus is not None:
                        bus_fd = _sd_lib.sd_bus_get_fd(_sd_bus)
                        ev_mask = _sd_lib.sd_bus_get_events(_sd_bus)
                        if bus_fd >= 0 and ev_mask >= 0:
                            poller.register(bus_fd, ev_mask | select.POLLHUP | select.POLLERR)
                        else:
                            _close_sdbus()
                            bus_fd = -1

                    events = poller.poll(-1)
                    log_closed = False
                    for fd, ev in events:
                        if fd == _stop_r:
                            break
                        if fd == bus_fd:
                            if ev & (select.POLLHUP | select.POLLERR):
                                _close_sdbus()
                            else:
                                _drain_sdbus()
                        elif fd == log_fd:
                            if ev & select.POLLIN:
                                try:
                                    chunk = os.read(log_fd, 4096)
                                except BlockingIOError:
                                    continue
                                if not chunk:
                                    log_closed = True
                                else:
                                    buf += chunk
                                    if len(buf) > 65536 and b"\n" not in buf:
                                        buf = b""
                                        continue
                                    while b"\n" in buf:
                                        raw_line, buf = buf.split(b"\n", 1)
                                        line = raw_line.decode("utf-8", errors="replace")
                                        state = _classify_line(line)
                                        if state is not None:
                                            _publish(state)
                            elif ev & (select.POLLHUP | select.POLLERR):
                                log_closed = True
                    if log_closed:
                        break
            except Exception as exc:
                print(f"sm7125-cutout-watch: {exc}", file=sys.stderr, flush=True)
            finally:
                if proc is not None and proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=2)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                _publish(False)

            if _running:
                _sleep_servicing_dbus(2.0)
    finally:
        _close_sdbus()
        for fd in (_stop_r, _stop_w):
            try:
                os.close(fd)
            except OSError:
                pass

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
