#!/usr/bin/env python3
"""Keep Lomiri UDFPSDimmer mounted/visible so HBM teardown commits cleanly."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qmlpatch import patch_file

LABEL = "sm7125-patch-shell"
SHELL_REL = "usr/share/lomiri/Shell.qml"
UDFPS_REL_CANDIDATES = (
    "opt/halium-overlay/usr/share/lomiri/Components/UdfpsOverlay.qml",
    "usr/share/lomiri/Components/UdfpsOverlay.qml",
)

SHELL_MARKER = "hbmEnabled: Powerd.highBrightnessModeEnabled"
SHELL_REPLACEMENTS = [
    (
        "    UDFPSDimmer {\n"
        "        visible: Powerd.highBrightnessModeEnabled\n"
        "        anchors.fill: parent\n"
        "        /* Dimmer overlay must cover everything. */\n"
        "        z: 100\n"
        "    }\n",
        "    UdfpsOverlay {\n"
        "        // Keep overlay visible so cutoutCornerMask stays in scene graph during HBM teardown.\n"
        "        visible: true\n"
        "        hbmEnabled: Powerd.highBrightnessModeEnabled\n"
        "        anchors.fill: parent\n"
        "        /* Dimmer overlay must cover everything. */\n"
        "        z: 100\n"
        "    }\n",
    ),
]


def main() -> int:
    root = sys.argv[1] if len(sys.argv) > 1 else "/"
    if not any(os.path.isfile(os.path.join(root, rel)) for rel in UDFPS_REL_CANDIDATES):
        return 0
    patch_file(os.path.join(root, SHELL_REL), LABEL, SHELL_MARKER, SHELL_REPLACEMENTS)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
