#!/usr/bin/env bash
# Standalone Ubuntu Touch 24.04 (Halium 11.0) builder for Realme SM7125 (RMX2061, RMX2170, RMX3081).
# Follows the official Halium 11.0 / UBports deviceinfo + overlaystore build flow
# with full parity to the build-farm packager and zero external script dependencies.
#
# Usage (from the Halium 11.0 source root):
#   ./ubuntu-touch-realme-sm7125-common/build.sh [-d <codename>] [--hal-only | --boot-only | --rootfs-only | --package-only]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TARGET_CODENAME="RMX2170"
export BUILD_VARIANT="${BUILD_VARIANT:-userdebug}"
MODE="all"

while [[ $# -gt 0 ]]; do
    case "$1" in
        -d|--device)
            TARGET_CODENAME="$2"
            shift 2
            ;;
        --variant)
            export BUILD_VARIANT="$2"
            shift 2
            ;;
        --hal-only) MODE="hal"; shift ;;
        --boot-only) MODE="boot"; shift ;;
        --rootfs-only) MODE="rootfs"; shift ;;
        --package-only) MODE="package"; shift ;;
        all|--all) MODE="all"; shift ;;
        *)
            echo "Usage: $0 [-d <codename>] [--variant <user|userdebug|eng>] [--hal-only | --boot-only | --rootfs-only | --package-only]" >&2
            exit 1
            ;;
    esac
done

DEVICEINFO="$SCRIPT_DIR/deviceinfo-${TARGET_CODENAME}"
if [[ ! -f "$DEVICEINFO" ]]; then
    echo "ERROR: $DEVICEINFO not found." >&2
    exit 1
fi
OUT_STAGE="$TREE_ROOT/out/ubuntu-touch-${TARGET_CODENAME}"
CACHE_DIR="$TREE_ROOT/.ut-cache"
DEFAULT_ROOTFS_URL="https://ci.ubports.com/job/ubuntu-touch-rootfs/job/ubports%252F24.04-2.x/lastSuccessfulBuild/artifact/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"
DEFAULT_OTA_CHANNEL="24.04-2.x/arm64/android9plus/daily"

# shellcheck disable=SC1090
source "$DEVICEINFO"

DEVICE_DIR="$TREE_ROOT/device/realme/${deviceinfo_codename}"

ROOTFS_URL="${deviceinfo_rootfs_url:-$DEFAULT_ROOTFS_URL}"
OTA_CHANNEL="${deviceinfo_ota_channel:-$DEFAULT_OTA_CHANNEL}"
UT_RELEASE="${deviceinfo_ubuntu_touch_release:-24.04-2.x}"
KERNEL_IMAGE_NAME="${deviceinfo_kernel_image_name:-Image.gz}"

mkdir -p "$OUT_STAGE" "$CACHE_DIR"
cd "$TREE_ROOT"

resolve_latest_ut_release() {
    if [[ "${UT_OFFLINE:-0}" == "1" || -n "${UT_ROOTFS_URL:-}" ]]; then
        [[ -n "${UT_ROOTFS_URL:-}" ]] && ROOTFS_URL="$UT_ROOTFS_URL"
        return 0
    fi
    local series="${UT_RELEASE%%-*}"
    local resolved=""
    resolved="$(python3 - "$series" "$UT_RELEASE" <<'PY' 2>/dev/null || true
import json, re, sys, urllib.parse, urllib.request

series, current = sys.argv[1], sys.argv[2]
url = "https://ci.ubports.com/job/ubuntu-touch-rootfs/api/json?tree=jobs[name,color]"
with urllib.request.urlopen(url, timeout=15) as resp:
    data = json.load(resp)

def ver_key(rel):
    m = re.fullmatch(r"(\d+)\.(\d+)-(\d+)\.x", rel)
    return tuple(int(x) for x in m.groups()) if m else ()

best = None
for job in data.get("jobs", []):
    color = str(job.get("color") or "")
    if not color.startswith("blue"):
        continue
    raw_name = str(job.get("name") or "")
    decoded = urllib.parse.unquote(raw_name)
    m = re.fullmatch(r"ubports/(\d+\.\d+-\d+\.x)", decoded)
    if not m:
        continue
    rel = m.group(1)
    if series and not rel.startswith(series + "-"):
        continue
    key = ver_key(rel)
    if not key:
        continue
    if best is None or key > best[0]:
        best = (key, rel, urllib.parse.quote(urllib.parse.quote(decoded, safe=""), safe=""))

if best:
    _, rel, enc = best
    artifact = f"https://ci.ubports.com/job/ubuntu-touch-rootfs/job/{enc}/lastSuccessfulBuild/artifact/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"
    req = urllib.request.Request(artifact, method="HEAD")
    with urllib.request.urlopen(req, timeout=15) as head:
        if 200 <= head.status < 400:
            print(f"{rel}|{artifact}")
PY
)"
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

