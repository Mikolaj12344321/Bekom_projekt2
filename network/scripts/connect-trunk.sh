#!/usr/bin/env bash

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

if [[ $# -lt 5 ]]; then
    echo "Użycie: $0 KONTENER BRIDGE PORT INTERFEJS VLAN..."
    exit 1
fi

CONTAINER="$1"
BRIDGE="$2"
PORT="$3"
IFACE="$4"

shift 4

VLANS=("$@")

# Weryfikacja przełącznika.
if [[ ! -d "/sys/class/net/$BRIDGE/bridge" ]]; then
    echo "[ERROR] Bridge $BRIDGE nie istnieje."
    exit 1
fi

if [[ "$(cat "/sys/class/net/$BRIDGE/ifalias")" != "BEKOM" ]]; then
    echo "[ERROR] Bridge nie należy do projektu BEKOM."
    exit 1
fi

if [[ "$BRIDGE" != "br-core" ]]; then
    echo "[ERROR] Trunk dozwolony wyłącznie na br-core."
    exit 1
fi

# Weryfikacja VLAN-ów.
for VLAN in "${VLANS[@]}"; do
    case "$VLAN" in
        20|30|40|50|60)
            ;;
        *)
            echo "[ERROR] Niedozwolony VLAN: $VLAN"
            exit 1
            ;;
    esac
done

# Pobranie PID kontenera.
PID=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")

if [[ "$PID" -le 0 ]]; then
    echo "[ERROR] Kontener nie działa."
    exit 1
fi

MODE=$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$CONTAINER")

if [[ "$MODE" != "none" ]]; then
    echo "[ERROR] Kontener musi używać network_mode: none."
    exit 1
fi

# Sprawdzenie konfliktów nazw.
if ip link show dev "$PORT" >/dev/null 2>&1; then
    echo "[ERROR] Port $PORT już istnieje."
    exit 1
fi

if nsenter -t "$PID" -n ip link show dev "$IFACE" >/dev/null 2>&1; then
    echo "[ERROR] Interfejs $IFACE już istnieje."
    exit 1
fi

PEER="bt$$"

echo "=== Konfiguracja trunk ==="
echo "Kontener: $CONTAINER"
echo "Bridge: $BRIDGE"
echo "Port: $PORT"
echo "Interfejs: $IFACE"
echo "VLAN-y: ${VLANS[*]}"

# Utworzenie pary veth.
ip link add "$PORT" type veth peer name "$PEER"

trap 'ip link del dev "$PORT" 2>/dev/null || true' ERR

ip link set dev "$PORT" alias BEKOM

# Podłączenie portu do przełącznika.
ip link set dev "$PORT" master "$BRIDGE"

# Konfiguracja dozwolonych VLAN-ów.
for VLAN in "${VLANS[@]}"; do
    bridge vlan add dev "$PORT" vid "$VLAN"
    echo "[OK] VLAN $VLAN dodany do trunku."
done

# Przeniesienie interfejsu do namespace kontenera.
ip link set dev "$PEER" netns "$PID"

nsenter -t "$PID" -n \
    ip link set dev "$PEER" name "$IFACE"

# Aktywacja interfejsów.
nsenter -t "$PID" -n ip link set dev lo up
nsenter -t "$PID" -n ip link set dev "$IFACE" up

ip link set dev "$PORT" up

trap - ERR

echo "[OK] Trunk skonfigurowany."
