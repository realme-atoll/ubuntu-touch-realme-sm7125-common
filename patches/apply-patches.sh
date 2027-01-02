#!/usr/bin/env bash
# Idempotently apply (or revert) SM7125 Halium 11.0 source patches.
# Usage: apply-patches.sh [tree_root] [--group <name>] [--only <name>] [--revert]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE_ROOT=""
GROUP=""
ONLY=""
REVERT=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --group)
            [[ $# -ge 2 ]] || { echo "ERROR: --group requires a value." >&2; exit 1; }
            GROUP="$2"
            shift 2
            ;;
        --only)
            [[ $# -ge 2 ]] || { echo "ERROR: --only requires a value." >&2; exit 1; }
            ONLY="$2"
            shift 2
            ;;
        --revert)
            REVERT=1
            shift
            ;;
        -h|--help)
            echo "Usage: $0 [tree_root] [--group <name>] [--only <patch-filename>] [--revert]"
            exit 0
            ;;
        *)
            [[ -z "$TREE_ROOT" ]] || { echo "ERROR: Unexpected argument '$1'" >&2; exit 1; }
            TREE_ROOT="$1"
            shift
            ;;
    esac
done

TREE_ROOT="${TREE_ROOT:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

if [[ ! -d "$TREE_ROOT/art" || ! -d "$TREE_ROOT/frameworks/av" ]]; then
    echo "[sm7125-common] Skipping patches: '$TREE_ROOT' does not look like a Halium 11.0 source root."
    exit 0
fi

cd "$TREE_ROOT"

shopt -s nullglob
patches=()
# Ubuntu userspace patches apply to separate, pinned upstream checkouts.
if [[ "$GROUP" == ubuntu-touch ]]; then
    echo "Ubuntu Touch patches are applied by build.sh during --rootfs-only." >&2
    exit 1
elif [[ -n "$GROUP" ]]; then
    [[ -d "$SCRIPT_DIR/$GROUP" ]] || { echo ">>> [PATCH] ERROR: Unknown patch group '$GROUP'" >&2; exit 1; }
    patches=("$SCRIPT_DIR/$GROUP"/*.patch)
else
    patches=("$SCRIPT_DIR"/*.patch)
fi

if [[ -n "$ONLY" ]]; then
    filtered=()
    for p in "${patches[@]}"; do
        [[ "$(basename "$p")" == *"$ONLY"* ]] && filtered+=("$p")
    done
    patches=("${filtered[@]}")
fi

if [[ ${#patches[@]} -eq 0 ]]; then
    echo ">>> [PATCH] No matching patches found."
    exit 0
fi

total="${#patches[@]}"
if [[ "$REVERT" -eq 1 ]]; then
    idx=0
    for (( i=total-1; i>=0; i-- )); do
        idx=$((idx + 1))
        p="${patches[$i]}"
        name="$(basename "$p")"
        if patch -p1 -R --dry-run -s -f -i "$p" >/dev/null 2>&1; then
            if patch -p1 -R -s -f -i "$p"; then
                echo ">>> [PATCH] Reverted (${idx}/${total}): $name"
            else
                echo ">>> [PATCH] Failed (${idx}/${total}): $name" >&2
                exit 1
            fi
        else
            echo ">>> [PATCH] Already reverted (${idx}/${total}): $name"
        fi
    done
    exit 0
fi

idx=0
for p in "${patches[@]}"; do
    idx=$((idx + 1))
    name="$(basename "$p")"
    if patch -p1 -R --dry-run -s -f -i "$p" >/dev/null 2>&1; then
        echo ">>> [PATCH] Already applied (${idx}/${total}): $name"
    elif patch -p1 --dry-run -s -f -i "$p" >/dev/null 2>&1; then
        if patch -p1 -N -s -f -i "$p"; then
            echo ">>> [PATCH] Applied (${idx}/${total}): $name"
        else
            echo ">>> [PATCH] Failed (${idx}/${total}): $name" >&2
            exit 1
        fi
    else
        echo ">>> [PATCH] Failed (${idx}/${total}): $name" >&2
        exit 1
    fi
done
