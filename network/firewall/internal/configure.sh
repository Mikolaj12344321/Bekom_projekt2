#!/usr/bin/env bash

set -euo pipefail

echo "=== Konfiguracja FW-INTERNAL ==="

# Weryfikacja interfejsów nadrzędnych.
for IFACE in dmz0 lan0; do
    if ! ip link show dev "$IFACE" >/dev/null 2>&1; then
        echo "[ERROR] Brak interfejsu $IFACE."
        exit 1
    fi
done

ip link set dev dmz0 up
ip link set dev lan0 up

ip addr replace 10.10.10.254/24 dev dmz0

# Tworzenie podinterfejsów VLAN.
for VLAN in 20 30 40 50 60; do

    IFACE="lan0.$VLAN"

    if ! ip link show dev "$IFACE" >/dev/null 2>&1; then
        ip link add link lan0 \
            name "$IFACE" type vlan id "$VLAN"
    fi

    ip addr replace "10.10.$VLAN.1/24" dev "$IFACE"

    ip link set dev "$IFACE" up

    echo "[OK] $IFACE: 10.10.$VLAN.1/24"

done

# Domyślna trasa przez FW-EDGE.
ip route replace default via 10.10.10.1 dev dmz0

# Włączenie routingu IPv4.

# Wyłączenie ICMP Redirect.

echo
echo "=== Interfejsy ==="
ip -br addr

echo
echo "=== Tablica routingu ==="
ip route

echo "[OK] FW-INTERNAL skonfigurowany."
