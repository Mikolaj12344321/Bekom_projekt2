#!/usr/bin/env bash

# BEKOM-06: zatrzymanie lokalizacji zdalnych.
# Usuwa wyłącznie kontenery projektu bekom-vpn oraz br-branch i br-cloud.

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VPN="$ROOT/vpn"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

cd "$ROOT"

echo "=== BEKOM VPN: zatrzymywanie ==="

# Interfejsy tunelowe na FW-EDGE (kontener modułu A) usuwamy jawnie,
# bo FW-EDGE działa dalej po zatrzymaniu modułu VPN.
if [[ "$(docker inspect -f '{{.State.Running}}' fw-edge 2>/dev/null)" == "true" ]]; then
    for IFACE in wg-branch wg-cloud wg-remote; do
        if docker exec fw-edge ip link show "$IFACE" >/dev/null 2>&1; then
            docker exec fw-edge ip link del dev "$IFACE"
            echo "[OK] FW-EDGE: usunięto $IFACE."
        fi
    done
fi

docker compose -f "$VPN/compose.yaml" down --remove-orphans

ERRORS=0

for BRIDGE in br-branch br-cloud; do

    if ! ip link show dev "$BRIDGE" >/dev/null 2>&1; then
        echo "[INFO] $BRIDGE nie istnieje."
        continue
    fi

    if [[ ! -d "/sys/class/net/$BRIDGE/bridge" ]] ||
       [[ "$(cat "/sys/class/net/$BRIDGE/ifalias")" != "BEKOM" ]]; then
        echo "[ERROR] $BRIDGE nie należy do projektu."
        ERRORS=$((ERRORS + 1))
        continue
    fi

    for PATH_PORT in "/sys/class/net/$BRIDGE/brif/"*; do

        [[ -e "$PATH_PORT" ]] || continue

        PORT=$(basename "$PATH_PORT")

        if [[ "$(cat "/sys/class/net/$PORT/ifalias")" != "BEKOM" ]]; then
            echo "[ERROR] Obcy port $PORT na $BRIDGE."
            ERRORS=$((ERRORS + 1))
            continue 2
        fi

        ip link del dev "$PORT"
        echo "[OK] Usunięto port $PORT."

    done

    ip link del dev "$BRIDGE"
    echo "[OK] Usunięto $BRIDGE."

done

# Porty WAN znikają razem z namespace kontenerów.
# Pozostałości (np. po przerwanym starcie) są usuwane jawnie.
for PORT in v-fwbranch-wan v-fwcloud-wan v-remote01; do
    if ip link show dev "$PORT" >/dev/null 2>&1 &&
       [[ "$(cat "/sys/class/net/$PORT/ifalias")" == "BEKOM" ]]; then
        ip link del dev "$PORT"
        echo "[OK] Usunięto port $PORT."
    fi
done

if [[ -n "$(docker compose -f "$VPN/compose.yaml" ps -aq)" ]]; then
    echo "[ERROR] Pozostały kontenery modułu VPN."
    ERRORS=$((ERRORS + 1))
fi

if (( ERRORS > 0 )); then
    exit 1
fi

echo "[OK] Moduł VPN zatrzymany."
