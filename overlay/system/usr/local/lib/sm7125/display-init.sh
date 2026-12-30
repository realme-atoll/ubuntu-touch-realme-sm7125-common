#!/bin/sh
# Ensure /run/sm7125-udfps/hbm_state exists on UDFPS devices and guard against
# first-boot gralloc ion_fd=-1 in vendor.qti.hardware.display.allocator-service.

if grep -qs '/run/sm7125-udfps/hbm_state' /etc/deviceinfo/devices/*.yaml 2>/dev/null; then
    mkdir -p /run/sm7125-udfps 2>/dev/null || true
    if [ ! -e /run/sm7125-udfps/hbm_state ]; then
        printf '0\n' > /run/sm7125-udfps/hbm_state 2>/dev/null || true
    fi
    chmod 0666 /run/sm7125-udfps/hbm_state 2>/dev/null || true
fi

(
    for _ in $(seq 1 20); do
        if [ -f /var/log/lightdm/unity-system-compositor.log ] && /usr/bin/lxc-info -n android -s 2>/dev/null | grep -q RUNNING; then
            LATEST_MIR="$(awk '/mirserver: Starting/{buf=""} {buf=buf"\n"$0} END{print buf}' /var/log/lightdm/unity-system-compositor.log 2>/dev/null)"
            if systemctl is-active --quiet lightdm && printf '%s\n' "$LATEST_MIR" | grep -q 'GLRenderer:' && ! printf '%s\n' "$LATEST_MIR" | grep -q 'alloc_buffer'; then
                break
            fi
            if printf '%s\n' "$LATEST_MIR" | grep -q 'alloc_buffer'; then
                # Give lightdm a brief chance to self-recover before restarting it mid-login.
                sleep 2
                LATEST_MIR="$(awk '/mirserver: Starting/{buf=""} {buf=buf"\n"$0} END{print buf}' /var/log/lightdm/unity-system-compositor.log 2>/dev/null)"
                if systemctl is-active --quiet lightdm && printf '%s\n' "$LATEST_MIR" | grep -q 'GLRenderer:' && ! printf '%s\n' "$LATEST_MIR" | grep -q 'alloc_buffer'; then
                    break
                fi
                chmod 0666 /dev/ion /dev/kgsl-3d0 2>/dev/null || true
                /usr/bin/lxc-attach -n android -- /system/bin/sh -c '/system/bin/chown system:system /dev/ion /dev/kgsl-3d0 2>/dev/null; /system/bin/chmod 0666 /dev/ion /dev/kgsl-3d0 2>/dev/null; /system/bin/killall vendor.qti.hardware.display.allocator-service 2>/dev/null || true' || true
                sleep 1
                logger -t sm7125-display "Restarted display allocator-service after gralloc alloc_buffer ENOMEM and restarting lightdm"
                systemctl reset-failed lightdm 2>/dev/null || true
                systemctl restart lightdm 2>/dev/null || true
                break
            fi
        fi
        sleep 1
    done
) &
