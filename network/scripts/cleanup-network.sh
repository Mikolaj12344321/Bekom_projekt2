#!/usr/bin/env bash

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

echo "=== BEKOM: usuwanie infrastruktury ==="

for BRIDGE in br-core br-dmz br-wan; do

    if ! ip link show dev "$BRIDGE" >/dev/null 2>&1; then
        echo "[INFO] $BRIDGE nie istnieje."
        continue
    fi

    if [[ ! -d "/sys/class/net/$BRIDGE/bridge" ]]; then
        echo "[ERROR] $BRIDGE nie jest Linux Bridge."
        exit 1
    fi

    if [[ "$(cat "/sys/class/net/$BRIDGE/ifalias")" != "BEKOM" ]]; then
        echo "[ERROR] $BRIDGE nie należy do projektu."
        exit 1
    fi

    # Sprawdzenie wszystkich portów przed usunięciem.
    for PATH_PORT in "/sys/class/net/$BRIDGE/brif/"*; do

        [[ -e "$PATH_PORT" ]] || continue

        PORT=$(basename "$PATH_PORT")

        if [[ "$(cat "/sys/class/net/$PORT/ifalias")" != "BEKOM" ]]; then
            echo "[ERROR] Obcy port $PORT na $BRIDGE."
            exit 1
        fi

    done

    # Usunięcie portów należących do projektu.
    for PATH_PORT in "/sys/class/net/$BRIDGE/brif/"*; do

        [[ -e "$PATH_PORT" ]] || continue

        PORT=$(basename "$PATH_PORT")

        ip link del dev "$PORT"

        echo "[OK] Usunięto port $PORT."

    done

    ip link del dev "$BRIDGE"

    echo "[OK] Usunięto $BRIDGE."

done

echo "[OK] Infrastruktura sieciowa usunięta."
