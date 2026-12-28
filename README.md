# Ubuntu Touch 24.04 (Halium 11.0) Adaptation for Realme SM7125

## Supported Devices
- **Realme 6 Pro** (`RMX2061`) — `deviceinfo-RMX2061` (DTS `19721`)
- **Realme 7 Pro** (`RMX2170`) — `deviceinfo-RMX2170` (DTS `206B1`)
- **Realme 8 Pro** (`RMX3081`) — `deviceinfo-RMX3081` (DTS `20711`)

## Repository Layout
Standalone UBports adaptation repository following the multi-device root layout expected by `halium-generic-adaptation-build-tools`:

- `deviceinfo-<codename>` — per-device UBports/Halium 11.0 config
- `overlay/system/` — Ubuntu Touch rootfs overlay (`overlaystore`)
- `ramdisk-overlay/` — Halium initrd overlay appended during `halium-boot.img` packing
- `bootanimation/bootanimation.zip` — placeholder bootanimation passed via `TARGET_BOOTANIMATION` to skip `vendor/lineage` tar extraction
- `patches/` — shared Halium 11.0 source patches (`0001`–`0004`) and `apply-patches.sh`
- `templates/` — standalone `update-binary.sh.tmpl`, `FLASH_INSTRUCTIONS_RECOVERY.txt.tmpl`, and `FLASH_INSTRUCTIONS_FASTBOOT.txt.tmpl`
- `build.sh` — standalone builder (`./ubuntu-touch-realme-sm7125-common/build.sh [-d <codename>] [--hal-only | --boot-only | --rootfs-only | --package-only]`)

## Flashing (Official UBports / Halium 11.0 `fastbootd` Flow)
- **Clean flash (Recovery):** Flash `UbuntuTouch-*-recovery.zip` → Format Data once (before or after; unencrypted, `ext4` recommended) → Reboot.
- **Clean flash (Fastboot):** Follow `FLASH_INSTRUCTIONS.txt` inside `UbuntuTouch-*-fastboot.zip` (flashes `boot`/`dtbo`, clears logical partitions in `super` via `fastbootd`, creates/flashes `system`/`vendor`/`odm`, formats `userdata` as `ext4`).
- **Dirty flash / update:** Flash the new recovery zip or fastboot images directly and reboot (`/data` is untouched).

## Included Source Patches (`patches/`)
| Patch | Target | Purpose |
| :--- | :--- | :--- |
| `0001-art-skip-host-apex-check-on-halium.patch` | `art/Android.mk` | Skip host APEX test broken on minimized Halium ART |
| `0002-libhybris-guard-null-media-recorder-observer.patch` | `vendor/halium/libhybris` | Prevent `camera_service` SIGSEGV when recording video |
| `0003-frameworks-av-allow-codec2-without-omx.patch` | `frameworks/av` | Allow Codec2 encoder enumeration on Codec2-only devices |
| `0004-frameworks-av-disable-slow-jpeg-mode.patch` | `frameworks/av` | Keep JPEG stream attached during flash precapture on IMX682 |

## Temporary Upstream Overrides in `overlay/system/`
These files override stock Ubuntu Touch `24.04-2.x` packages via `overlaystore` and can be dropped once the corresponding fixes are accepted upstream:

| Overlaid File | Reason |
| :--- | :--- |
| `usr/sbin/repowerd` | Emits `HighBrightnessModeChange` even when `dimlayer_hbm` already matches (prevents missing FOD ring) and delays `dimlayer_hbm=0` by `80 ms` after `hbm_handler(false)` |
| `usr/lib/aarch64-linux-gnu/libbiometry.so.2.0.0` | Drives `repowerd` HBM state during UDFPS enroll/verify/identify/cancel lifecycle |
| `usr/share/lomiri/Components/UDFPSDimmer.qml` | Avoids `quint8` overflow on `sensorLocationX/Y`, handles rotation, and pre-paints the exact `194x194` FOD corner mask |
| `usr/share/lomiri/Greeter/Greeter.qml` | Starts `biometryd` immediately on display wake (`0 ms`) and lowers retry delay to `50 ms` |
| `usr/share/lomiri/Greeter/GreeterView.qml` | Hides the lockscreen FOD ring when the passcode keypad is open (`lockscreen.shown && !coverPage.shown`) |
| `usr/share/lomiri/Panel/WithCutouts/LomiriPanel/PanelItemRow.qml` | Adjusts status bar padding around the SM7125 punch-hole cutout |
| `usr/share/click/preinstalled/camera.ubports/4.2.1/qml/*` | Fixes camera flash/shutter feedback sync on CamX/IMX682 |
