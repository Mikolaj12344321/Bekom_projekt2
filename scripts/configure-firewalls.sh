#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NETWORK="$ROOT/network/scripts"
FIREWALL="$ROOT/network/firewall"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

echo "=== Konfiguracja firewalli ==="

for FW in fw-edge fw-internal; do
    PID=$(docker inspect -f '{{.State.Pid}}' "$FW")

    if (( PID <= 0 )); then
        echo "[ERROR] Firewall $FW nie działa."
        exit 1
    fi

    nsenter -t "$PID" -n sysctl -qw net.ipv4.ip_forward=0
done

echo "=== Podłączanie FW-EDGE ==="

"$NETWORK/connect-access.sh" \
    fw-edge br-wan 0 v-edge-wan wan0 192.0.2.10/24

"$NETWORK/connect-access.sh" \
    fw-edge br-dmz 10 v-edge-dmz dmz0 10.10.10.1/24

echo "=== Podłączanie FW-INTERNAL ==="

"$NETWORK/connect-access.sh" \
    fw-internal br-dmz 10 v-int-dmz dmz0 10.10.10.254/24

"$NETWORK/connect-trunk.sh" \
    fw-internal br-core v-int-core lan0 20 30 40 50 60

echo "=== Konfiguracja adresacji i routingu ==="

docker exec -i fw-edge bash -s \
    < "$FIREWALL/edge/configure.sh"

docker exec -i fw-internal bash -s \
    < "$FIREWALL/internal/configure.sh"

for FW in fw-edge fw-internal; do

    PID=$(docker inspect -f '{{.State.Pid}}' "$FW")

    nsenter -t "$PID" -n bash -c '
        set -e
        for CONF in /proc/sys/net/ipv4/conf/*; do
            echo 0 > "$CONF/send_redirects"
            echo 0 > "$CONF/accept_redirects"
        done
    '

    nsenter -t "$PID" -n sysctl -qw net.ipv4.ip_forward=0

done

echo "[OK] Firewalle skonfigurowane."
echo "[OK] IP forwarding pozostaje wyłączony."
