#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIREWALL="$ROOT/network/firewall"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

echo "=== BEKOM: weryfikacja konfiguracji nftables ==="

for ROLE in edge internal; do

    FW="fw-$ROLE"
    CONFIG="$FIREWALL/$ROLE/nftables.conf"

    if [[ ! -f "$CONFIG" ]]; then
        echo "[ERROR] Brak pliku $CONFIG"
        exit 1
    fi

    if [[ "$(docker inspect -f '{{.State.Running}}' "$FW")" != "true" ]]; then
        echo "[ERROR] Kontener $FW nie działa."
        exit 1
    fi

    docker exec -i "$FW" nft -c -f - < "$CONFIG"

    echo "[OK] Poprawna konfiguracja: $FW"

done

echo "=== Ładowanie polityki bezpieczeństwa ==="

for ROLE in edge internal; do

    FW="fw-$ROLE"
    CONFIG="$FIREWALL/$ROLE/nftables.conf"

    docker exec -i "$FW" nft -f - < "$CONFIG"

    echo "[OK] Załadowano reguły: $FW"

done

echo "[OK] Polityka bezpieczeństwa została zastosowana."
