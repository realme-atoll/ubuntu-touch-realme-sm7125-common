#!/bin/sh
# Fix LXC camera/fingerprint permissions and reload sensor + camera HALs.

if /usr/bin/lxc-info -n android -s 2>/dev/null | grep -q RUNNING; then
    /usr/bin/lxc-attach -n android -- /system/bin/sh -c '
        /system/bin/chown system:camera /dev/media* /dev/v4l-subdev* /dev/video[0-9]* 2>/dev/null
        /system/bin/chmod 0660 /dev/media* /dev/v4l-subdev* /dev/video[0-9]* 2>/dev/null
        /system/bin/chown system:system /dev/goodix_fp 2>/dev/null
        /system/bin/chmod 0660 /dev/goodix_fp 2>/dev/null
        /system/bin/mkdir -p /data/system/users/0/fpdata /data/vendor_de/0/fpdata 2>/dev/null
        /system/bin/chown system:system /data/system/users/0/fpdata /data/vendor_de/0/fpdata 2>/dev/null
        /system/bin/chmod 0770 /data/system/users/0/fpdata /data/vendor_de/0/fpdata 2>/dev/null
        /system/bin/killall android.hardware.sensors@2.0-service.multihal android.hardware.camera.provider@2.4-service_64 2>/dev/null || true
    ' || true

    for _ in $(seq 1 15); do
        if /usr/bin/lxc-attach -n android -- /system/bin/pidof android.hardware.sensors@2.0-service.multihal >/dev/null 2>&1 && \
           /usr/bin/lxc-attach -n android -- /system/bin/pidof android.hardware.camera.provider@2.4-service_64 >/dev/null 2>&1; then
            break
        fi
        sleep 1
    done
    logger -t sm7125-camera "Updated camera/fp perms and reloaded sensor/camera HALs"
fi

sleep 3
systemctl restart sensorfwd 2>/dev/null || true
sleep 3
systemctl restart repowerd 2>/dev/null || true
