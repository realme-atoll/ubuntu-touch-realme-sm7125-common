#!/bin/sh
# Reload local AppArmor profiles for media services and restart PulseAudio.

for prof in usr.lib.mediascanner-2.0.mediascanner-extractor usr.bin.media-hub-server; do
    if [ -s "/etc/apparmor.d/local/$prof" ] && [ -x /usr/sbin/apparmor_parser ]; then
        /usr/sbin/apparmor_parser -r "/etc/apparmor.d/$prof" 2>/dev/null || true
    fi
done

if [ -d /run/user/32011 ]; then
    su -s /bin/sh phablet -c 'XDG_RUNTIME_DIR=/run/user/32011 systemctl --user restart pulseaudio' 2>/dev/null || true
fi
