#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$ROOT"

echo "========================================"
echo "BEKOM - STATUS"
echo "========================================"

echo
echo "=== Kontenery ==="

docker compose ps -a
docker compose -f vpn/compose.yaml ps -a

echo
echo "=== Przełączniki ==="

for BRIDGE in br-wan br-dmz br-core br-branch br-cloud; do

    if ip link show "$BRIDGE" >/dev/null 2>&1; then

        ip -br link show "$BRIDGE"

        echo "Porty:"

        ls -1 "/sys/class/net/$BRIDGE/brif"

    else

        echo "$BRIDGE: nie istnieje"

    fi

done

echo
echo "=== VLAN ==="

bridge vlan show

for FW in fw-edge fw-internal fw-branch fw-cloud; do

    if [[ "$(docker inspect -f '{{.State.Running}}' "$FW" 2>/dev/null || true)" != "true" ]]; then
        continue
    fi

    echo
    echo "=== $FW: interfejsy ==="

    docker exec "$FW" ip -br addr

    echo
    echo "=== $FW: routing ==="

    docker exec "$FW" ip route

    echo
    echo "=== $FW: IP forwarding ==="

    docker exec "$FW" sysctl net.ipv4.ip_forward

    echo
    echo "=== $FW: liczniki ALLOW ==="

    docker exec "$FW" \
        nft list chain inet bekom_filter allow_log

    echo
    echo "=== $FW: liczniki DROP ==="

    docker exec "$FW" \
        nft list chain inet bekom_filter drop_log

done
