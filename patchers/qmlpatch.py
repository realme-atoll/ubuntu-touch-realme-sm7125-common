"""Shared atomic, idempotent QML patching helpers for SM7125 Ubuntu Touch."""

import os
import sys
import tempfile


def write_atomic(path: str, text: str) -> None:
    st = os.stat(path)
    fd, tmp_path = tempfile.mkstemp(prefix=".sm7125.", dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as f:
            f.write(text)
        os.chmod(tmp_path, st.st_mode & 0o7777)
        os.chown(tmp_path, st.st_uid, st.st_gid)
        os.replace(tmp_path, path)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise


def patch_file(path: str, label: str, marker: str, replacements: list) -> bool:
    """Apply exact (old, new) replacements once if marker is absent from path."""
    if not os.path.isfile(path):
        print(f"{label}: missing {path}; skipping", file=sys.stderr)
        return False

    with open(path, "r", encoding="utf-8", newline="") as f:
        raw = f.read()

    if marker in raw:
        return False

    eol = "\r\n" if "\r\n" in raw else "\n"
    text = raw.replace("\r\n", "\n")

    for idx, (old, new) in enumerate(replacements, start=1):
        count = text.count(old)
        if count != 1:
            print(
                f"{label}: anchor #{idx} matched {count} times in {path}; skipping",
                file=sys.stderr,
            )
            return False
        text = text.replace(old, new, 1)

    if eol == "\r\n":
        text = text.replace("\n", "\r\n")

    write_atomic(path, text)
    print(f"{label}: patched {path}")
    return True
