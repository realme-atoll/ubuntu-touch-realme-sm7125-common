# Ubuntu Touch 24.04 (Halium 11.0) Adaptation for Realme SM7125

## Supported Devices
- **Realme 6 Pro** (`RMX2061`) — `deviceinfo-RMX2061` (DTS `19721`, overlays: `RMX2061`)
- **Realme 7 Pro** (`RMX2170`) — `deviceinfo-RMX2170` (DTS `206B1`, overlays: `RMX2170 udfps`)
- **Realme 8 Pro** (`RMX3081`) — `deviceinfo-RMX3081` (DTS `20711`, overlays: `RMX3081 udfps`)

## Repository Layout
Mirrors the Sailfish `droid-config-realme-sm7125-common` structure for clean multi-device layering:

- `deviceinfo-<codename>` — per-device UBports/Halium 11.0 config (declares `deviceinfo_overlays`)
- `overlay/system/` — shared Ubuntu Touch rootfs overlay (`overlaystore`), with `etc/gbinder.d/sm7125.conf` (`ApiLevel = 30`), `etc/profile.d/90-sm7125-qml.sh` (`QML_XHR_ALLOW_FILE_READ=1`), `etc/systemd/user/cameraservice-trust-stored.service.d/`, and boot/daemon helpers split under `usr/local/lib/sm7125/` (`display-init.sh`, `modem-wlan-init.sh`, `camera-hal-init.sh`, `camera-trust-stored.sh`, `audio-apparmor-init.sh`) orchestrated by `usr/local/sbin/sm7125-subsys.sh`
- `device-overlays/<codename>/overlay/` — per-device `deviceinfo` YAML (cutout + HBM config)
- `device-overlays/udfps/` — optical UDFPS feature overlay (applied only on `RMX2170` / `RMX3081`):
  - `qml-plugin/` — `Sm7125.Udfps` (`sm7125udfps_plugin.cpp`, `sm7125udfps.pro`, `qmldir`; compiled from source during `build.sh`)
  - `overlay/` — `UdfpsOverlay.qml`, `udfps_icon_pressed.png`, `tmpfiles.d/sm7125-udfps.conf`, and temporary `repowerd` / `libbiometry.so.2.0.0` overrides
- `patchers/` — atomic, idempotent QML patchers run by `build.sh` instead of duplicating full stock files:
  - `qmlpatch.py` — shared atomic patch helper
  - `sm7125-patch-greeter.py` — `Greeter.qml` / `GreeterView.qml` wake timing & passcode-page gating
  - `sm7125-patch-panel.py` — `PanelItemRow.qml` expanded panel cutout clearance
  - `sm7125-patch-cutout.py` — inject system-wide `CutoutOverlay` into `Shell.qml`
  - `sm7125-patch-shell.py` — keep `UdfpsOverlay` mounted during HBM teardown in `Shell.qml`
  - `sm7125-patch-camera.py` — `camera-app.qml` flags + undefined orientation guard, `ShootFeedback.qml`, default EXIF
  - `sm7125-patch-storage.py` — include `f2fs` `/userdata` in Settings `Total storage`
- `patches/` — Halium 11.0 source patches (`0001`–`0004`) and `apply-patches.sh`
- `ramdisk-overlay/` — Halium initrd overlay appended during `halium-boot.img` packing
- `bootanimation/bootanimation.zip` — placeholder bootanimation passed via `TARGET_BOOTANIMATION`
- `templates/` — `update-binary.sh.tmpl`, `FLASH_INSTRUCTIONS_RECOVERY.txt.tmpl`, `FLASH_INSTRUCTIONS_FASTBOOT.txt.tmpl`
- `build.sh` — standalone builder (`./ubuntu-touch-realme-sm7125-common/build.sh [-d <codename>] [--variant <user|userdebug|eng>] [--hal-only | --boot-only | --rootfs-only | --package-only]`)

## Standalone Build From Scratch (no `gcp_script` required)
Host prerequisites: standard Halium 11.0 / LineageOS 18.1 build deps plus `repo`, `git`, `curl`, `cpio`, `gzip`, `truncate`, `e2fsprogs` (`mkfs.ext4`, `dumpe2fs`, `tune2fs`, `e2fsck`), `img2simg`, `python3`, `zip`, `sha256sum`, `sudo` (loop-mount + patchers), and either `docker` (recommended) or `qemu-user-static` on x86_64 hosts to compile `Sm7125.Udfps` from source.

```bash
mkdir -p halium && cd halium
repo init -u https://github.com/Halium/android.git -b halium-11.0 --git-lfs
git clone -b halium/11.0 https://github.com/realme-atoll/<CODENAME>-manifest.git .repo/local_manifests
repo sync -c -j$(nproc) --force-sync --no-clone-bundle --no-tags
./ubuntu-touch-realme-sm7125-common/build.sh -d <CODENAME> --variant userdebug
```

- `build.sh` checks `.ut-cache/` against upstream `Last-Modified` headers (`curl -z`) so dirty rebuilds pick up newer Ubuntu Touch rootfs / Halium initrd builds automatically. Set `UT_OFFLINE=1` to skip remote checks.
- Re-running `build.sh` on an already-patched tree skips `hybris-patches` cleanly and re-verifies `patches/0001`–`0004` idempotently.

## Included Source Patches (`patches/`)
| Patch | Target | Purpose |
| :--- | :--- | :--- |
| `0001-art-skip-host-apex-check-on-halium.patch` | `art/Android.mk` | Skip host APEX test broken on minimized Halium ART |
| `0002-libhybris-guard-null-media-recorder-observer.patch` | `vendor/halium/libhybris` | Prevent `camera_service` SIGSEGV when recording video |
| `0003-frameworks-av-allow-codec2-without-omx.patch` | `frameworks/av` | Allow Codec2 encoder enumeration on Codec2-only devices |
| `0004-frameworks-av-disable-slow-jpeg-mode.patch` | `frameworks/av` | Keep JPEG stream attached during flash precapture on IMX682 |

## Temporary Upstream Overrides (`device-overlays/udfps/overlay/`)
| Overlaid File | Reason |
| :--- | :--- |
| `usr/sbin/repowerd` | Emits `HighBrightnessModeChange` even when state already matches; points at `/run/sm7125-udfps/hbm_state` so opening lockscreen/enroll never flickers panel brightness |
| `usr/lib/aarch64-linux-gnu/libbiometry.so.2.0.0` | Drives `repowerd` HBM signaling during UDFPS enroll/verify/identify/cancel lifecycle |
| `usr/share/lomiri/Components/UdfpsOverlay.qml` | Fixes `quint8` sensor coordinate overflow, hides on spread/drawer/passcode keypad, and delegates hardware HBM sysfs strictly to `Sm7125.Udfps` |
