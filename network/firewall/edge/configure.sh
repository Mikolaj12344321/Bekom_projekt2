#!/usr/bin/env bash

set -euo pipefail

echo "=== Konfiguracja FW-EDGE ==="

# Weryfikacja interfejsów.
for IFACE in wan0 dmz0; do
    if ! ip link show dev "$IFACE" >/dev/null 2>&1; then
        echo "[ERROR] Brak interfejsu $IFACE."
        exit 1
    fi
done

ip link set dev wan0 up
ip link set dev dmz0 up

ip addr replace 192.0.2.10/24 dev wan0
ip addr replace 10.10.10.1/24 dev dmz0

# Trasy do wewnętrznych stref.
for VLAN in 20 30 40 50 60; do

    ip route replace "10.10.$VLAN.0/24" \
        via 10.10.10.254 dev dmz0

    echo "[OK] Trasa do 10.10.$VLAN.0/24"

done

# Włączenie routingu IPv4.

# Wyłączenie ICMP Redirect.

echo
echo "=== Interfejsy ==="
ip -br addr

echo
echo "=== Tablica routingu ==="
ip route

echo "[OK] FW-EDGE skonfigurowany."
