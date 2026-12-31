#!/bin/sh
# Prepare SM7125 firmware search path, ION/KGSL permissions, merged ueventd.rc,
# and vibrator-stripped VINTF manifest before Android LXC starts.

if [ -d /android/vendor/firmware_mnt/image ] && [ -w /sys/module/firmware_class/parameters/path ]; then
    printf '%s' /android/vendor/firmware_mnt/image > /sys/module/firmware_class/parameters/path 2>/dev/null || true
fi

chmod 0666 /dev/ion /dev/kgsl-3d0 2>/dev/null || true

# Android 11 ueventd opens /vendor/ueventd.rc with O_NOFOLLOW, failing ELOOP on
# the symlink to /vendor/etc/ueventd.rc; merge both files for bind-mounting.
if [ -r /android/system/etc/ueventd.rc ] && [ -r /android/vendor/etc/ueventd.rc ]; then
    if { cat /android/system/etc/ueventd.rc; echo; cat /android/vendor/etc/ueventd.rc; } > /run/sm7125-ueventd.rc.tmp 2>/dev/null; then
        chmod 0644 /run/sm7125-ueventd.rc.tmp 2>/dev/null || true
        mv -f /run/sm7125-ueventd.rc.tmp /run/sm7125-ueventd.rc
    else
        rm -f /run/sm7125-ueventd.rc.tmp 2>/dev/null || true
    fi
fi

# Strip disabled android.hardware.vibrator@1.0 (see lxc/android/config) so host
# hwservicemanager does not stall clients (e.g. Waydroid HALIUM_11 via /dev/host_hwbinder).
if [ -r /android/vendor/etc/vintf/manifest.xml ] && command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY' 2>/dev/null || true
import os, xml.etree.ElementTree as ET
src = "/android/vendor/etc/vintf/manifest.xml"
dst = "/run/sm7125-vendor-manifest.xml"
tmp = dst + ".tmp"
tree = ET.parse(src)
root = tree.getroot()
removed = 0
for hal in list(root.findall("hal")):
    name = hal.find("name")
    if name is not None and name.text and name.text.strip() == "android.hardware.vibrator":
        root.remove(hal)
        removed += 1
if removed:
    tree.write(tmp, encoding="utf-8", xml_declaration=True)
    os.chmod(tmp, 0o644)
    os.replace(tmp, dst)
PY
fi
exit 0
