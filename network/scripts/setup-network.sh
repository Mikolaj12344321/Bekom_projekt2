#!/usr/bin/env bash

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "Uruchom skrypt z uprawnieniami root."
    exit 1
fi

create_bridge() {
    local name="$1"
    local filtering="$2"

    if ip link show dev "$name" >/dev/null 2>&1; then
        echo "[INFO] Interfejs $name już istnieje."

        if [[ ! -d "/sys/class/net/$name/bridge" ]]; then
            echo "[ERROR] $name nie jest Linux Bridge."
            exit 1
        fi

        if [[ "$(cat "/sys/class/net/$name/ifalias")" != "BEKOM" ]]; then
            echo "[ERROR] $name nie należy do projektu BEKOM."
            exit 1
        fi
    else
        ip link add name "$name" type bridge \
            vlan_filtering "$filtering" \
            vlan_default_pvid 0 \
            stp_state 0

        ip link set dev "$name" alias BEKOM

        echo "[OK] Utworzono $name."
    fi

    ip link set dev "$name" type bridge \
        vlan_filtering "$filtering" \
        vlan_default_pvid 0 \
        stp_state 0

    # Przełącznik działa wyłącznie w warstwie L2.
    sysctl -qw "net.ipv6.conf.${name}.disable_ipv6=1"

    ip link set dev "$name" up
}

echo "=== BEKOM: konfiguracja przełączników ==="

create_bridge br-wan 0
create_bridge br-dmz 1
create_bridge br-core 1

echo
echo "=== Stan przełączników ==="

ip -br link show type bridge

echo
echo "[OK] Konfiguracja zakończona."
