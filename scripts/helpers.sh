# Shared shell helpers for ubuntu-touch-realme-sm7125-common/build.sh.
# Sourced by build.sh after SCRIPT_DIR, TREE_ROOT, OUT_STAGE, CACHE_DIR,
# UT_RELEASE, ROOTFS_URL, and OTA_CHANNEL are initialized.

_OV_ROOT=""
_OV_MERGED=""
_ROOTFS_MNT=""

require_file() {
    [[ -f "$1" && -s "$1" ]] || {
        echo "ERROR: $1 is missing or empty. $2" >&2
        exit 1
    }
}

# Android builds from BoardConfig. Check the result against the UBports fragments.
verify_kernel_config() {
    local built="$1" fragment setting
    local -a configs
    read -r -a configs <<< "$deviceinfo_kernel_defconfig"
    require_file "$built" "Check the Halium kernel build."
    for fragment in "${configs[@]:1}"; do
        fragment="$TREE_ROOT/kernel/realme/sm7125/arch/arm64/configs/$fragment"
        require_file "$fragment" "Sync the Halium 11 kernel source."
        while IFS= read -r setting || [[ -n "$setting" ]]; do
            [[ "$setting" == CONFIG_*=* || "$setting" == "# CONFIG_"*" is not set" ]] || continue
            grep -Fxq -- "$setting" "$built" || {
                echo "ERROR: $built does not satisfy $setting from $fragment" >&2
                return 1
            }
        done < "$fragment"
    done
}

format_ext4() {
    local image="$1" label="$2" mkfs_bin info
    mkfs_bin="$(command -v mkfs.ext4 || command -v mke2fs)" || {
        echo "ERROR: Install e2fsprogs to create $image." >&2
        exit 1
    }
    "$mkfs_bin" -F -q -t ext4 -b 4096 -L "$label" "$image"
    # Both the rootfs and recovery placeholders target the atoll 4.14 kernel.
    # Older e2fsprogs do not recognize -O ^orphan_file at format time.
    info="$(LC_ALL=C dumpe2fs -h "$image" 2>/dev/null)"
    if [[ "$info" == *orphan_file* ]]; then
        tune2fs -O '^orphan_file' "$image" >/dev/null
    fi
}

resolve_latest_ut_release() {
    if [[ "${UT_OFFLINE:-0}" == "1" || -n "${UT_ROOTFS_URL:-}" ]]; then
        [[ -n "${UT_ROOTFS_URL:-}" ]] && ROOTFS_URL="$UT_ROOTFS_URL"
        return 0
    fi
    local series="${UT_RELEASE%%-*}"
    local resolved=""
    resolved="$(python3 -B "$SCRIPT_DIR/scripts/resolve_release.py" "$series" 2>/dev/null || true)"
    if [[ "$resolved" == *"|"* ]]; then
        local new_rel="${resolved%%|*}"
        local new_url="${resolved#*|}"
        if [[ "$new_rel" != "$UT_RELEASE" ]]; then
            echo ">>> Upgrading Ubuntu Touch branch: ${UT_RELEASE} -> ${new_rel}"
            OTA_CHANNEL="${new_rel}/${OTA_CHANNEL#*/}"
            rm -f "$CACHE_DIR/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"
        else
            echo ">>> Latest Ubuntu Touch ${series} branch: ${new_rel}"
        fi
        UT_RELEASE="$new_rel"
        ROOTFS_URL="$new_url"
    else
        echo "WARNING: Could not query latest Ubuntu Touch branch on ci.ubports.com; keeping ${UT_RELEASE}." >&2
    fi
}

