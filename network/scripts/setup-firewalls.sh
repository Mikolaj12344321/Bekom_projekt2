#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPTS="$ROOT/network/scripts"
FIREWALL="$ROOT/network/firewall"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

echo "=== Tworzenie infrastruktury L2 ==="

"$SCRIPTS/setup-network.sh"

echo "=== Uruchamianie firewalli ==="

docker compose -f "$FIREWALL/compose.yaml" up -d --build

echo "=== Podłączanie FW-EDGE ==="

"$SCRIPTS/connect-access.sh" \
    fw-edge br-wan 0 \
    v-edge-wan wan0 \
    192.0.2.10/24

"$SCRIPTS/connect-access.sh" \
    fw-edge br-dmz 10 \
    v-edge-dmz dmz0 \
    10.10.10.1/24

echo "=== Podłączanie FW-INTERNAL ==="

"$SCRIPTS/connect-access.sh" \
    fw-internal br-dmz 10 \
    v-int-dmz dmz0 \
    10.10.10.254/24

"$SCRIPTS/connect-trunk.sh" \
    fw-internal br-core \
    v-int-core lan0 \
    20 30 40 50 60

echo "=== Konfiguracja FW-INTERNAL ==="

docker exec -i fw-internal bash -s \
    < "$FIREWALL/internal/configure.sh"

echo "=== Konfiguracja FW-EDGE ==="

docker exec -i fw-edge bash -s \
    < "$FIREWALL/edge/configure.sh"

echo "=== Konfiguracja parametrów jądra ==="

for FW in fw-edge fw-internal; do

    PID=$(docker inspect -f '{{.State.Pid}}' "$FW")

    if [[ "$PID" -le 0 ]]; then
        echo "[ERROR] Kontener $FW nie działa."
        exit 1
    fi

    nsenter -t "$PID" -n \
        sysctl -qw net.ipv4.ip_forward=1

    nsenter -t "$PID" -n bash -c '
        set -e

        for CONF in /proc/sys/net/ipv4/conf/*; do
            echo 0 > "$CONF/send_redirects"
            echo 0 > "$CONF/accept_redirects"
        done
    '

    echo "[OK] Parametry jądra: $FW"

    nsenter -t "$PID" -n \
        sysctl net.ipv4.ip_forward

done

echo "[OK] Oba firewalle skonfigurowane."
