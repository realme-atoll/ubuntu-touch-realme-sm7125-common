#!/usr/bin/env python3
"""Patch camera.ubports QML for SM7125 top panel clearance, shutter feedback, EXIF, and undefined orientation."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qmlpatch import patch_file

LABEL = "sm7125-patch-camera"
APP_REL = "usr/share/click/preinstalled/camera.ubports/4.2.1/qml/camera-app.qml"
FEEDBACK_REL = "usr/share/click/preinstalled/camera.ubports/4.2.1/qml/Viewfinder/ShootFeedback.qml"
OVERLAY_REL = "usr/share/click/preinstalled/camera.ubports/4.2.1/qml/Viewfinder/ViewFinderOverlay.qml"

APP_REPLACEMENTS = [
    (
        "    flags: Qt.Window | 0x00800000\n",
        "    flags: Qt.Window // sm7125-camera-flags: keep top panel visible below cutout\n",
    ),
    (
        "    readonly property int sensorOrientationAngle: angleToSensorOrientation[sensorOrientation]\n",
        "    readonly property int sensorOrientationAngle: angleToSensorOrientation[sensorOrientation] !== undefined ? angleToSensorOrientation[sensorOrientation] : 0\n",
    ),
]

FEEDBACK_REPLACEMENTS = [
    (
        "\t\tshootFeedback.opacity = 1.0;\n",
        "\t\tshootFeedback.opacity = 0.35; // sm7125-shoot-feedback\n",
    ),
    (
        "\t\tfrom: 1.0\n",
        "\t\tfrom: 0.35\n",
    ),
]

OVERLAY_REPLACEMENTS = [
    (
        "        property bool hasEXIF: false // Should it even be enabled by default?\n",
        "        property bool hasEXIF: true // sm7125-exif: keep EXIF enabled by default so Image Info shows details\n",
    ),
]


def main() -> int:
    root = sys.argv[1] if len(sys.argv) > 1 else "/"
    patch_file(os.path.join(root, APP_REL), LABEL, "sm7125-camera-flags", APP_REPLACEMENTS)
    patch_file(os.path.join(root, FEEDBACK_REL), LABEL, "sm7125-shoot-feedback", FEEDBACK_REPLACEMENTS)
    patch_file(os.path.join(root, OVERLAY_REL), LABEL, "sm7125-exif", OVERLAY_REPLACEMENTS)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
