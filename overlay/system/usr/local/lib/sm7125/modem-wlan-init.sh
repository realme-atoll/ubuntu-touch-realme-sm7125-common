#!/bin/sh
# Bring up Qualcomm subsystems after cnss-daemon starts, then wait for WLAN FW
# and enable qca_cld3_wlan (wlan0). Called AFTER /dev/subsys_modem is opened on
# fd 3 by sm7125-subsys.sh so modem + WLAN PD are already booting.

MODE="${1:-all}"

wait_cnss_and_boot_subsys() {
    # Keep UFS RPMB well-known LUN (W-LUN 0x44 -> SCSI LUN 49476, typically sg2) awake
    # so qseecomd/Gatekeeper/Goodix TA never hit EBUSY (-16).
    for sg in /sys/class/scsi_generic/sg*; do
        case "$(readlink -f "$sg/device" 2>/dev/null)" in
            *:49476)
                [ -w "$sg/device/power/control" ] && echo on > "$sg/device/power/control" 2>/dev/null || true
                ;;
        esac
    done

    for _ in $(seq 1 30); do
        if [ "$(getprop init.svc.cnss-daemon 2>/dev/null)" = "running" ] && [ -e /dev/subsys_modem ]; then
            break
        fi
        sleep 1
    done

    echo 1 > /sys/kernel/boot_adsp/boot 2>/dev/null || true
    echo 1 > /sys/kernel/boot_cdsp/boot 2>/dev/null || true
    echo 1 > /sys/devices/virtual/npu/msm_npu/boot 2>/dev/null || true
}

modem_online() {
    for s in /sys/bus/msm_subsys/devices/subsys*; do
        [ -r "$s/name" ] || continue
        read -r name < "$s/name" || continue
        [ "$name" = modem ] || continue
        read -r state < "$s/state" && [ "$state" = ONLINE ]
        return
    done
    return 1
}

wait_wlan() {
    [ -d /sys/class/net/wlan0 ] && return 0

    read -r start _ < /proc/uptime || return 1
    deadline=$((${start%%.*} + 60))
    attempts=0
    reason="startup timed out"
    while :; do
        [ -d /sys/class/net/wlan0 ] && return 0
        read -r now _ < /proc/uptime || return 1
        [ "${now%%.*}" -lt "$deadline" ] && [ "$attempts" -lt 3 ] || break
        if ! modem_online; then
            reason="modem is not online"
        elif [ ! -c /dev/wlan ]; then
            reason="missing /dev/wlan character device"
        elif [ ! -c /dev/ipa ]; then
            reason="missing /dev/ipa character device"
        else
            attempts=$((attempts + 1))
            if ! printf '1\n' > /dev/ipa 2>/dev/null; then
                echo "modem-wlan-init: failed to enable /dev/ipa (attempt $attempts)" >&2
            fi
            if printf 'ON\n' > /dev/wlan; then
                reason="driver did not register wlan0"
            else
                reason="failed to write ON to /dev/wlan"
                echo "modem-wlan-init: $reason (attempt $attempts)" >&2
            fi
            i=0
            while [ "$i" -lt 5 ]; do
                [ -d /sys/class/net/wlan0 ] && return 0
                sleep 1
                i=$((i + 1))
            done
            continue
        fi
        sleep 1
    done

    echo "modem-wlan-init: wlan0 unavailable after $attempts attempts ($reason)" >&2
    return 1
}

case "$MODE" in
    subsys) wait_cnss_and_boot_subsys ;;
    wlan) wait_wlan ;;
    *)
        wait_cnss_and_boot_subsys
        wait_wlan
        ;;
esac