build_hal() {
    local hal_marker="$TREE_ROOT/out/.hal_done_ubuntu_${deviceinfo_codename}"
    rm -f "$hal_marker"
    apply_patches
    set +u
    # shellcheck disable=SC1091
    source build/envsetup.sh
    lunch "halium_${deviceinfo_codename}-${BUILD_VARIANT}"
    export ALLOW_MISSING_DEPENDENCIES=true
    export LC_ALL="C.UTF-8"
    # Skip vendor/lineage bootanimation.tar extraction (toybox 0.8.3 tar segfaults on glibc 2.35)
    export TARGET_BOOTANIMATION="$SCRIPT_DIR/bootanimation/bootanimation.zip"
    m -j"$(nproc)" bootimage dtboimage systemimage vendorimage odmimage
    set -u
    cp -f "out/target/product/${deviceinfo_codename}/vendor.img" "$OUT_STAGE/vendor.img"
    cp -f "out/target/product/${deviceinfo_codename}/odm.img" "$OUT_STAGE/odm.img"
    cp -f "out/target/product/${deviceinfo_codename}/system.img" "$OUT_STAGE/android-system.img"
    mkdir -p "$TREE_ROOT/out"
    printf 'os_type=ubuntu\ndevice=%s\nvariant=%s\n' "$deviceinfo_codename" "$BUILD_VARIANT" > "$hal_marker"
}

build_halium_boot() {
    local prod_out="$TREE_ROOT/out/target/product/${deviceinfo_codename}"
    local initrd_name="halium-boot-ramdisk.img"
    if [[ "$deviceinfo_prebuilt_boot_ramdisk_source" == *"dynparts-lvm"* ]]; then
        initrd_name="halium-boot-ramdisk-lvm.img"
    fi
    local initrd="$CACHE_DIR/$initrd_name"
    local ramdisk_for_boot="$initrd"
    local ramdisk_overlay="$SCRIPT_DIR/ramdisk-overlay"
    local kernel_img="$prod_out/obj/KERNEL_OBJ/arch/arm64/boot/${KERNEL_IMAGE_NAME}"
    local dtb_img="$prod_out/dtb.img"
    local mkbootimg_bin="$TREE_ROOT/out/host/linux-x86/bin/mkbootimg"

    if [[ ! -f "$kernel_img" && -f "$prod_out/kernel" ]]; then
        kernel_img="$prod_out/kernel"
    fi

    download_cached "$deviceinfo_prebuilt_boot_ramdisk_source" "$initrd" "Halium dynparts initrd"

    if [[ -d "$ramdisk_overlay" ]]; then
        echo ">>> Appending ramdisk-overlay to initrd (official cpio append)"
        ramdisk_for_boot="$OUT_STAGE/halium-boot-ramdisk-merged.img"
        cp -f "$initrd" "$ramdisk_for_boot"
        (cd "$ramdisk_overlay" && find . | cpio -o -H newc | gzip -9 >> "$ramdisk_for_boot")
    fi

    if [[ ! -f "$kernel_img" ]]; then
        echo "ERROR: $kernel_img not found; run with --hal-only first." >&2
        exit 1
    fi
    if [[ ! -x "$mkbootimg_bin" ]]; then
        mkbootimg_bin="$(command -v mkbootimg)"
    fi

    local dtb_args=()
    if [[ -f "$dtb_img" ]]; then
        dtb_args=(--dtb "$dtb_img")
    fi

    local os_ver="${deviceinfo_bootimg_os_version:-11}"
    if [[ "$os_ver" =~ ^[0-9]+$ ]]; then
        os_ver="${os_ver}.0.0"
    fi

    echo ">>> Packing halium-boot.img"
    "$mkbootimg_bin" \
        --kernel "$kernel_img" \
        --ramdisk "$ramdisk_for_boot" \
        "${dtb_args[@]}" \
        --header_version "$deviceinfo_bootimg_header_version" \
        --pagesize "$deviceinfo_flash_pagesize" \
        --base "$deviceinfo_flash_offset_base" \
        --kernel_offset "$deviceinfo_flash_offset_kernel" \
        --ramdisk_offset "$deviceinfo_flash_offset_ramdisk" \
        --tags_offset "$deviceinfo_flash_offset_tags" \
        --dtb_offset "$deviceinfo_flash_offset_dtb" \
        --os_version "$os_ver" \
        --os_patch_level "$deviceinfo_bootimg_os_patch_level" \
        --board "$deviceinfo_bootimg_board" \
        --cmdline "$deviceinfo_kernel_cmdline" \
        -o "$OUT_STAGE/halium-boot.img"

    local size
    size="$(stat -c%s "$OUT_STAGE/halium-boot.img")"
    if (( size > deviceinfo_bootimg_partition_size )); then
        echo "ERROR: halium-boot.img ($size) exceeds partition size ($deviceinfo_bootimg_partition_size)" >&2
        exit 1
    fi
}

