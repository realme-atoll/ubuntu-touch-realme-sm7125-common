#!/bin/sh
# Bring up Qualcomm subsystems after cnss-daemon starts, then wait for WLAN FW
# and enable qca_cld3_wlan (wlan0). Called AFTER /dev/subsys_modem is opened on
# fd 3 by sm7125-subsys.sh so modem + WLAN PD are already booting.

MODE="${1:-all}"

wait_cnss_and_boot_subsys() {
    if [ -w /sys/class/scsi_generic/sg2/device/power/control ]; then
        echo on > /sys/class/scsi_generic/sg2/device/power/control 2>/dev/null || true
    fi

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

wait_wlan() {
    for _ in $(seq 1 60); do
        if [ -e /sys/class/net/wlan0 ]; then
            break
        fi
        if [ -e /dev/wlan ] && [ -e /dev/ipa ] && dmesg 2>/dev/null | grep -q "icnss: WLAN FW is ready"; then
            echo 1 > /dev/ipa 2>/dev/null || true
            echo ON > /dev/wlan 2>/dev/null || true
            sleep 2
        fi
        sleep 1
    done
}

case "$MODE" in
    subsys) wait_cnss_and_boot_subsys ;;
    wlan) wait_wlan ;;
    *)
        wait_cnss_and_boot_subsys
        wait_wlan
        ;;
esac
