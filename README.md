# Ubuntu Touch 24.04 (Halium 11.0) Adaptation for Realme SM7125

## Supported Devices
- **Realme 6 Pro** (`RMX2061`) — `deviceinfo-RMX2061` (DTS `19721`, overlays: `RMX2061`)
- **Realme 7 Pro** (`RMX2170`) — `deviceinfo-RMX2170` (DTS `206B1`, overlays: `RMX2170 udfps`)
- **Realme 8 Pro** (`RMX3081`) — `deviceinfo-RMX3081` (DTS `20711`, overlays: `RMX3081 udfps`)

## Repository Layout
This port uses the [UBports multi-device configuration](https://gitlab.com/ubports/porting/community-ports/halium-generic-adaptation-build-tools/-/blob/main/deviceinfo.sample), [mount-based overlays](https://docs.ubports.com/en/latest/porting/configure_test_fix/Overlay.html) and [DeviceInfo YAML](https://docs.ubports.com/en/latest/porting/configure_test_fix/device_info/index.html). The build differs from the [standard kernel workflow](https://docs.ubports.com/en/latest/porting/build_and_boot/index.html). It compiles the Android 11 HAL, vendor, ODM and DTBO locally and packages the Ubuntu root filesystem and boot image for these A-only devices.

Use this repository's `build.sh -d <codename>` for complete images. The generic UBports packager reads `overlay/` directly. The local builder applies `device-overlays/`, source-builds the fingerprint components for supported models and runs the QML patchers.

Each device selects `atoll_defconfig halium.config` in the kernel's `arch/arm64/configs/` directory, following the [UBports kernel guide](https://docs.ubports.com/en/latest/porting/build_and_boot/standalone_kernel_build.html#applying-minimal-patches-to-your-defconfig). The standalone kernel tools merge the two files. The shared Android build keeps `atoll_defconfig` self-contained for the kernel, DTB and DTBO targets. The Ubuntu Touch HAL stage checks the generated kernel `.config` against `halium.config` before staging any images.

The builder merges the shared `overlay/system/` followed by the selected layers in `deviceinfo_overlays` order into `/opt/halium-overlay/`. Directory merge markers are named `.halium-overlay-dir`. Only the selected model's YAML and geometry are installed. The lower-case YAML name and top-level key follow the device ID used by libdeviceinfo.

- `deviceinfo-<codename>` — per-device UBports/Halium 11.0 config (declares `deviceinfo_overlays`)
- `overlay/system/` — shared Ubuntu Touch rootfs overlay (`overlaystore`), with `etc/gbinder.d/sm7125.conf` (`ApiLevel = 30`), `etc/profile.d/90-sm7125-qml.sh` (`QML_XHR_ALLOW_FILE_READ=1`), `etc/systemd/user/cameraservice-trust-stored.service.d/`, and boot/daemon helpers split under `usr/local/lib/sm7125/` (`display-init.sh`, `modem-wlan-init.sh`, `camera-hal-init.sh`, `camera-trust-stored.sh`, `audio-apparmor-init.sh`) orchestrated by `usr/local/sbin/sm7125-subsys.sh`
- `device-overlays/<codename>/overlay/system/` — per-device `etc/deviceinfo/devices/<codename>.yaml` and `CutoutGeometry.js`
- `device-overlays/udfps/` — optical UDFPS feature overlay (applied only on `RMX2170` / `RMX3081`)
  - `qml-plugin/` — `Sm7125.Udfps` sources (`sm7125udfps_plugin.cpp`, `sm7125udfps.pro`, `qmldir`)
  - `overlay/system/` — `UdfpsOverlay.qml`, `udfps_icon_pressed.png` and `tmpfiles.d/sm7125-udfps.conf`
- `patchers/` — atomic, idempotent QML patchers run by `build.sh` instead of duplicating full stock files
  - `qmlpatch.py` — shared atomic patch helper
  - `sm7125-patch-greeter.py` — `Greeter.qml` / `GreeterView.qml` wake timing & passcode-page gating
  - `sm7125-patch-panel.py` — `PanelItemRow.qml` expanded panel cutout clearance
  - `sm7125-patch-cutout.py` — inject system-wide `CutoutOverlay` into `Shell.qml`
  - `sm7125-patch-shell.py` — keep `UdfpsOverlay` mounted during HBM teardown in `Shell.qml`
  - `sm7125-patch-camera.py` — camera orientation and resolution guards, shutter feedback, EXIF and export dialog layout
  - `sm7125-patch-storage.py` — include `f2fs` `/userdata` in Settings `Total storage`
- `patches/` — Halium source patches (`0001`–`0004`), the separate `ubuntu-touch/` component patches, and `apply-patches.sh`
  - `ubuntu-touch/repowerd-sm7125.patch` and `ubuntu-touch/biometryd-sm7125.patch` — changes applied to pinned Ubuntu Touch source checkouts during rootfs builds
- `ramdisk-overlay/` — Halium initrd overlay appended during `halium-boot.img` packing
- `bootanimation/bootanimation.zip` — placeholder bootanimation passed via `TARGET_BOOTANIMATION`
- `templates/` — `update-binary.sh.tmpl`, `FLASH_INSTRUCTIONS_RECOVERY.txt.tmpl`, `FLASH_INSTRUCTIONS_FASTBOOT.txt.tmpl`
- `build.sh` — the only build entry point in this repository (`./ubuntu-touch-realme-sm7125-common/build.sh [-d <codename>] [--variant <user|userdebug|eng>] [--hal-only | --boot-only | --rootfs-only | --package-only]`)

## Device behavior

- **AMOLED brightness** uses `repowerd` on RMX2170 and RMX3081 to map the full manual slider to a maximum panel command of 2,047. The daemon fades between actual panel levels. Leave the kernel debug cap at its default of zero to avoid applying the scale twice. The unprivileged `sm7125-brightness-cap.service` restores the saved auto mode when the daemon restarts.
- **Automatic brightness** follows ambient light. Moving the slider while auto is active saves the level for manual mode. The indicator can return to the sensor target on the next light update. Both AMOLED profiles hold at 127/255 from 3,300 through 10,000 lux and reach 255/255 (4,095) at 40,000 lux. Boost depends on filtered light readings and has no Android-style time budget. The RMX2061 LCD uses the stock daemon and shared profile.
- **Wi-Fi** uses a NetworkManager default for `wlan0`. With the [disconnect trigger](https://networkmanager.dev/docs/api/latest/settings-802-11-wireless.html) armed, cfg80211 can suspend without deliberately leaving the network. Stock Wi-Fi power saving stays enabled. Check `iw phy phy0 wowlan show` and compare `/sys/class/net/wlan0/carrier_changes` and `/sys/power/suspend_stats/` before and after unplugged sleep. A profile that explicitly sets Wake-on-WLAN overrides this default.
- **Camera cutouts** use [DeviceInfo rectangles](https://docs.ubports.com/en/latest/porting/configure_test_fix/device_info/DisplayCutouts.html) to reserve panel space. The port's `CutoutGeometry.js` supplies the idle and active camera shapes for `CutoutOverlay.qml`. Check both orientations and the front camera when changing either configuration.
- **Optical fingerprint** uses a separate corner mask. The plugin closes the hardware cutout just before Qt submits the frame without the mask and pressed image. It releases panel dimming after the swap. Test rapid retries, cancellation, enrollment and switching to the passcode page on both AMOLED models.
- **Thermals** rely on the kernel and Android vendor thermal service. Identify thermal zones by `type`, since their numbers can vary by model and boot.

## Build from a clean Linux checkout
The host needs standard Halium 11.0 / LineageOS 18.1 build deps plus `repo`, `git`, `curl`, `cpio`, `gzip`, `truncate`, `e2fsprogs` (`mkfs.ext4`, `dumpe2fs`, `tune2fs`, `e2fsck`), `img2simg`, `python3`, `zip`, `sha256sum`, `sudo` (loop-mount + patchers), and either `docker` (recommended) or `qemu-user-static` on x86_64 hosts to compile the Ubuntu Touch UDFPS components from source.

```bash
mkdir -p halium && cd halium
repo init -u https://github.com/Halium/android.git -b halium-11.0 --git-lfs
DEVICE=RMX2170  # or RMX2061 or RMX3081
git clone -b halium/11.0 "https://github.com/realme-atoll/${DEVICE}-manifest.git" .repo/local_manifests
repo sync -c -j$(nproc) --force-sync --no-clone-bundle --no-tags
./ubuntu-touch-realme-sm7125-common/build.sh -d "$DEVICE" --variant userdebug
```

- `build.sh` checks `.ut-cache/` against upstream `Last-Modified` headers (`curl -z`). A failed refresh keeps the cached rootfs or initrd. Each Ubuntu Touch release has its own rootfs cache. Set `UT_OFFLINE=1` to require cached downloads and, on RMX2170 and RMX3081, cached UDFPS components.
- UDFPS components build in a disposable arm64 container or rootfs overlay. Build dependencies come from signed Ubuntu 24.04 Ports archives. Only headers from the Ubuntu archive are used for the target rootfs libraries. The build leaves the phone's UBports software sources unchanged.
- Re-running `build.sh` on an already-patched tree skips `hybris-patches` cleanly and re-verifies `patches/0001`–`0004` idempotently.

### Stages and flash packages

Each manifest selects the matching Android device, shared device, vendor and kernel repositories on `halium/11.0`. The platform manifest uses `halium-11.0` and this adaptation uses `main`. Keep one matching manifest and target per checkout.

Run the stages in order when building separately.

1. `--hal-only` builds the Android images and stages `android-system.img`, `vendor.img` and `odm.img`.
2. `--boot-only` packs the kernel, product DTB and Halium initrd.
3. `--rootfs-only` embeds the Android system image, applies the overlays and patchers, then converts the checked Ubuntu filesystem into sparse `system.img`.
4. `--package-only` takes the staged images and the target's `out/target/product/<codename>/dtbo.img`. It writes recovery and fastboot ZIPs to `out/ubuntu-touch-<codename>/`.

Use the instructions inside the matching ZIP. Recovery needs sufficient free space on mounted, writable `/data` for the decoded payloads. The instructions give the required amount for that build. Both methods replace `system`, `vendor`, `odm`, `product` and `system_ext` in `super`. The last two receive empty 16 MiB ext4 filesystems. `dtbo` and `boot` are separate physical partitions. Back up first. A write failure after resizing can require another flash.

## Included Source Patches (`patches/`)
| Patch | Target | Purpose |
| :--- | :--- | :--- |
| `0001-art-skip-host-apex-check-on-halium.patch` | `art/Android.mk` | Skip host APEX test broken on minimized Halium ART |
| `0002-libhybris-guard-null-media-recorder-observer.patch` | `vendor/halium/libhybris` | Prevent `camera_service` SIGSEGV when recording video |
| `0003-frameworks-av-allow-codec2-without-omx.patch` | `frameworks/av` | Allow Codec2 encoder enumeration on Codec2-only devices |
| `0004-frameworks-av-disable-slow-jpeg-mode.patch` | `frameworks/av` | Keep JPEG stream attached during flash precapture on IMX682 |

## Built UDFPS components

| Installed component | Source |
| :--- | :--- |
| `usr/sbin/repowerd` | Pinned UBports source and `patches/ubuntu-touch/repowerd-sm7125.patch`. Handles AMOLED manual brightness, service restart recovery, and repeated fingerprint HBM notifications. |
| `usr/lib/aarch64-linux-gnu/libbiometry.so.2.0.0` | Pinned UBports source and `patches/ubuntu-touch/biometryd-sm7125.patch`. Signals the fingerprint operation lifetime to repowerd while keeping enrollment active between taps. |
| `usr/lib/aarch64-linux-gnu/qt5/qml/Sm7125/Udfps/libsm7125udfps.so` | Local `device-overlays/udfps/qml-plugin/` source. Controls the optical mask and display driver. |
| `usr/share/lomiri/Components/UdfpsOverlay.qml` | Local UDFPS overlay source. Keeps the ring visible between enrollment taps, hides it behind the notification panel, spread, drawer and keypad, and delegates panel control to `Sm7125.Udfps`. |

The top-level `build.sh --rootfs-only` builds all three ARM64 outputs. It pins [UBports repowerd](https://gitlab.com/ubports/development/core/repowerd/-/tree/df420125a246d7522f05c67639d9d0ffedf0896d) and [biometryd](https://gitlab.com/ubports/development/core/biometryd/-/tree/1445ea904b192fbdd9f2aa20c8ee1eeb61f2ad1d), applies the patches from `patches/ubuntu-touch/`, checks for unresolved libraries, then installs the outputs into the target image. The Halium patch script only reads top-level patches, so it never applies the Ubuntu userspace patches to Android. The source patches and selected target library hashes are included in the cache key.
