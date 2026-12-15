#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

PHASE="${1:-}"

case "$PHASE" in
    post-network|pre-down)
        ;;
    *)
        echo "Użycie: $0 {post-network|pre-down}"
        exit 1
        ;;
esac

DIRECTORY="$ROOT/scripts/hooks/$PHASE"

cd "$ROOT"

shopt -s nullglob
export LC_ALL=C

HOOKS=("$DIRECTORY"/*.sh)

echo "=== Hooki: $PHASE ==="

if (( ${#HOOKS[@]} == 0 )); then
    echo "[OK] Brak dodatkowych modułów."
    exit 0
fi

FAILED=0

for HOOK in "${HOOKS[@]}"; do

    echo "[RUN] $(basename "$HOOK")"

    if bash "$HOOK"; then
        echo "[OK] $(basename "$HOOK")"
    else
        echo "[ERROR] $(basename "$HOOK")"
        FAILED=1

        if [[ "$PHASE" == "post-network" ]]; then
            exit 1
        fi
    fi

done

exit "$FAILED"
