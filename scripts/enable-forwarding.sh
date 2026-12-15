#!/usr/bin/env bash

set -Eeuo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

echo "=== Weryfikacja polityki bezpieczeństwa ==="

for FW in fw-edge fw-internal; do

    for CHAIN in input output forward; do

        RULES=$(docker exec "$FW" \
            nft list chain inet bekom_filter "$CHAIN")

        if ! grep -q 'policy drop;' <<< "$RULES"; then
            echo "[ERROR] $FW: brak polityki DROP w $CHAIN."
            exit 1
        fi

    done

    echo "[OK] $FW posiada wymaganą politykę DROP."

done

echo "=== Włączanie IP forwarding ==="

for FW in fw-edge fw-internal; do

    PID=$(docker inspect -f '{{.State.Pid}}' "$FW")

    nsenter -t "$PID" -n sysctl -qw net.ipv4.ip_forward=1

    echo "[OK] $FW: IP forwarding = 1"

done
