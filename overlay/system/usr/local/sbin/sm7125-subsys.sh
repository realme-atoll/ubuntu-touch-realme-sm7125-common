#!/bin/sh
# SM7125 Ubuntu Touch boot orchestrator; delegates each domain to /usr/local/lib/sm7125/.

LIB=/usr/local/lib/sm7125

ensure_main_route() {
    ip rule show 2>/dev/null | grep -q "lookup main" || ip rule add from all lookup main pref 31000 2>/dev/null || true
    ip -6 rule show 2>/dev/null | grep -q "lookup main" || ip -6 rule add from all lookup main pref 31000 2>/dev/null || true
}

ensure_main_route
mkdir -p /var/lib/udisks2 /var/cache/lomiri-download-manager 2>/dev/null || true

sh "$LIB/display-init.sh"
sh "$LIB/camera-hal-init.sh" &
sh "$LIB/modem-wlan-init.sh" subsys

# Hold /dev/subsys_modem open BEFORE waiting for WLAN FW so modem + WLAN PD boot.
if [ -e /dev/subsys_modem ]; then
    exec 3</dev/subsys_modem
fi

sh "$LIB/modem-wlan-init.sh" wlan
ensure_main_route
sh "$LIB/audio-apparmor-init.sh"

/usr/local/sbin/sm7125-time-sync.sh sync 2>/dev/null || true
(sleep 30; /usr/local/sbin/sm7125-time-sync.sh sync 2>/dev/null || true) &

exec sleep infinity