download_cached() {
    local url="$1" dest="$2" label="$3"
    local tmp="${dest}.part"
    if [[ -s "$dest" ]]; then
        if [[ "${UT_OFFLINE:-0}" == "1" ]]; then
            echo ">>> Using cached ${label} (UT_OFFLINE=1): $dest"
            return 0
        fi
        echo ">>> Checking for newer ${label}..."
        rm -f "$tmp"
        if curl -fL -z "$dest" -o "$tmp" "$url"; then
            if [[ -s "$tmp" ]]; then
                mv -f "$tmp" "$dest"
                echo ">>> Updated ${label}: $dest"
            else
                rm -f "$tmp"
                echo ">>> Cached ${label} is already up to date: $dest"
            fi
        else
            rm -f "$tmp"
            echo "WARNING: Failed to check/refresh ${label}; keeping cached $dest" >&2
        fi
        return 0
    fi
    echo ">>> Downloading ${label}: $url"
    rm -f "$tmp"
    curl -fL -o "$tmp" "$url"
    mv -f "$tmp" "$dest"
}

apply_patches() {
    if [[ -f "$TREE_ROOT/hybris-patches/apply-patches.sh" ]]; then
        if git -C "$TREE_ROOT/bionic" log -n 30 --format=%s 2>/dev/null | grep -qF "(hybris) Add support for get and list of properties."; then
            echo ">>> Halium hybris-patches already applied; skipping"
        else
            echo ">>> Applying Halium hybris-patches"
            bash "$TREE_ROOT/hybris-patches/apply-patches.sh" --mb
        fi
    fi
    echo ">>> Applying SM7125 Halium 11.0 patches"
    bash "$SCRIPT_DIR/patches/apply-patches.sh" "$TREE_ROOT"
}

_cleanup_ov_mounts() {
    local busy=0 sub
    if [[ -n "$_OV_MERGED" ]]; then
        for sub in dev/pts dev sys proc; do
            if mountpoint -q "$_OV_MERGED/$sub" 2>/dev/null; then
                sudo umount "$_OV_MERGED/$sub" || busy=1
            fi
        done
        if mountpoint -q "$_OV_MERGED" 2>/dev/null; then
            sudo umount "$_OV_MERGED" || busy=1
        fi
    fi
    if [[ -n "$_OV_ROOT" ]]; then
        if (( busy )) || { [[ -n "$_OV_MERGED" ]] && awk -v p="$_OV_MERGED" '$2 == p || index($2, p "/") == 1 { found = 1 } END { exit !found }' /proc/mounts; }; then
            echo "WARNING: Leaving $_OV_ROOT in place because mounts under $_OV_MERGED are still active." >&2
            return 1
        fi
        sudo rm -rf "$_OV_ROOT" || return 1
    fi
    _OV_MERGED=""
    _OV_ROOT=""
    return 0
}

cleanup_rootfs_mounts() {
    _cleanup_ov_mounts || return 1
    if [[ -n "$_ROOTFS_MNT" ]]; then
        if ! sudo umount "$_ROOTFS_MNT"; then
            echo "ERROR: Cannot unmount $_ROOTFS_MNT. Refusing to process a mounted image." >&2
            return 1
        fi
        rmdir "$_ROOTFS_MNT" 2>/dev/null || true
        _ROOTFS_MNT=""
    fi
}

