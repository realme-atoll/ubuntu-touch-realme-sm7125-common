#!/usr/bin/env python3
"""Patch Lomiri System Settings Storage.qml to report real UFS total storage (e.g. 128 GB).

libLomiriStorageAboutPanel.so::isInternal() only recognizes ext4 (not f2fs),
so QStorageInfo/mountedVolumes omits /userdata (/dev/sda12, ~117 GB) and
Total storage only sums / + /android* (~8.1 GB) while System Reserved goes negative.
Sum all UFS LUNs (/sys/block/sd{a..g}/size) like Sailfish sm7125-patch-storage.py
so Total storage matches the real flash chip (128 GB / 64 GB dynamically) and
System Reserved accounts for all non-userdata partitions (super, firmware, GPT, etc.).
Falls back to summing mounted drives including /userdata if sysfs is unreadable.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qmlpatch import patch_file

LABEL = "sm7125-patch-storage"
STORAGE_REL = "usr/share/lomiri-system-settings/qml-plugins/about/Storage.qml"
MARKER = "sm7125-ufs-total-storage"

REPLACEMENTS = [
    (
        "            property var allDrives: {\n"
        "                var drives = [\"/\"] // Always consider /\n"
        "                var paths = [backendInfo.getDevicePath(\"/\")]\n"
        "                var systemDrives = backendInfo.mountedVolumes\n"
        "                for (var i = 0; i < systemDrives.length; i++) {\n"
        "                    var drive = systemDrives[i]\n"
        "                    var path = backendInfo.getDevicePath(drive)\n"
        "                    if (paths.indexOf(path) == -1 && // Haven't seen this device before\n"
        "                        path.charAt(0) === \"/\") { // Has a real mount point\n"
        "                        drives.push(drive)\n"
        "                        paths.push(path)\n"
        "                    }\n"
        "                }\n"
        "                return drives\n"
        "            }\n"
        "            property real diskSpace: {\n"
        "                var space = 0\n"
        "                for (var i = 0; i < allDrives.length; i++) {\n"
        "                    space += backendInfo.getTotalSpace(allDrives[i])\n"
        "                }\n"
        "                return space\n"
        "            }\n",
        f"            // {MARKER}: libLomiriStorageAboutPanel ignores f2fs /userdata.\n"
        "            property var allDrives: {\n"
        "                var drives = [\"/\"] // Always consider /\n"
        "                var paths = [backendInfo.getDevicePath(\"/\")]\n"
        "                var userdataPath = backendInfo.getDevicePath(\"/userdata\")\n"
        "                if (userdataPath && userdataPath.charAt(0) === \"/\" &&\n"
        "                    paths.indexOf(userdataPath) == -1 &&\n"
        "                    backendInfo.getTotalSpace(\"/userdata\") > 0) {\n"
        "                    drives.push(\"/userdata\")\n"
        "                    paths.push(userdataPath)\n"
        "                }\n"
        "                var systemDrives = backendInfo.mountedVolumes\n"
        "                for (var i = 0; i < systemDrives.length; i++) {\n"
        "                    var drive = systemDrives[i]\n"
        "                    var path = backendInfo.getDevicePath(drive)\n"
        "                    if (paths.indexOf(path) == -1 && // Haven't seen this device before\n"
        "                        path.charAt(0) === \"/\") { // Has a real mount point\n"
        "                        drives.push(drive)\n"
        "                        paths.push(path)\n"
        "                    }\n"
        "                }\n"
        "                return drives\n"
        "            }\n"
        "            property real sm7125UfsTotalBytes: {\n"
        "                var luns = [\"sda\", \"sdb\", \"sdc\", \"sdd\", \"sde\", \"sdf\", \"sdg\"]\n"
        "                var totalSectors = 0\n"
        "                for (var i = 0; i < luns.length; ++i) {\n"
        "                    try {\n"
        "                        var xhr = new XMLHttpRequest()\n"
        "                        xhr.open(\"GET\", \"file:///sys/block/\" + luns[i] + \"/size\", false)\n"
        "                        xhr.send()\n"
        "                        var sectors = parseFloat((xhr.responseText || \"\").trim())\n"
        "                        if (!isNaN(sectors) && sectors > 0)\n"
        "                            totalSectors += sectors\n"
        "                    } catch (e) {}\n"
        "                }\n"
        "                return totalSectors * 512\n"
        "            }\n"
        "            property real diskSpace: {\n"
        "                if (sm7125UfsTotalBytes > userdata)\n"
        "                    return sm7125UfsTotalBytes\n"
        "                var space = 0\n"
        "                for (var i = 0; i < allDrives.length; i++) {\n"
        "                    space += backendInfo.getTotalSpace(allDrives[i])\n"
        "                }\n"
        "                return space\n"
        "            }\n",
    ),
]


def main() -> int:
    root = sys.argv[1] if len(sys.argv) > 1 else "/"
    patch_file(os.path.join(root, STORAGE_REL), LABEL, MARKER, REPLACEMENTS)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
