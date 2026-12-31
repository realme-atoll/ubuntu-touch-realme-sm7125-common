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
            [[ $# -ge 2 ]] || { echo "ERROR: $1 requires a device codename." >&2; exit 1; }
            TARGET_CODENAME="$2"
            shift 2
            ;;
        --variant)
            [[ $# -ge 2 ]] || { echo "ERROR: $1 requires a variant (user|userdebug|eng)." >&2; exit 1; }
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

case "$BUILD_VARIANT" in
    user|userdebug|eng) ;;
    *)
        echo "ERROR: Invalid BUILD_VARIANT '$BUILD_VARIANT' (expected user, userdebug, or eng)." >&2
        exit 1
        ;;
esac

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

ROOTFS_URL="${deviceinfo_rootfs_url:-$DEFAULT_ROOTFS_URL}"
OTA_CHANNEL="${deviceinfo_ota_channel:-$DEFAULT_OTA_CHANNEL}"
UT_RELEASE="${deviceinfo_ubuntu_touch_release:-24.04-2.x}"
KERNEL_IMAGE_NAME="${deviceinfo_kernel_image_name:-Image.gz}"

mkdir -p "$OUT_STAGE" "$CACHE_DIR"
cd "$TREE_ROOT"

# shellcheck source=scripts/helpers.sh
source "$SCRIPT_DIR/scripts/helpers.sh"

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
    [[ "$deviceinfo_prebuilt_boot_ramdisk_source" == *"dynparts-lvm"* ]] && initrd_name="halium-boot-ramdisk-lvm.img"
    local initrd="$CACHE_DIR/$initrd_name"
    local ramdisk_for_boot="$initrd"
    local ramdisk_overlay="$SCRIPT_DIR/ramdisk-overlay"
    local kernel_img="$prod_out/obj/KERNEL_OBJ/arch/arm64/boot/${KERNEL_IMAGE_NAME}"
    local dtb_img="$prod_out/dtb.img"
    local mkbootimg_bin="$TREE_ROOT/out/host/linux-x86/bin/mkbootimg"

    [[ ! -f "$kernel_img" && -f "$prod_out/kernel" ]] && kernel_img="$prod_out/kernel"
    download_cached "$deviceinfo_prebuilt_boot_ramdisk_source" "$initrd" "Halium dynparts initrd"

    if [[ -d "$ramdisk_overlay" ]]; then
        echo ">>> Appending ramdisk-overlay to initrd (official cpio append)"
        ramdisk_for_boot="$OUT_STAGE/halium-boot-ramdisk-merged.img"
        cp -f "$initrd" "$ramdisk_for_boot"
        (cd "$ramdisk_overlay" && find . | cpio -o -H newc | gzip -9 >> "$ramdisk_for_boot")
    fi

    [[ -f "$kernel_img" ]] || { echo "ERROR: $kernel_img not found; run with --hal-only first." >&2; exit 1; }
    [[ -x "$mkbootimg_bin" ]] || mkbootimg_bin="$(command -v mkbootimg)"

    local dtb_args=()
    [[ -f "$dtb_img" ]] && dtb_args=(--dtb "$dtb_img")

    local os_ver="${deviceinfo_bootimg_os_version:-11}"
    [[ "$os_ver" =~ ^[0-9]+$ ]] && os_ver="${os_ver}.0.0"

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

build_rootfs() {
    local tarball="$CACHE_DIR/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"
    local raw_img="$OUT_STAGE/ubuntu-raw.img"
    local sparse_img="$OUT_STAGE/system.img"
    local mnt="$OUT_STAGE/.rootfs-mnt"
    local size_mb="${deviceinfo_system_partition_size%M}"
    local android_sys="$OUT_STAGE/android-system.img"

    [[ -f "$android_sys" ]] || android_sys="$TREE_ROOT/out/target/product/${deviceinfo_codename}/system.img"
    [[ -f "$android_sys" ]] || { echo "ERROR: Android container system.img not found; run with --hal-only first." >&2; exit 1; }

    for tool in curl cpio gzip truncate mkfs.ext4 e2fsck img2simg python3; do
        command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: Missing required host tool '$tool'." >&2; exit 1; }
    done
    resolve_latest_ut_release
    _UT_RELEASE_RESOLVED=1
    download_cached "$ROOTFS_URL" "$tarball" "Ubuntu Touch ${UT_RELEASE} rootfs"

    echo ">>> Building Ubuntu Touch sparse system.img (${size_mb}M)"
    rm -f "$raw_img" "$sparse_img"
    truncate -s "${size_mb}M" "$raw_img"
    mkfs.ext4 -F -b 4096 -L ubuntu "$raw_img" >/dev/null
    # Kernel 4.14 does not support ext4 orphan_file enabled by newer e2fsprogs
    dumpe2fs -h "$raw_img" 2>/dev/null | grep -q orphan_file && tune2fs -O '^orphan_file' "$raw_img" >/dev/null

    mkdir -p "$mnt"
    mountpoint -q "$mnt" 2>/dev/null && { sudo umount "$mnt" || true; }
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
            sudo grep -q "^${wp_path}[[:space:]]" "$mnt/etc/system-image/writable-paths" \
                || printf '%s\n' "$wp_line" | sudo tee -a "$mnt/etc/system-image/writable-paths" >/dev/null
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

    if [[ -d "$SCRIPT_DIR/overlay/system" ]]; then
        echo ">>> Applying common overlay/system -> ${overlay_dest#"$mnt"}"
        sudo cp -a "$SCRIPT_DIR/overlay/system/." "$overlay_dest/"
    fi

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

    if [[ -d "$SCRIPT_DIR/patchers" ]]; then
        echo ">>> Running SM7125 QML patchers"
        local patcher
        for patcher in "$SCRIPT_DIR"/patchers/sm7125-patch-*.py; do
            [[ -f "$patcher" ]] || continue
            sudo python3 -B "$patcher" "$mnt"
        done
    fi

    sudo sync
    cleanup_rootfs_mounts
    trap - EXIT

    local rc=0
    e2fsck -fy "$raw_img" >/dev/null 2>&1 || rc=$?
    if (( rc > 1 )); then
        echo "ERROR: e2fsck failed on $raw_img (exit $rc)" >&2
        exit 1
    fi
    img2simg "$raw_img" "$sparse_img"
    rm -f "$raw_img"
}

package_zips() {
    local prod_out="$TREE_ROOT/out/target/product/${deviceinfo_codename}"
    local stage="$OUT_STAGE/.pkg_stage"
    local stamp rel os_name size_mb size_bytes fb_zip rec_zip
    stamp="$(date +%Y%m%d)"
    if [[ "${_UT_RELEASE_RESOLVED:-0}" != "1" ]]; then
        resolve_latest_ut_release
        _UT_RELEASE_RESOLVED=1
    fi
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

    python3 "$SCRIPT_DIR/scripts/render_installer.py" \
        "$SCRIPT_DIR/templates" "$stage" "$os_name" "$deviceinfo_codename" "$size_bytes"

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
