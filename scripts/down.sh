#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

cd "$ROOT"

echo "========================================"
echo "BEKOM - zatrzymywanie infrastruktury"
echo "========================================"

echo "=== Zatrzymywanie dodatkowych modułów ==="

HOOK_RC=0
"$ROOT/scripts/run-hooks.sh" pre-down || HOOK_RC=$?

echo "=== Zatrzymywanie kontenerów ==="

docker compose down --remove-orphans

echo "=== Usuwanie infrastruktury sieciowej ==="

"$ROOT/network/scripts/cleanup-network.sh"

echo "=== Weryfikacja ==="

ERRORS=$HOOK_RC

for BRIDGE in br-wan br-dmz br-core; do

    if ip link show "$BRIDGE" >/dev/null 2>&1; then
        echo "[ERROR] Nadal istnieje $BRIDGE"
        ERRORS=$((ERRORS + 1))
    else
        echo "[OK] $BRIDGE nie istnieje."
    fi

done

if [[ -n "$(docker compose ps -aq)" ]]; then
    echo "[ERROR] Pozostały kontenery projektu."
    ERRORS=$((ERRORS + 1))
else
    echo "[OK] Brak kontenerów projektu."
fi

if (( ERRORS > 0 )); then
    exit 1
fi

echo "[OK] Infrastruktura została zatrzymana."