build_qml_plugin() {
    local mnt="$1" qml_src="$2" qml_dst="$3"
    local ubuntu_ver="${UT_RELEASE%%-*}"
    [[ -n "$ubuntu_ver" ]] || ubuntu_ver="24.04"
    local stamp cache_dir out_so
    stamp="$(sha256sum "$qml_src/sm7125udfps.pro" "$qml_src/sm7125udfps_plugin.cpp" | sha256sum | awk '{print $1}')"
    cache_dir="$CACHE_DIR/qml-plugin-${ubuntu_ver}-${stamp:0:12}"
    out_so="$cache_dir/libsm7125udfps.so"

    if [[ ! -s "$out_so" ]]; then
        echo ">>> Building Sm7125.Udfps QML plugin from source (Ubuntu ${ubuntu_ver} arm64)..."
        mkdir -p "$cache_dir"
        if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
            docker run --rm --platform linux/arm64 \
                -v "$qml_src:/src:ro" \
                -v "$cache_dir:/out" \
                "ubuntu:${ubuntu_ver}" sh -euc '
                    export DEBIAN_FRONTEND=noninteractive
                    apt-get update -qq
                    apt-get install -y -qq --no-install-recommends g++ make libqt5quick5-gles libqt5quickparticles5-gles qtbase5-gles-dev qtdeclarative5-dev qt5-qmake >/dev/null
                    mkdir -p /tmp/b && cp /src/sm7125udfps.pro /src/sm7125udfps_plugin.cpp /tmp/b/
                    cd /tmp/b && qmake sm7125udfps.pro && make -j"$(nproc)"
                    cp -f /tmp/b/libsm7125udfps.so /out/libsm7125udfps.so
                '
        else
            local host_arch qemu_bin=""
            host_arch="$(uname -m)"
            if [[ "$host_arch" != "aarch64" && "$host_arch" != "arm64" ]]; then
                qemu_bin="$(command -v qemu-aarch64-static || true)"
                if [[ -z "$qemu_bin" ]]; then
                    echo "ERROR: Building Sm7125.Udfps requires either Docker or qemu-aarch64-static on ${host_arch}." >&2
                    exit 1
                fi
            fi
            # Compile inside a disposable overlayfs on top of $mnt so apt-get never modifies
            # or strips packages (e.g. libqt5gui5-gles / libqt5quick5-gles) from ubuntu-raw.img.
            _OV_ROOT="$(mktemp -d "${OUT_STAGE}/.qml-ov.XXXXXX")"
            local ov_upper="$_OV_ROOT/upper" ov_work="$_OV_ROOT/work"
            _OV_MERGED="$_OV_ROOT/merged"
            mkdir -p "$ov_upper" "$ov_work" "$_OV_MERGED"
            if ! sudo mount -t overlay overlay -o "lowerdir=$mnt,upperdir=$ov_upper,workdir=$ov_work" "$_OV_MERGED"; then
                echo "ERROR: Failed to mount scratch overlayfs for Sm7125.Udfps build; install Docker or enable overlayfs." >&2
                exit 1
            fi
            sudo mkdir -p "$_OV_MERGED/proc" "$_OV_MERGED/sys" "$_OV_MERGED/dev" "$_OV_MERGED/dev/pts"
            sudo mount --bind /proc "$_OV_MERGED/proc"
            sudo mount --bind /sys "$_OV_MERGED/sys"
            sudo mount --bind /dev "$_OV_MERGED/dev"
            sudo mount --bind /dev/pts "$_OV_MERGED/dev/pts"
            if [[ -n "$qemu_bin" ]]; then
                sudo cp -f "$qemu_bin" "$_OV_MERGED/usr/bin/qemu-aarch64-static"
            fi
            sudo rm -f "$_OV_MERGED/etc/resolv.conf"
            sudo cp -f /etc/resolv.conf "$_OV_MERGED/etc/resolv.conf"
            sudo mkdir -p "$_OV_MERGED/tmp/sm7125udfps-build"
            sudo cp -f "$qml_src/sm7125udfps.pro" "$qml_src/sm7125udfps_plugin.cpp" "$_OV_MERGED/tmp/sm7125udfps-build/"
            sudo chroot "$_OV_MERGED" env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive sh -euc '
                apt-get update -qq
                apt-get install -y -qq --no-install-recommends g++ make libqt5quick5-gles libqt5quickparticles5-gles qtbase5-gles-dev qtdeclarative5-dev qt5-qmake >/dev/null
                cd /tmp/sm7125udfps-build && qmake sm7125udfps.pro && make -j"$(nproc)"
            '
            sudo cp -f "$_OV_MERGED/tmp/sm7125udfps-build/libsm7125udfps.so" "$out_so"
            sudo chown "$(id -u):$(id -g)" "$out_so"
            _cleanup_ov_mounts || {
                echo "ERROR: Failed to cleanly unmount scratch overlayfs $_OV_MERGED" >&2
                exit 1
            }
        fi
    fi

    echo ">>> Installing Sm7125.Udfps QML plugin -> ${qml_dst#"$mnt"}"
    require_file "$out_so" "Failed to build Sm7125.Udfps."
    sudo mkdir -p "$qml_dst"
    sudo install -m 0755 "$out_so" "$qml_dst/libsm7125udfps.so"
    sudo install -m 0644 "$qml_src/qmldir" "$qml_dst/qmldir"
}
