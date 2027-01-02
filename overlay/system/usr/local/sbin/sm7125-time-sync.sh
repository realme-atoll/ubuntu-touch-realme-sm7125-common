#!/bin/sh
# Keep Ubuntu Touch (/data/time/timekeep), timezone (/etc/writable/timezone),
# and Qualcomm/TWRP/OFRP (/mnt/vendor/persist/time/ats_1, ats_2) in sync.
MODE="${1:-sync}"

sync_timezone() {
    TZ_TARGET=$(readlink -f /etc/localtime 2>/dev/null || true)
    case "$TZ_TARGET" in
        /usr/share/zoneinfo/*)
            TZ_NAME="${TZ_TARGET#/usr/share/zoneinfo/}"
            CUR_TZ=$(cat /etc/writable/timezone 2>/dev/null || true)
            if [ -n "$TZ_NAME" ] && [ "$CUR_TZ" != "$TZ_NAME" ]; then
                printf '%s\n' "$TZ_NAME" > /etc/writable/timezone.tmp 2>/dev/null && \
                    chmod 0644 /etc/writable/timezone.tmp 2>/dev/null && \
                    mv -f /etc/writable/timezone.tmp /etc/writable/timezone 2>/dev/null || \
                    rm -f /etc/writable/timezone.tmp 2>/dev/null || true
                logger -t sm7125-time "Synced /etc/writable/timezone -> $TZ_NAME"
            fi
            ;;
    esac
}

restore_if_epoch() {
    NOW_S=$(date +%s) || return 0
    # timekeeper runs before D-Bus and timesyncd. Leave a valid native
    # restore alone and avoid calling timedatectl in this early boot path.
    if [ "$MODE" = restore ] && [ "$NOW_S" -ge 1704067200 ]; then
        return 0
    fi
    [ -r /sys/class/rtc/rtc0/since_epoch ] || return 0
    RTC_S=$(cat /sys/class/rtc/rtc0/since_epoch 2>/dev/null || echo 0)
    case "$RTC_S" in
        ''|*[!0-9]*|0) return 0 ;;
    esac

    BEST_OFF_S=0
    if [ -r /data/time/timekeep ]; then
        TK_S=$(cat /data/time/timekeep 2>/dev/null || echo 0)
        case "$TK_S" in
            ''|*[!0-9]*) ;;
            *) [ "$TK_S" -gt "$BEST_OFF_S" ] && BEST_OFF_S="$TK_S" ;;
        esac
    fi
    if [ -r /mnt/vendor/persist/time/ats_2 ]; then
        ATS_S=$(python3 -B -c 'import struct; f=open("/mnt/vendor/persist/time/ats_2","rb"); d=f.read(8); f.close(); print(struct.unpack("<Q", d)[0] // 1000 if len(d)==8 else 0)' 2>/dev/null || echo 0)
        case "$ATS_S" in
            ''|*[!0-9]*) ;;
            *) [ "$ATS_S" -gt "$BEST_OFF_S" ] && BEST_OFF_S="$ATS_S" ;;
        esac
    fi
    [ "$BEST_OFF_S" -gt 1000000000 ] || return 0

    TARGET_S=$((RTC_S + BEST_OFF_S))
    if [ "$MODE" = restore ]; then
        # Reject corrupt offsets outside 2024–2099.
        [ "$TARGET_S" -ge 1704067200 ] && [ "$TARGET_S" -lt 4102444800 ] || return 0
        NTP_SYNC=no
    else
        NTP_SYNC=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo "")
    fi

    # Restore when stuck near epoch (<2024) OR when offline and behind the persisted
    # timekeep/ats_2 offset (e.g. after a stale fallback clock boot).
    if [ "$NTP_SYNC" != "yes" ] && [ "$TARGET_S" -gt $((NOW_S + 60)) ]; then
        date -u -s "@$TARGET_S" >/dev/null 2>&1 || return 0
        mkdir -p /data/time 2>/dev/null || true
        printf '%s' "$BEST_OFF_S" > /data/time/timekeep.tmp 2>/dev/null && \
            chmod 0644 /data/time/timekeep.tmp 2>/dev/null && \
            mv -f /data/time/timekeep.tmp /data/time/timekeep 2>/dev/null || \
            rm -f /data/time/timekeep.tmp 2>/dev/null || true
        logger -t sm7125-time "Restored clock from best offset ($TARGET_S)"
    fi
}

store_offsets() {
    YEAR=$(date +%Y 2>/dev/null || echo 1970)
    [ "$YEAR" -ge 2024 ] || return 0
    [ -r /sys/class/rtc/rtc0/since_epoch ] || return 0
    RTC_S=$(cat /sys/class/rtc/rtc0/since_epoch 2>/dev/null || echo 0)
    NOW_S=$(date +%s 2>/dev/null || echo 0)
    case "$RTC_S:$NOW_S" in
        :*|*:*[!0-9]*|*[!0-9]*:*|*:|0:*|*:0) return 0 ;;
    esac
    OFF_S=$((NOW_S - RTC_S))
    [ "$OFF_S" -gt 1000000000 ] || return 0

    NTP_SYNC=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo "")

    mkdir -p /data/time 2>/dev/null || true
    if [ "$NTP_SYNC" = "yes" ] || [ ! -s /data/time/timekeep ]; then
        printf '%s' "$OFF_S" > /data/time/timekeep.tmp 2>/dev/null && \
            chmod 0644 /data/time/timekeep.tmp 2>/dev/null && \
            mv -f /data/time/timekeep.tmp /data/time/timekeep 2>/dev/null || \
            rm -f /data/time/timekeep.tmp 2>/dev/null || true
    fi

    # Only persist ats_1/ats_2 to Qualcomm persist when NTP-synced (or strictly advancing)
    # so an offline boot with a stale build/fallback date (e.g. 2026-10-15) never clobbers
    # the real date used by TWRP/OrangeFox recovery.
    if [ -d /mnt/vendor/persist/time ]; then
        python3 - "$OFF_S" "$NTP_SYNC" <<'PY' 2>/dev/null || true
import os, struct, sys
off_ms = int(sys.argv[1]) * 1000
ntp_sync = sys.argv[2] == 'yes'
data = struct.pack('<Q', off_ms)
for name in ('ats_1', 'ats_2'):
    path = f'/mnt/vendor/persist/time/{name}'
    try:
        if os.path.exists(path):
            with open(path, 'rb') as rf:
                old = struct.unpack('<Q', rf.read(8))[0]
            if not ntp_sync and off_ms <= old:
                continue
            if abs(old - off_ms) < 2000:
                continue
    except Exception:
        pass
    tmp = path + '.tmp'
    try:
        with open(tmp, 'wb') as f:
            f.write(data)
        os.chmod(tmp, 0o600)
        try:
            os.chown(tmp, 1000, 1000)
        except Exception:
            pass
        os.replace(tmp, path)
    except Exception:
        if os.path.exists(tmp):
            os.unlink(tmp)
PY
    fi
}

case "$MODE" in
    restore)
        restore_if_epoch
        ;;
    store)
        sync_timezone
        store_offsets
        ;;
    *)
        sync_timezone
        restore_if_epoch
        store_offsets
        ;;
esac
