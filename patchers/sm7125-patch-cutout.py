#!/usr/bin/env python3
"""Inject the system-wide SM7125 cutout protection ring into Lomiri Shell.qml."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qmlpatch import patch_file

LABEL = "sm7125-patch-cutout"
SHELL_REL = "usr/share/lomiri/Shell.qml"
CUTOUT_REL_CANDIDATES = (
    "opt/halium-overlay/usr/share/lomiri/Components/CutoutOverlay.qml",
    "usr/share/lomiri/Components/CutoutOverlay.qml",
)

ANCHOR = (
    "        anchors.fill: parent\n"
    "        /* Dimmer overlay must cover everything. */\n"
    "        z: 100\n"
    "    }\n"
)
INJECT = (
    ANCHOR
    + "\n"
    "    CutoutOverlay {\n"
    "        // sm7125-cutout-overlay: idle small ring + front-camera large protection ring.\n"
    "        visible: true\n"
    "        anchors.fill: parent\n"
    "        z: 150\n"
    "    }\n"
)


def main() -> int:
    root = sys.argv[1] if len(sys.argv) > 1 else "/"
    if not any(os.path.isfile(os.path.join(root, rel)) for rel in CUTOUT_REL_CANDIDATES):
        return 0
    patch_file(os.path.join(root, SHELL_REL), LABEL, "sm7125-cutout-overlay", [(ANCHOR, INJECT)])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
