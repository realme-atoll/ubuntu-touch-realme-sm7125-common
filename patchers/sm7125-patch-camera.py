#!/usr/bin/env python3
"""Patch camera.ubports QML for SM7125 shutter feedback, EXIF, and undefined orientation."""

import glob
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qmlpatch import patch_file

LABEL = "sm7125-patch-camera"
CAMERA_BASE_REL = "usr/share/click/preinstalled/camera.ubports"
APP_REL = "qml/camera-app.qml"
FEEDBACK_REL = "qml/Viewfinder/ShootFeedback.qml"
OVERLAY_REL = "qml/Viewfinder/ViewFinderOverlay.qml"

APP_REPLACEMENTS = [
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


def _resolve_camera_dir(root: str) -> str:
    base = os.path.join(root, CAMERA_BASE_REL)
    current = os.path.join(base, "current")
    if os.path.isdir(current):
        return current
    candidates = sorted(
        p for p in glob.glob(os.path.join(base, "*"))
        if os.path.isdir(os.path.join(p, "qml"))
    )
    return candidates[-1] if candidates else os.path.join(base, "4.2.1")


def main() -> int:
    root = sys.argv[1] if len(sys.argv) > 1 else "/"
    cam_dir = _resolve_camera_dir(root)
    patch_file(os.path.join(cam_dir, APP_REL), LABEL, "angleToSensorOrientation[sensorOrientation] !== undefined", APP_REPLACEMENTS)
    patch_file(os.path.join(cam_dir, FEEDBACK_REL), LABEL, "sm7125-shoot-feedback", FEEDBACK_REPLACEMENTS)
    patch_file(os.path.join(cam_dir, OVERLAY_REL), LABEL, "sm7125-exif", OVERLAY_REPLACEMENTS)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
