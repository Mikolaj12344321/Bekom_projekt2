#!/usr/bin/env bash

# Port access na przełączniku lokalizacji zdalnej (br-branch, br-cloud).
# Logika jak w network/scripts/connect-access.sh, który dopuszcza
# wyłącznie przełączniki sieci lokalnej (br-wan, br-dmz, br-core).
# Podłączenie do br-wan realizuje skrypt modułu sieciowego.

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

if [[ $# -lt 6 || $# -gt 7 ]]; then
    echo "Użycie: $0 KONTENER BRIDGE VLAN PORT INTERFEJS IP [BRAMA]"
    exit 1
fi

CONTAINER="$1"
BRIDGE="$2"
VLAN="$3"
PORT="$4"
IFACE="$5"
ADDRESS="$6"
GATEWAY="${7:-}"

if [[ ! -d "/sys/class/net/$BRIDGE/bridge" ]]; then
    echo "[ERROR] Nie istnieje bridge $BRIDGE."
    exit 1
fi

if [[ "$(cat "/sys/class/net/$BRIDGE/ifalias")" != "BEKOM" ]]; then
    echo "[ERROR] Bridge nie należy do projektu BEKOM."
    exit 1
fi

# Każda lokalizacja ma własny przełącznik i jeden VLAN.
case "$BRIDGE:$VLAN" in
    br-branch:110|br-cloud:210)
        ;;
    *)
        echo "[ERROR] Niedozwolony VLAN $VLAN dla $BRIDGE."
        exit 1
        ;;
esac

PID=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")

if [[ "$PID" -le 0 ]]; then
    echo "[ERROR] Kontener $CONTAINER nie działa."
    exit 1
fi

MODE=$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$CONTAINER")

if [[ "$MODE" != "none" ]]; then
    echo "[ERROR] Kontener musi używać network_mode: none."
    exit 1
fi

if ip link show dev "$PORT" >/dev/null 2>&1; then
    echo "[ERROR] Port $PORT już istnieje."
    exit 1
fi

if nsenter -t "$PID" -n ip link show dev "$IFACE" >/dev/null 2>&1; then
    echo "[ERROR] Interfejs $IFACE już istnieje w kontenerze."
    exit 1
fi

PEER="vp$$"

echo "=== Podłączanie $CONTAINER ==="
echo "Bridge: $BRIDGE"
echo "VLAN: $VLAN"
echo "Adres: $ADDRESS"

ip link add "$PORT" type veth peer name "$PEER"

trap 'ip link del dev "$PORT" 2>/dev/null || true' ERR

ip link set dev "$PORT" alias BEKOM
ip link set dev "$PORT" master "$BRIDGE"

bridge vlan add dev "$PORT" vid "$VLAN" pvid untagged

ip link set dev "$PEER" netns "$PID"

nsenter -t "$PID" -n ip link set dev "$PEER" name "$IFACE"
nsenter -t "$PID" -n ip addr add "$ADDRESS" dev "$IFACE"
nsenter -t "$PID" -n ip link set dev lo up
nsenter -t "$PID" -n ip link set dev "$IFACE" up

ip link set dev "$PORT" up

if [[ -n "$GATEWAY" ]]; then
    nsenter -t "$PID" -n ip route replace default \
        via "$GATEWAY" dev "$IFACE"
fi

trap - ERR

echo "[OK] Podłączono $CONTAINER do $BRIDGE."
