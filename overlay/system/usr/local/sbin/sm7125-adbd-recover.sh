#!/bin/sh
# Recover adbd if a transient USB bus reset (FUNCTIONFS_DISABLE) destroyed
# UsbFfsConnection and left adbd running permanently offline.
set -u

LOCK=/run/sm7125-adbd-recover.lock
GADGET=/sys/kernel/config/usb_gadget/g1
STATE_FILE=/sys/devices/virtual/android_usb/android0/state

exec 9>"$LOCK"
flock -n 9 || exit 0

sleep 0.5

[ -f "$GADGET/UDC" ] || exit 0
[ -L "$GADGET/configs/c.1/ffs.adb" ] || exit 0
[ "$(cat "$STATE_FILE" 2>/dev/null)" = "CONFIGURED" ] || exit 0

mode="$(dbus-send --system --print-reply=literal --dest=com.meego.usb_moded \
    /com/meego/usb_moded com.meego.usb_moded.mode_request 2>/dev/null | awk '{print $NF}')"
case "$mode" in
    *_adb) ;;
    *) exit 0 ;;
esac

pid="$(systemctl show -p MainPID --value adbd.service 2>/dev/null)"
[ -n "$pid" ] && [ "$pid" -gt 0 ] 2>/dev/null || exit 0

last="$(journalctl -b _PID="$pid" --no-pager -o cat 2>/dev/null \
    | grep -E 'FUNCTIONFS_ENABLE|UsbFfsConnection being destroyed|UsbFfs: offline' \
    | tail -n 1)"
reason=""
case "$last" in
    *"UsbFfsConnection being destroyed"*|*"UsbFfs: offline"*)
        reason="journal:$last"
        ;;
    *)
        if ! ls -l "/proc/$pid/fd" 2>/dev/null | grep -q '/dev/usb-ffs/adb/ep1'; then
            reason="missing-ep1"
        fi
        ;;
esac
[ -n "$reason" ] || exit 0

udc="$(ls /sys/class/udc 2>/dev/null | head -n 1)"
[ -n "$udc" ] || exit 0

logger -t sm7125-adbd-recover "Recovering adbd pid=$pid ($reason); restarting and rebinding $udc"

echo "" > "$GADGET/UDC" 2>/dev/null || true
systemctl restart adbd.service 2>/dev/null || true

for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    pid="$(systemctl show -p MainPID --value adbd.service 2>/dev/null)"
    if [ -n "$pid" ] && [ "$pid" -gt 0 ] 2>/dev/null && \
       ls -l "/proc/$pid/fd" 2>/dev/null | grep -q '/dev/usb-ffs/adb/ep0'; then
        sleep 0.2
        break
    fi
    sleep 0.1
done

echo "$udc" > "$GADGET/UDC" 2>/dev/null || true
sleep 0.5
