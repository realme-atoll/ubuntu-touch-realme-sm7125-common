#!/bin/sh
# Wrap trust-stored-skeleton for CameraService so that if minimediaservice
# restarts and replaces /dev/socket/camera_service/camera_service_to_trust,
# the daemon restarts cleanly instead of spinning at 100%+ CPU on the old fd.

service_socket=/dev/socket/camera_service/camera_service_to_trust
timeout=800
while [ ! -e "$service_socket" ]; do
    /usr/bin/sleep 0.1
    timeout=$((timeout - 1))
    [ "$timeout" -le 0 ] && exit 0
done

sleep 1
initial_inode="$(stat -c %i "$service_socket" 2>/dev/null || true)"
[ -n "$initial_inode" ] || exit 1

if [ -e "/run/user/$(id -u)/mir_socket_trusted" ]; then
    set -- --local-agent MirAgent --trusted-mir-socket="/run/user/$(id -u)/mir_socket_trusted"
else
    set -- --local-agent WaylandAgent
fi

trust-stored-skeleton \
    --remote-agent UnixDomainSocketRemoteAgent --endpoint="$service_socket" \
    "$@" \
    --for-service CameraService \
    --with-text-domain CameraService \
    --store-bus session \
    --disable-whitelisting=yes &
child=$!
sleep_pid=""

cleanup() {
    [ -n "$sleep_pid" ] && kill "$sleep_pid" 2>/dev/null || true
    kill -TERM "$child" 2>/dev/null || true
    wait "$child" 2>/dev/null || true
    exit 0
}
trap cleanup TERM INT

while kill -0 "$child" 2>/dev/null; do
    sleep 2 &
    sleep_pid=$!
    wait "$sleep_pid" 2>/dev/null || true
    sleep_pid=""
    cur_inode="$(stat -c %i "$service_socket" 2>/dev/null || true)"
    if [ "$cur_inode" != "$initial_inode" ]; then
        logger -t sm7125-camera "Camera trust socket replaced ($initial_inode -> ${cur_inode:-missing}); restarting trust-stored-skeleton"
        kill -TERM "$child" 2>/dev/null || true
        wait "$child" 2>/dev/null || true
        exit 1
    fi
done

wait "$child"
