#!/usr/bin/env python3
"""Render Ubuntu Touch recovery update-binary and flashing instructions."""

from __future__ import annotations

import re
import struct
import sys
from pathlib import Path

# Match BOARD_QTI_DYNAMIC_PARTITIONS_SIZE and the A-only atoll layout.
GROUP_SIZE = 8472494080
DUMMY_SIZE = 16 * 1024 * 1024
PHYSICAL = {"boot": (b"ANDROID!", 67108864), "dtbo": (bytes.fromhex("d7b7ab1e"), 25165824)}


def image_sizes(path: Path) -> tuple[int, int]:
    """Return expanded bytes and additional space needed while decoding."""
    size = path.stat().st_size
    extra = 0
    with path.open("rb") as fh:
        hdr = fh.read(1082)
    if path.stem in PHYSICAL:
        magic, limit = PHYSICAL[path.stem]
        if not hdr.startswith(magic) or not 4096 <= size <= limit:
            raise ValueError(f"Invalid {path.name} header or size")
        return size, 0
    if hdr.startswith(bytes.fromhex("3aff26ed")):
        if len(hdr) < 28:
            raise ValueError(f"Truncated sparse header in {path.name}")
        _, major, _, file_hdr, chunk_hdr, block, blocks, chunks, _ = struct.unpack_from("<IHHHHIIII", hdr)
        if (major != 1 or file_hdr < 28 or chunk_hdr < 12 or not chunks
                or file_hdr + chunks * chunk_hdr > size or block != 4096):
            raise ValueError(f"Invalid sparse header in {path.name}")
        # Validate the chunk table without expanding multi-gigabyte images.
        # Fastboot uses the sparse payload directly, unlike the recovery path.
        with path.open("rb") as image:
            offset, remaining = file_hdr, blocks
            for _ in range(chunks):
                if offset + chunk_hdr > size:
                    raise ValueError(f"Truncated sparse chunk in {path.name}")
                image.seek(offset)
                kind, _, count, length = struct.unpack("<HHII", image.read(12))
                # RAW, FILL, DONT_CARE, CRC32
                payload = {0xCAC1: count * block, 0xCAC2: 4, 0xCAC3: 0, 0xCAC4: 4}.get(kind)
                if (payload is None or length != chunk_hdr + payload or count > remaining
                        or (kind == 0xCAC4 and count)):
                    raise ValueError(f"Invalid sparse chunk in {path.name}")
                offset += length
                remaining -= count
            if remaining or offset != size:
                raise ValueError(f"Sparse image length mismatch in {path.name}")
        extra, size = size, block * blocks
    elif hdr[1080:1082] != b"\x53\xef":
        raise ValueError(f"Expected an ext4 image in {path.name}")
    if size < 4096 or size % 4096:
        raise ValueError(f"Invalid image size for {path.name}")
    return size, extra


def render(tdir: Path, stage: Path, os_name: str, device: str, system_size: int) -> None:
    if device not in ("RMX2061", "RMX2170", "RMX3081"):
        raise ValueError(f"Unsupported Realme device {device}")
    if not re.fullmatch(r"[A-Za-z0-9 ._()+/-]+", os_name):
        raise ValueError("Invalid OS name")

    values = {"OS_NAME": os_name, "DEVICE": device}
    staged = peak = 0
    required = 2 * DUMMY_SIZE  # product and system_ext share one staged file
    # Use the same extraction order as update-binary. Sparse input and decoded
    # output coexist until each file has been validated.
    for part in ("system", "vendor", "odm", "dummy-ext4", "dtbo", "boot"):
        path = stage / "images" / f"{part}.img"
        size, extra = image_sizes(path)
        staged += size
        peak = max(peak, staged + extra)
        if part in ("system", "vendor", "odm"):
            required += size
        values["SIZE_" + part.upper().replace("-", "_")] = str(size)
        if part == "system" and size != system_size:
            raise ValueError("system.img size does not match deviceinfo")
        if part == "dummy-ext4" and (size != DUMMY_SIZE or extra):
            raise ValueError("dummy-ext4.img must be a raw 16 MiB ext4 image")
    if required > GROUP_SIZE:
        raise ValueError("Logical images exceed the atoll super partition group")
    values["GROUP_REQUIRED"] = str(required)
    values["MIN_MIB"] = str((peak + 1048575) // 1048576 + 256)

    def write(template: str, dest: Path) -> None:
        text = (tdir / template).read_text(encoding="utf-8")
        text = re.sub(r"__([A-Z0-9_]+)__", lambda match: values[match[1]], text)
        dest.write_text(text, encoding="utf-8")

    meta = stage / "META-INF/com/google/android"
    meta.mkdir(parents=True, exist_ok=True)
    write("update-binary.sh.tmpl", meta / "update-binary")
    (meta / "update-binary").chmod(0o755)
    (meta / "updater-script").write_text("# Ubuntu Touch Recovery Installer\n", encoding="utf-8")
    write("FLASH_INSTRUCTIONS_RECOVERY.txt.tmpl", stage / "FLASH_INSTRUCTIONS_REC.txt")
    write("FLASH_INSTRUCTIONS_FASTBOOT.txt.tmpl", stage / "FLASH_INSTRUCTIONS_FB.txt")


if __name__ == "__main__":
    if len(sys.argv) != 6:
        sys.exit("Usage: render_installer.py <templates_dir> <stage_dir> <os_name> <device> <size_bytes>")
    try:
        render(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3], sys.argv[4], int(sys.argv[5]))
    except (OSError, ValueError) as error:
        sys.exit(f"Installer error: {error}")
