#!/usr/bin/env python3
"""Cap UT manual AMOLED brightness slider at 2047 while keeping 4095 for auto sunlight HBM.

Watches com.canonical.Unity.Screen.userAutobrightnessEnable and setUserBrightness
calls over system D-Bus (zero polling once initial state is known) and toggles
/sys/kernel/oppo_display/max_brightness:
  - Manual mode / slider drag: 2047 -> slider 0..100% scales smoothly to 1..2047
  - Auto-brightness enabled:      0 -> repowerd XML controls up to 4095
"""

import os
import re
import select
import signal
import subprocess
import sys
import time

CAP_NODE = "/sys/kernel/oppo_display/max_brightness"
BL_NODE = "/sys/class/backlight/panel0-backlight/brightness"
MANUAL_CAP = 2047
PHABLET_BUS = "/run/user/32011/bus"

BOOL_RE = re.compile(r"\bboolean\s+(true|false)\b")
SCHEMAS = ("com.lomiri.touch.system", "com.ubuntu.touch.system")

_running = True


def _stop(_signum, _frame):
    global _running
    _running = False


def parse_bool(text):
    m = BOOL_RE.search(text)
    if not m:
        return None
    return m.group(1) == "true"


def apply_cap(auto_enabled, last_state):
    target = 0 if auto_enabled else MANUAL_CAP
    if target == last_state:
        return last_state
    try:
        with open(CAP_NODE, "w", encoding="ascii") as f:
            f.write(f"{target}\n")
    except OSError as exc:
        print(f"sm7125-brightness-cap: failed writing {CAP_NODE}: {exc}", file=sys.stderr, flush=True)
        return last_state
    # Only re-apply current brightness when engaging the manual cap so clearing
    # the cap never flashes raw 4095 before repowerd sets its next auto level.
    if target == MANUAL_CAP:
        try:
            with open(BL_NODE, "r", encoding="ascii") as f:
                cur = f.read().strip()
            if cur and int(cur) > 0:
                with open(BL_NODE, "w", encoding="ascii") as f:
                    f.write(f"{cur}\n")
        except (OSError, ValueError):
            pass
    print(f"sm7125-brightness-cap: auto_brightness={auto_enabled} -> max_brightness_cap={target}", flush=True)
    return target


def query_initial_auto_brightness():
    env_prefix = (
        f"DBUS_SESSION_BUS_ADDRESS=unix:path={PHABLET_BUS} "
        if os.path.exists(PHABLET_BUS)
        else ""
    )
    for schema in SCHEMAS:
        try:
            res = subprocess.run(
                ["su", "-", "phablet", "-c", f"{env_prefix}gsettings get {schema} auto-brightness"],
                capture_output=True,
                text=True,
                timeout=5,
                check=False,
            )
        except (OSError, subprocess.SubprocessError):
            continue
        out = res.stdout.strip()
        if res.returncode == 0 and out in ("true", "false"):
            return out == "true"
    return None


class AutoBrightnessParser:
    """Incremental line parser for dbus-monitor Unity.Screen method calls."""

    def __init__(self):
        self._awaiting_arg = False

    def feed(self, line):
        if "method call" in line and "member=setUserBrightness" in line:
            self._awaiting_arg = False
            return False
        if "method call" in line and "member=userAutobrightnessEnable" in line:
            self._awaiting_arg = True
            return None
        if self._awaiting_arg:
            val = parse_bool(line)
            if val is not None:
                self._awaiting_arg = False
                return val
            if line.startswith(("signal ", "method ", "error ")):
                self._awaiting_arg = False
        return None


def iter_auto_brightness_calls(stream):
    parser = AutoBrightnessParser()
    for line in stream:
        val = parser.feed(line)
        if val is not None:
            yield val


def main():
    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    if not os.path.exists(CAP_NODE):
        return 0

    last_state = None
    while _running:
        # Start monitor before initial query so no transition is missed during startup.
        try:
            proc = subprocess.Popen(
                [
                    "dbus-monitor",
                    "--system",
                    "type='method_call',interface='com.canonical.Unity.Screen',member='userAutobrightnessEnable'",
                    "type='method_call',interface='com.canonical.Unity.Screen',member='setUserBrightness'",
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
            )
        except OSError as exc:
            print(f"sm7125-brightness-cap: dbus-monitor failed: {exc}", file=sys.stderr, flush=True)
            time.sleep(2)
            continue

        parser = AutoBrightnessParser()
        try:
            assert proc.stdout is not None
            while _running:
                if last_state is None:
                    initial = query_initial_auto_brightness()
                    if initial is not None:
                        last_state = apply_cap(initial, last_state)
                timeout = 2.0 if last_state is None else None
                readable, _, _ = select.select([proc.stdout], [], [], timeout)
                if not readable:
                    continue
                line = proc.stdout.readline()
                if not line:
                    break
                val = parser.feed(line)
                if val is not None:
                    last_state = apply_cap(val, last_state)
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()
        if _running:
            time.sleep(2)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
