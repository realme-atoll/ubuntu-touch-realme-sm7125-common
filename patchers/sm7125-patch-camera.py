#!/usr/bin/env python3
"""Patch camera.ubports QML for SM7125 feedback, EXIF and camera initialization."""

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
INFO_REL = "qml/components/MediaInfoDialog.qml"
EXPORT_REL = "qml/Viewfinder/ViewFinderExportConfirmation.qml"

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

# Camera settings arrive after the viewfinder bindings on first launch and
# after changing cameras. Size consumers expect an object even while waiting.
RESOLUTION_REPLACEMENTS = [
    (
        "        if (!targetResolution) {\n",
        "        if (!targetResolution || !targetResolution.width || !targetResolution.height) {\n",
    ),
    (
        '        const label = resolution.split("x").pop() + "p";\n',
        '        if (!resolution) return ""; // sm7125-pending-resolution\n'
        '        const label = resolution.split("x").pop() + "p";\n',
    ),
    (
        '        var r = resolution ? resolution.split("x") : null;\n',
        '        if (!resolution) return Qt.size(0, 0);\n'
        '        var r = resolution.split("x");\n',
    ),
]

INFO_REPLACEMENTS = [
    ("    property url mediaUrl: null\n", '    property url mediaUrl: ""\n'),
    (
        "    property var exifData: mediaUrl != undefined ? fileOperations.getEXIFData(mediaUrl) : undefined\n",
        "    property var exifData: mediaUrl.toString().length ? fileOperations.getEXIFData(mediaUrl) : undefined\n",
    ),
]

# All three buttons are anchored to the bottom of this container. Using
# childrenRect to set its height feeds their positions back into the layout.
EXPORT_REPLACEMENTS = [
    (
        "                    height: childrenRect.height\n",
        "                    height: validateButton.height\n",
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
    patch_file(os.path.join(cam_dir, OVERLAY_REL), LABEL, "sm7125-pending-resolution", RESOLUTION_REPLACEMENTS)
    patch_file(os.path.join(cam_dir, INFO_REL), LABEL, "mediaUrl.toString().length", INFO_REPLACEMENTS)
    patch_file(os.path.join(cam_dir, EXPORT_REL), LABEL, "height: validateButton.height", EXPORT_REPLACEMENTS)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
