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
        if curl -fL --retry 2 --connect-timeout 20 -z "$dest" -o "$tmp" "$url"; then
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
    if [[ "${UT_OFFLINE:-0}" == "1" ]]; then
        echo "ERROR: No cached ${label} at $dest (UT_OFFLINE=1)." >&2
        return 1
    fi
    echo ">>> Downloading ${label}: $url"
    rm -f "$tmp"
    if ! curl -fL --retry 2 --connect-timeout 20 -o "$tmp" "$url" || [[ ! -s "$tmp" ]]; then
        rm -f "$tmp"
        echo "ERROR: Failed to download ${label}." >&2
        return 1
    fi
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

# Only run in disposable ARM64 Ubuntu, never in the target filesystem.
compile_udfps() {
    set -euo pipefail
    local src="$1" out="$2" work jobs lib deb
    work="$(mktemp -d)"
    cd "$work"
    chmod 0755 .
    export DEBIAN_FRONTEND=noninteractive
    jobs="${UT_BUILD_JOBS:-4}"
    mkdir -p lists/partial
    cat > ubuntu.sources <<'EOF'
Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports/
Suites: noble noble-updates noble-security
Components: main universe
Architectures: arm64
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
    build_apt() {
        apt-get -o Dir::Etc::sourcelist="$work/ubuntu.sources" \
            -o Dir::Etc::sourceparts=- -o Dir::State::lists="$work/lists" \
            -o Acquire::Retries=3 -o Acquire::Languages=none "$@"
    }
    build_apt update -qq --error-on=any
    build_apt install -y -qq --no-install-recommends ca-certificates git g++ make \
        binutils cmake cmake-extras ninja-build pkgconf systemd-dev libgmock-dev \
        libqt5quick5-gles libqt5quickparticles5-gles qtbase5-gles-dev qtdeclarative5-dev \
        qt5-qmake libapparmor-dev libdbus-1-dev libproperties-cpp-dev libelf-dev \
        libboost-filesystem-dev libboost-program-options-dev libboost-system-dev \
        libboost-iostreams1.83.0 libglib2.0-dev libsqlite3-dev libyaml-cpp0.8 nlohmann-json3-dev >/dev/null

    # Only take headers and pkg-config metadata from Ubuntu. Link to the
    # versions in this rootfs without downgrading its UBports packages.
    install -d -o _apt headers
    (cd headers && build_apt download -qq libdbus-cpp-dev libprocess-cpp-dev libdeviceinfo-dev)
    for deb in headers/*.deb; do dpkg-deb -x "$deb" sdk; done
    cp -r "$src/libs" libs
    for lib in libs/*.so.*; do ln -s "${lib##*/}" "${lib%.*}"; done
    export LIBRARY_PATH="$work/libs"
    export LD_LIBRARY_PATH="$work/libs"
    export PKG_CONFIG_PATH="$work/sdk/usr/lib/aarch64-linux-gnu/pkgconfig"
    export CPLUS_INCLUDE_PATH="$work/sdk/usr/include"

    fetch_source() {
        local name="$1" repo="$2" revision="$3"
        git init -q "$name"
        git -C "$name" fetch -q --depth=1 "$repo" "$revision"
        git -C "$name" checkout -q --detach "$revision"
    }
    local core=https://gitlab.com/ubports/development/core
    fetch_source repowerd "$core/repowerd.git" df420125a246d7522f05c67639d9d0ffedf0896d
    fetch_source biometryd "$core/biometryd.git" 1445ea904b192fbdd9f2aa20c8ee1eeb61f2ad1d
    git -C repowerd apply "$src/repowerd-sm7125.patch"
    git -C biometryd apply "$src/biometryd-sm7125.patch"

    # The Ubuntu archive lacks these three sets of Halium headers.
    fetch_source gbinder https://github.com/mer-hybris/libgbinder.git e906afcffbfa51b7fbefe042a13b933d9e8dfdd9
    fetch_source glibutil https://github.com/sailfishos/libglibutil.git cccc4aa8f1745096f6feb66da7883b35055d9423
    fetch_source hybris https://github.com/libhybris/libhybris.git 7079712a42ea2754adf747e70c6cc75764c8596e
    cat > "$PKG_CONFIG_PATH/libgbinder.pc" <<EOF
Name: libgbinder
Description: GBinder headers for the Ubuntu Touch rootfs
Version: 1.1.52
Libs: -lgbinder
Cflags: -I$work/gbinder/include -I$work/glibutil/include
EOF
    cat > "$PKG_CONFIG_PATH/libandroid-properties.pc" <<EOF
Name: libandroid-properties
Description: libhybris Android property headers
Version: 0.1.0
Libs: -landroid-properties
Cflags: -I$work/hybris/hybris/include
EOF

    local -a options=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr
        -DCMAKE_SKIP_RPATH=ON -DHybris="$work/libs/libhybris-common.so")
    cmake -S repowerd -B power-build "${options[@]}" -DREPOWERD_BUILD_TESTS=OFF \
        -DREPOWERD_ENABLE_HYBRIS=ON -DREPOWERD_ENABLE_BINDER=ON
    cmake --build power-build --target repowerd --parallel "$jobs"
    cmake -S biometryd -B bio-build "${options[@]}" -DWITH_HYBRIS=ON -DENABLE_WERROR=OFF
    cmake --build bio-build --target biometry --parallel "$jobs"
    qmake "$src/sm7125udfps.pro"
    make -j"$jobs"

    mkdir -p "$out"
    for lib in power-build/bin/repowerd bio-build/src/biometry/libbiometry.so.2.0.0 libsm7125udfps.so; do
        readelf -h "$lib" | grep -q 'Machine:.*AArch64'
        ldd -r "./$lib" > dependencies.txt 2>&1
        if grep -E 'not found|undefined symbol' dependencies.txt; then
            echo "ERROR: unresolved dependencies in $lib" >&2
            exit 1
        fi
        install -s -m 0755 "$lib" "$out/"
    done
}