_OV_ROOT=""
_OV_MERGED=""
_ROOTFS_MNT=""

cleanup_rootfs_mounts() {
    if [[ -n "$_OV_MERGED" ]] && mountpoint -q "$_OV_MERGED" 2>/dev/null; then
        sudo umount "$_OV_MERGED" || true
    fi
    if [[ -n "$_OV_ROOT" ]]; then
        sudo rm -rf "$_OV_ROOT" || true
    fi
    _OV_MERGED=""
    _OV_ROOT=""
    if [[ -n "$_ROOTFS_MNT" ]]; then
        sudo umount "$_ROOTFS_MNT" 2>/dev/null || true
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
            sudo umount "$_OV_MERGED"
            sudo rm -rf "$_OV_ROOT"
            _OV_MERGED=""
            _OV_ROOT=""
        fi
    fi

    echo ">>> Installing Sm7125.Udfps QML plugin -> ${qml_dst#"$mnt"}"
    sudo mkdir -p "$qml_dst"
    sudo install -m 0755 "$out_so" "$qml_dst/libsm7125udfps.so"
    sudo install -m 0644 "$qml_src/qmldir" "$qml_dst/qmldir"
}

build_rootfs() {
    local tarball="$CACHE_DIR/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"
    local raw_img="$OUT_STAGE/ubuntu-raw.img"
    local sparse_img="$OUT_STAGE/system.img"
    local mnt="$OUT_STAGE/.rootfs-mnt"
    local size_mb="${deviceinfo_system_partition_size%M}"
    local android_sys="$OUT_STAGE/android-system.img"

    if [[ ! -f "$android_sys" ]]; then
        android_sys="$TREE_ROOT/out/target/product/${deviceinfo_codename}/system.img"
    fi
    if [[ ! -f "$android_sys" ]]; then
        echo "ERROR: Android container system.img not found; run with --hal-only first." >&2
        exit 1
    fi

    for tool in curl cpio gzip truncate mkfs.ext4 e2fsck img2simg python3; do
        command -v "$tool" >/dev/null 2>&1 || {
            echo "ERROR: Missing required host tool '$tool'." >&2
            exit 1
        }
    done
    resolve_latest_ut_release
    download_cached "$ROOTFS_URL" "$tarball" "Ubuntu Touch ${UT_RELEASE} rootfs"

    echo ">>> Building Ubuntu Touch sparse system.img (${size_mb}M)"
    rm -f "$raw_img" "$sparse_img"
    truncate -s "${size_mb}M" "$raw_img"
    mkfs.ext4 -F -b 4096 -L ubuntu "$raw_img" >/dev/null
    # Kernel 4.14 does not support ext4 orphan_file enabled by newer e2fsprogs
    if dumpe2fs -h "$raw_img" 2>/dev/null | grep -q orphan_file; then
        tune2fs -O '^orphan_file' "$raw_img" >/dev/null
    fi

    mkdir -p "$mnt"
    if mountpoint -q "$mnt" 2>/dev/null; then
        sudo umount "$mnt" || true
    fi
    _ROOTFS_MNT="$mnt"
    sudo mount -o loop "$raw_img" "$mnt"
    trap cleanup_rootfs_mounts EXIT

    sudo tar --numeric-owner -xpf "$tarball" -C "$mnt"
    sudo mkdir -p \
        "$mnt/var/lib/lxc/android" \
        "$mnt/etc/default" \
        "$mnt/etc/system-image/config.d" \
        "$mnt/etc/deviceinfo" \
        "$mnt/var/cache/lomiri-download-manager" \
        "$mnt/var/lib/udisks2"
    sudo chmod 0755 "$mnt/var/cache/lomiri-download-manager" "$mnt/var/lib/udisks2"
    sudo chown root:root "$mnt/var/cache/lomiri-download-manager" "$mnt/var/lib/udisks2"

    if sudo test -f "$mnt/etc/system-image/writable-paths"; then
        for wp_line in \
            "/var/lib/udisks2                        auto                    persistent  none        none" \
            "/var/cache/lomiri-download-manager      auto                    persistent  none        none"; do
            wp_path="${wp_line%% *}"
            if ! sudo grep -q "^${wp_path}[[:space:]]" "$mnt/etc/system-image/writable-paths"; then
                printf '%s\n' "$wp_line" | sudo tee -a "$mnt/etc/system-image/writable-paths" >/dev/null
            fi
        done
    fi

    sudo cp "$android_sys" "$mnt/var/lib/lxc/android/android-rootfs.img"
    sudo chmod 0644 "$mnt/var/lib/lxc/android/android-rootfs.img"

    printf '[service]\nbase: system-image.ubports.com\nhttp_port: 80\nhttps_port: 443\nchannel: %s\ndevice: %s\nbuild_number: 1\n' \
        "$OTA_CHANNEL" "$deviceinfo_codename" | sudo tee "$mnt/etc/system-image/channel.ini" >/dev/null
    sudo ln -sf ../client.ini "$mnt/etc/system-image/config.d/00_default.ini"
    sudo ln -sf ../channel.ini "$mnt/etc/system-image/config.d/01_channel.ini"

    # Guard systemimage timestamp offset when wall clock is already >= 2020
    if sudo test -f "$mnt/usr/lib/python3/dist-packages/systemimage/helpers.py"; then
        sudo sed -i 's/delta = timedelta(seconds=get_android_offset())/delta = timedelta(seconds=get_android_offset()) if timestamp.year < 2020 else timedelta(0)/' \
            "$mnt/usr/lib/python3/dist-packages/systemimage/helpers.py"
    fi

    sudo cp "$DEVICEINFO" "$mnt/etc/deviceinfo/halium.deviceinfo"

    local overlay_dest="$mnt"
    if [[ "${deviceinfo_use_overlaystore:-false}" == "true" ]]; then
        overlay_dest="$mnt/opt/halium-overlay"
        sudo mkdir -p "$overlay_dest"
    fi

    local overlay_src="$SCRIPT_DIR/overlay/system"
    if [[ -d "$overlay_src" ]]; then
        echo ">>> Applying common overlay/system -> ${overlay_dest#"$mnt"}"
        sudo cp -a "$overlay_src/." "$overlay_dest/"
    fi

    # Layer device/feature overlays (mirrors Sailfish droid-config device-overlays/).
    local ov
    for ov in ${deviceinfo_overlays:-$deviceinfo_codename}; do
        local ov_dir="$SCRIPT_DIR/device-overlays/$ov/overlay"
        if [[ -d "$ov_dir" ]]; then
            echo ">>> Applying device-overlay '$ov' -> ${overlay_dest#"$mnt"}"
            sudo cp -a "$ov_dir/." "$overlay_dest/"
        fi
        local qml_src="$SCRIPT_DIR/device-overlays/$ov/qml-plugin"
        if [[ -d "$qml_src" && -f "$qml_src/sm7125udfps.pro" ]]; then
            build_qml_plugin "$mnt" "$qml_src" "$overlay_dest/usr/lib/aarch64-linux-gnu/qt5/qml/Sm7125/Udfps"
        fi
    done

    sudo chown -R root:root "$overlay_dest"

    # Apply idempotent QML patchers directly to stock files (avoids copying full upstream QML files).
    if [[ -d "$SCRIPT_DIR/patchers" ]]; then
        echo ">>> Running SM7125 QML patchers"
        local patcher
        for patcher in "$SCRIPT_DIR"/patchers/sm7125-patch-*.py; do
            [[ -f "$patcher" ]] || continue
            sudo python3 "$patcher" "$mnt"
        done
    fi

    sudo sync
    cleanup_rootfs_mounts
    trap - EXIT

    e2fsck -fy "$raw_img" >/dev/null 2>&1 || true
    img2simg "$raw_img" "$sparse_img"
    rm -f "$raw_img"
}

