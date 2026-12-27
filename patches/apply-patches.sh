#!/usr/bin/env bash
# Idempotently apply SM7125 Halium 11.0 source patches to the AOSP/Halium root.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE_ROOT="${1:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

if [[ ! -d "$TREE_ROOT/art" || ! -d "$TREE_ROOT/frameworks/av" ]]; then
    echo "[sm7125-common] Skipping patches: '$TREE_ROOT' does not look like a Halium 11.0 source root."
    exit 0
fi

cd "$TREE_ROOT"

shopt -s nullglob
patches=("$SCRIPT_DIR"/*.patch)
if [[ ${#patches[@]} -eq 0 ]]; then
    echo "[sm7125-common] No patches found in $SCRIPT_DIR"
    exit 0
fi

for p in "${patches[@]}"; do
    name="$(basename "$p")"
    if patch -p1 -R --dry-run -s -f -i "$p" >/dev/null 2>&1; then
        echo "[sm7125-common] Already applied: $name"
    elif patch -p1 --dry-run -s -f -i "$p" >/dev/null 2>&1; then
        echo "[sm7125-common] Applying: $name"
        patch -p1 -N -s -f -i "$p"
    else
        echo "[sm7125-common] ERROR: Failed to apply $name cleanly at $TREE_ROOT" >&2
        exit 1
    fi
done

echo "[sm7125-common] All patches verified."