build_udfps_in_overlay() {
    local mnt="$1" work="$2" scratch=/tmp/sm7125-udfps
    local host_arch qemu_bin=""
    host_arch="$(uname -m)"
    if [[ "$host_arch" != "aarch64" && "$host_arch" != "arm64" ]]; then
        qemu_bin="$(command -v qemu-aarch64-static || true)"
        if [[ -z "$qemu_bin" ]]; then
            echo "ERROR: Building the UDFPS components requires either Docker or qemu-aarch64-static on ${host_arch}." >&2
            exit 1
        fi
    fi
    # Compile inside a disposable overlayfs on top of $mnt so apt-get never modifies
    # or strips packages (e.g. libqt5gui5-gles / libqt5quick5-gles) from ubuntu-raw.img.
    _OV_ROOT="$(mktemp -d "${OUT_STAGE}/.udfps-ov.XXXXXX")"
    local ov_upper="$_OV_ROOT/upper" ov_work="$_OV_ROOT/work"
    _OV_MERGED="$_OV_ROOT/merged"
    mkdir -p "$ov_upper" "$ov_work" "$_OV_MERGED"
    if ! sudo mount -t overlay overlay -o "lowerdir=$mnt,upperdir=$ov_upper,workdir=$ov_work" "$_OV_MERGED"; then
        echo "ERROR: Failed to mount scratch overlayfs for the UDFPS components build; install Docker or enable overlayfs." >&2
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
    sudo mkdir -p "$_OV_MERGED$scratch"
    sudo cp -r "$work/src" "$_OV_MERGED$scratch/"
    sudo chroot "$_OV_MERGED" env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
        bash -c 'source "$1/src/helpers.sh"; compile_udfps "$1/src" "$1/out"' _ "$scratch"
    sudo install -o "$(id -u)" -g "$(id -g)" -m 0755 "$_OV_MERGED$scratch/out/"* "$work/out/"
}

# Stage only source inputs and the selected rootfs ABI. No build tools or
# development packages are installed in the image shipped to the phone.
build_udfps() (
    local mnt="$1" dest="$2" qml_src="$SCRIPT_DIR/device-overlays/udfps/qml-plugin"
    local libdir=usr/lib/aarch64-linux-gnu qml_dst work lib stamp cache_dir
    local -a products=(libsm7125udfps.so repowerd libbiometry.so.2.0.0)
    qml_dst="$dest/$libdir/qt5/qml/Sm7125/Udfps"
    work="$(mktemp -d "$CACHE_DIR/.udfps.XXXXXXXX")"
    trap '_cleanup_ov_mounts && rm -rf -- "$work"' EXIT
    mkdir -p "$work/src/libs" "$work/out"
    cp "$SCRIPT_DIR/scripts/helpers.sh" "$SCRIPT_DIR/patches/ubuntu-touch/"*.patch \
        "$qml_src"/{sm7125udfps.pro,sm7125udfps_plugin.cpp,qmldir} "$work/src/"
    for lib in libhybris-common.so.1 libandroid-properties.so.1 libgbinder.so.1 \
               libglibutil.so.1 libdeviceinfo.so.0 libdbus-cpp.so.5 libprocess-cpp.so.3; do
        require_file "$mnt/$libdir/$lib" "Missing Ubuntu Touch arm64 runtime dependency."
        cp -L "$mnt/$libdir/$lib" "$work/src/libs/"
    done
    stamp="$(cd "$work/src" && sha256sum *.sh *.patch *.pro *.cpp qmldir libs/* | sha256sum)"
    cache_dir="$CACHE_DIR/udfps-$UT_RELEASE-${stamp:0:20}"
    if [[ -s "$cache_dir/SHA256SUMS" ]] && (cd "$cache_dir" && sha256sum --check --status SHA256SUMS); then
        echo ">>> Using cached ARM64 UDFPS components"
    else
        if [[ "${UT_OFFLINE:-0}" == 1 ]]; then
            echo "ERROR: Missing or invalid ARM64 UDFPS cache at $cache_dir (UT_OFFLINE=1)." >&2
            exit 1
        fi
        echo ">>> Building repowerd, libbiometry and Sm7125.Udfps for Ubuntu Touch $UT_RELEASE"
        if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
            docker run --rm --platform linux/arm64 \
                -v "$work/src:/src:ro" -v "$work/out:/out" \
                "ubuntu:${UT_RELEASE%%-*}" bash -c 'source /src/helpers.sh; compile_udfps /src /out'
        else
            build_udfps_in_overlay "$mnt" "$work"
        fi
        (cd "$work/out" && sha256sum "${products[@]}" > SHA256SUMS)
        mkdir -p "$cache_dir"
        mv -f "$work/out/"* "$cache_dir/"
    fi

    sudo install -D -m 0755 "$cache_dir/repowerd" "$dest/usr/sbin/repowerd"
    sudo install -D -m 0755 "$cache_dir/libbiometry.so.2.0.0" "$dest/$libdir/libbiometry.so.2.0.0"
    sudo install -D -m 0755 "$cache_dir/libsm7125udfps.so" "$qml_dst/libsm7125udfps.so"
    sudo install -m 0644 "$qml_src/qmldir" "$qml_dst/qmldir"
)
