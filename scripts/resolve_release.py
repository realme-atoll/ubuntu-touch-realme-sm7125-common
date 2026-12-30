#!/usr/bin/env python3
"""Resolve the latest passing Ubuntu Touch rootfs branch for a given series."""

from __future__ import annotations

import json
import re
import sys
import urllib.parse
import urllib.request

JOBS_URL = "https://ci.ubports.com/job/ubuntu-touch-rootfs/api/json?tree=jobs[name,color]"
ARTIFACT_TAIL = "lastSuccessfulBuild/artifact/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"


def ver_key(rel: str) -> tuple[int, ...]:
    match = re.fullmatch(r"(\d+)\.(\d+)-(\d+)\.x", rel)
    return tuple(int(part) for part in match.groups()) if match else ()


def main() -> int:
    series = sys.argv[1] if len(sys.argv) > 1 else "24.04"
    with urllib.request.urlopen(JOBS_URL, timeout=15) as resp:
        data = json.load(resp)

    best: tuple[tuple[int, ...], str, str] | None = None
    for job in data.get("jobs", []):
        if not str(job.get("color") or "").startswith("blue"):
            continue
        decoded = urllib.parse.unquote(str(job.get("name") or ""))
        match = re.fullmatch(r"ubports/(\d+\.\d+-\d+\.x)", decoded)
        if not match:
            continue
        rel = match.group(1)
        if series and not rel.startswith(f"{series}-"):
            continue
        key = ver_key(rel)
        if key and (best is None or key > best[0]):
            enc = urllib.parse.quote(urllib.parse.quote(decoded, safe=""), safe="")
            best = (key, rel, enc)

    if not best:
        return 1

    _, rel, enc = best
    artifact = f"https://ci.ubports.com/job/ubuntu-touch-rootfs/job/{enc}/{ARTIFACT_TAIL}"
    req = urllib.request.Request(artifact, method="HEAD")
    with urllib.request.urlopen(req, timeout=15) as head:
        if 200 <= head.status < 400:
            print(f"{rel}|{artifact}")
            return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
