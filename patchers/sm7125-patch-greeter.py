#!/usr/bin/env python3
"""Patch Lomiri Greeter for SM7125 fingerprint wake timing and passcode-page gating."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qmlpatch import patch_file

LABEL = "sm7125-patch-greeter"
GREETER_REL = "usr/share/lomiri/Greeter/Greeter.qml"
GREETER_VIEW_REL = "usr/share/lomiri/Greeter/GreeterView.qml"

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
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
