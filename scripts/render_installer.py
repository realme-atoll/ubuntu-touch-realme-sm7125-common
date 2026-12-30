#!/usr/bin/env python3
"""Render Ubuntu Touch recovery update-binary and flashing instructions."""

from __future__ import annotations

import os
import struct
import sys
from pathlib import Path


def raw_size(path: Path) -> int:
    with path.open("rb") as fh:
        hdr = fh.read(28)
    if len(hdr) == 28:
        magic, _maj, _min, _fh, _ch, blk_sz, total_blks = struct.unpack("<IHHHHII", hdr[:20])
        if magic == 0xED26FF3A:
            return int(blk_sz) * int(total_blks)
    return path.stat().st_size


def render(tdir: Path, name: str, values: dict[str, object]) -> str:
    text = (tdir / name).read_text(encoding="utf-8")
    for key, val in values.items():
        text = text.replace(f"__{key}__", str(val))
    return text


def main() -> int:
    if len(sys.argv) != 6:
        print(
            "Usage: render_installer.py <templates_dir> <stage_dir> <os_name> <device> <size_bytes>",
            file=sys.stderr,
        )
        return 1

    tdir = Path(sys.argv[1])
    stage = Path(sys.argv[2])
    os_name, device, size_bytes = sys.argv[3:6]
    imgs_dir = stage / "images"

    logical = [part for part in ("system", "vendor", "odm") if (imgs_dir / f"{part}.img").is_file()]
    size_vars = "\n".join(f"SIZE_{p.upper()}={raw_size(imgs_dir / f'{p}.img')}" for p in logical)
    max_packed = max(p.stat().st_size for p in imgs_dir.iterdir() if p.is_file())
    min_kb = max(1024 * 512, min(max_packed // (1024 * 1024) + 256, 6144) * 1024)

    create_cmds: list[str] = []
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
        flash_raw.append(
            'if [ -e "/dev/block/by-name/dtbo" ]; then flash_img "images/dtbo.img" "/dev/block/by-name/dtbo" "dtbo"; fi'
        )

    ub = render(tdir, "update-binary.sh.tmpl", {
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
    (stage / "META-INF/com/google/android/updater-script").write_text(
        "# Ubuntu Touch Recovery Installer\n", encoding="utf-8"
    )
    (stage / "FLASH_INSTRUCTIONS_REC.txt").write_text(
        render(tdir, "FLASH_INSTRUCTIONS_RECOVERY.txt.tmpl", {"OS_NAME": os_name, "DEVICE": device}),
        encoding="utf-8",
    )
    (stage / "FLASH_INSTRUCTIONS_FB.txt").write_text(
        render(
            tdir,
            "FLASH_INSTRUCTIONS_FASTBOOT.txt.tmpl",
            {"OS_NAME": os_name, "DEVICE": device, "SIZE_BYTES": size_bytes},
        ),
        encoding="utf-8",
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