package_zips() {
    local prod_out="$TREE_ROOT/out/target/product/${deviceinfo_codename}"
    local stage="$OUT_STAGE/.pkg_stage"
    local stamp rel os_name size_mb size_bytes fb_zip rec_zip
    stamp="$(date +%Y%m%d)"
    resolve_latest_ut_release
    rel="${UT_RELEASE:-24.04-2.x}"
    os_name="Ubuntu Touch ${rel} (Halium ${deviceinfo_halium_version:-11}.0)"
    size_mb="${deviceinfo_system_partition_size%M}"
    size_bytes="$(( size_mb * 1024 * 1024 ))"
    fb_zip="$OUT_STAGE/UbuntuTouch-${rel}-Halium${deviceinfo_halium_version:-11}-${deviceinfo_codename}-${stamp}-fastboot.zip"
    rec_zip="$OUT_STAGE/UbuntuTouch-${rel}-Halium${deviceinfo_halium_version:-11}-${deviceinfo_codename}-${stamp}-recovery.zip"

    command -v zip >/dev/null 2>&1 || { echo "ERROR: Missing 'zip'." >&2; exit 1; }
    rm -rf "$stage"
    mkdir -p "$stage/META-INF/com/google/android" "$stage/images"

    local boot_src="$OUT_STAGE/halium-boot.img"
    [[ -f "$boot_src" ]] || { echo "ERROR: $boot_src not found; run --boot-only first." >&2; exit 1; }
    cp -f "$boot_src" "$stage/images/boot.img"

    for img in system.img vendor.img odm.img dtbo.img; do
        if [[ -f "$OUT_STAGE/$img" ]]; then
            cp -f "$OUT_STAGE/$img" "$stage/images/$img"
        elif [[ -f "$prod_out/$img" ]]; then
            cp -f "$prod_out/$img" "$stage/images/$img"
        fi
    done
    [[ -f "$stage/images/system.img" ]] || { echo "ERROR: system.img not found; run --rootfs-only first." >&2; exit 1; }

    export PATH="$PATH:/usr/sbin:/sbin"
    local mkfs_bin
    mkfs_bin="$(command -v mkfs.ext4 || command -v mke2fs || true)"
    if [[ -n "$mkfs_bin" ]]; then
        truncate -s 16M "$stage/images/dummy-ext4.img"
        "$mkfs_bin" -F -q -t ext4 -b 4096 -L dummy "$stage/images/dummy-ext4.img"
    fi

    python3 - "$SCRIPT_DIR/templates" "$stage" "$os_name" "$deviceinfo_codename" "$size_bytes" <<'PYEOF'
import os, struct, sys
from pathlib import Path

tdir, stage_s, os_name, device, size_bytes = sys.argv[1:6]
tdir = Path(tdir)
stage = Path(stage_s)
imgs_dir = stage / "images"

def raw_size(p: Path) -> int:
    with p.open("rb") as fh:
        hdr = fh.read(28)
    if len(hdr) == 28:
        magic, _maj, _min, _fh, _ch, blk_sz, total_blks = struct.unpack("<IHHHHII", hdr[:20])
        if magic == 0xED26FF3A:
            return int(blk_sz) * int(total_blks)
    return p.stat().st_size

logical = [p for p in ("system", "vendor", "odm") if (imgs_dir / f"{p}.img").is_file()]
size_vars = "\n".join(f"SIZE_{p.upper()}={raw_size(imgs_dir / f'{p}.img')}" for p in logical)
max_packed = max(p.stat().st_size for p in imgs_dir.iterdir() if p.is_file())
min_kb = max(1024 * 512, min(max_packed // (1024 * 1024) + 256, 6144) * 1024)

create_cmds = []
for part in logical:
    var = f"$SIZE_{part.upper()}"
    create_cmds.extend([
        f'    lptools create "{part}" {var} || abort "Failed to create logical partition {part} ({var} bytes)"',
        f'    [ -e "/dev/block/mapper/{part}" ] || lptools map "{part}" || abort "Failed to map logical partition {part}"',
        f'    [ -e "/dev/block/mapper/{part}" ] || abort "Mapped device /dev/block/mapper/{part} missing"',
    ])
flash_logical = "\n".join(f'flash_img "images/{p}.img" "/dev/block/mapper/{p}" "{p}"' for p in logical)
flash_raw = ['flash_img "images/boot.img" "/dev/block/by-name/boot" "boot"']
if (imgs_dir / "dtbo.img").is_file():
    flash_raw.append('if [ -e "/dev/block/by-name/dtbo" ]; then flash_img "images/dtbo.img" "/dev/block/by-name/dtbo" "dtbo"; fi')

def render(name: str, vals: dict) -> str:
    s = (tdir / name).read_text(encoding="utf-8")
    for k, v in vals.items():
        s = s.replace(f"__{k}__", str(v))
    return s

ub = render("update-binary.sh.tmpl", {
    "OS_NAME": os_name,
    "DEVICE": device,
    "MIN_KB": min_kb,
    "SIZE_VARS": size_vars,
    "LOGICAL_PARTS": " ".join(logical),
    "CREATE_LOGICAL_BLOCK": "\n".join(create_cmds),
    "FLASH_LOGICAL_BLOCK": flash_logical,
    "FLASH_RAW_BLOCK": "\n".join(flash_raw),
})
ub_path = stage / "META-INF/com/google/android/update-binary"
ub_path.write_text(ub, encoding="utf-8")
os.chmod(ub_path, 0o755)
(stage / "META-INF/com/google/android/updater-script").write_text("# Ubuntu Touch Recovery Installer\n", encoding="utf-8")
(stage / "FLASH_INSTRUCTIONS_REC.txt").write_text(
    render("FLASH_INSTRUCTIONS_RECOVERY.txt.tmpl", {"OS_NAME": os_name, "DEVICE": device}),
    encoding="utf-8",
)
(stage / "FLASH_INSTRUCTIONS_FB.txt").write_text(
    render("FLASH_INSTRUCTIONS_FASTBOOT.txt.tmpl", {"OS_NAME": os_name, "DEVICE": device, "SIZE_BYTES": size_bytes}),
    encoding="utf-8",
)
PYEOF

    rm -f "$rec_zip" "$fb_zip"
    cp -f "$stage/FLASH_INSTRUCTIONS_REC.txt" "$stage/FLASH_INSTRUCTIONS.txt"
    (cd "$stage" && sha256sum images/* > SHA256SUMS && zip -r -3 "$rec_zip" META-INF images FLASH_INSTRUCTIONS.txt SHA256SUMS)
    cp -f "$stage/FLASH_INSTRUCTIONS_FB.txt" "$stage/images/FLASH_INSTRUCTIONS.txt"
    (cd "$stage/images" && sha256sum *.img > SHA256SUMS && zip -r -3 "$fb_zip" *.img FLASH_INSTRUCTIONS.txt SHA256SUMS)
    rm -rf "$stage"
    echo ">>> Recovery zip: $rec_zip"
    echo ">>> Fastboot zip: $fb_zip"
}

case "$MODE" in
    hal) build_hal ;;
    boot) build_halium_boot ;;
    rootfs) build_rootfs ;;
    package) package_zips ;;
    all)
        build_hal
        build_halium_boot
        build_rootfs
        package_zips
        ;;
esac

echo ">>> Output artifacts in: $OUT_STAGE"
ls -lh "$OUT_STAGE"
