#!/usr/bin/env python3
"""Patch Lomiri Greeter for SM7125 fingerprint wake timing and passcode-page gating."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qmlpatch import patch_file

LABEL = "sm7125-patch-greeter"
GREETER_REL = "usr/share/lomiri/Greeter/Greeter.qml"
GREETER_VIEW_REL = "usr/share/lomiri/Greeter/GreeterView.qml"
INFOGRAPHICS_REL = "usr/share/lomiri/Greeter/Infographics.qml"
COVER_PAGE_REL = "usr/share/lomiri/Greeter/CoverPage.qml"
UDFPS_REL_CANDIDATES = (
    "opt/halium-overlay/usr/share/lomiri/Components/UdfpsOverlay.qml",
    "usr/share/lomiri/Components/UdfpsOverlay.qml",
)

COVER_PAGE_HINTS = (
    "        id: chargingHint\n",
    "        id: swipeHint\n"
    '        objectName: "swipeHint"\n'
    "        property real baseOpacity: 0.5\n"
    "        opacity: 0.0\n",
)
COVER_PAGE_ANCHORS = (
    "        anchors.horizontalCenter: parent.horizontalCenter\n"
    "        anchors.bottom: parent.bottom\n"
)

INFOGRAPHICS_MARKER = "infographic.model ? infographic.model.currentDay : 0"
INFOGRAPHICS_REPLACEMENTS = [
    (
        "                if (presentCircleCounter > infographic.model.currentDay && pastCircleCounter >= pastCircles.count) {\n",
        "                if (presentCircleCounter > (infographic.model ? infographic.model.currentDay : 0) && pastCircleCounter >= pastCircles.count) {\n",
    ),
    (
        "                                to: Gradient.threeColorByIndex(index, infographic.model.currentDay, whiteTheme)\n",
        "                                to: Gradient.threeColorByIndex(index, infographic.model ? infographic.model.currentDay : 0, whiteTheme)\n",
    ),
]

GREETER_MARKER = "!(loader.item && loader.item.passwordPromptShown)"
GREETER_REPLACEMENTS = [
    (
        "    property int failedFingerprintReaderRetryDelay: 250 // time to wait before retrying a failed fingerprint read [ms]\n",
        "    property int failedFingerprintReaderRetryDelay: 50 // time to wait before retrying a failed fingerprint read [ms]\n",
    ),
    (
        "        readonly property bool idEnabled: root.active &&\n"
        "                                          root.allowFingerprint &&\n"
        "                                          Powerd.status === Powerd.On &&\n"
        "                                          Biometryd.available &&\n"
        "                                          AccountsService.enableFingerprintIdentification\n",
        "        readonly property bool idEnabled: root.active &&\n"
        "                                          root.allowFingerprint &&\n"
        "                                          d.secureFingerprint &&\n"
        "                                          !(loader.item && loader.item.passwordPromptShown) &&\n"
        "                                          Powerd.status === Powerd.On &&\n"
        "                                          Biometryd.available &&\n"
        "                                          AccountsService.enableFingerprintIdentification\n",
    ),
    (
        "        onIdEnabledChanged: restartOperation()\n",
        "        onIdEnabledChanged: {\n"
        "            fpRetryTimer.stop();\n"
        "            cancelOperation();\n"
        "            if (idEnabled) {\n"
        "                startOperation();\n"
        "            }\n"
        "        }\n",
    ),
]

GREETER_VIEW_MARKER = "readonly property bool passwordPromptShown:"
GREETER_VIEW_REPLACEMENTS = [
    (
        "    readonly property bool fullyShown: coverPage.showProgress === 1 || lockscreen.shown\n",
        "    readonly property bool fullyShown: coverPage.showProgress === 1 || lockscreen.shown\n"
        "    readonly property bool passwordPromptShown: lockscreen.shown && !coverPage.shown\n",
    ),
]


def main() -> int:
    root = sys.argv[1] if len(sys.argv) > 1 else "/"
    patch_file(os.path.join(root, GREETER_REL), LABEL, GREETER_MARKER, GREETER_REPLACEMENTS)
    patch_file(os.path.join(root, GREETER_VIEW_REL), LABEL, GREETER_VIEW_MARKER, GREETER_VIEW_REPLACEMENTS)
    patch_file(os.path.join(root, INFOGRAPHICS_REL), LABEL, INFOGRAPHICS_MARKER, INFOGRAPHICS_REPLACEMENTS)
    if any(os.path.isfile(os.path.join(root, rel)) for rel in UDFPS_REL_CANDIDATES):
        # Earlier images already moved chargingHint. Check each hint independently.
        cover_page = os.path.join(root, COVER_PAGE_REL)
        for hint in COVER_PAGE_HINTS:
            prefix = hint + COVER_PAGE_ANCHORS
            original = prefix + "        anchors.bottomMargin: units.gu(5)\n"
            updated = prefix + "        anchors.bottomMargin: units.gu(1.5)\n"
            patch_file(cover_page, LABEL, updated, [(original, updated)])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
