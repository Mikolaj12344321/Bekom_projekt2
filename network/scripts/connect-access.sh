#!/usr/bin/env bash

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

# Sprawdzenie przełącznika.
if [[ ! -d "/sys/class/net/$BRIDGE/bridge" ]]; then
    echo "[ERROR] Nie istnieje bridge $BRIDGE."
    exit 1
fi

if [[ "$(cat "/sys/class/net/$BRIDGE/ifalias")" != "BEKOM" ]]; then
    echo "[ERROR] Bridge nie należy do projektu BEKOM."
    exit 1
fi

# Weryfikacja zgodności VLAN-u z architekturą.
case "$BRIDGE:$VLAN" in
    br-wan:0|br-dmz:10|br-core:20|br-core:30|\
    br-core:40|br-core:50|br-core:60)
        ;;
    *)
        echo "[ERROR] Niedozwolony VLAN dla $BRIDGE."
        exit 1
        ;;
esac

# Pobranie PID procesu kontenera.
PID=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")

if [[ "$PID" -le 0 ]]; then
    echo "[ERROR] Kontener $CONTAINER nie działa."
    exit 1
fi

# Kontener nie może korzystać ze stosu sieciowego hosta.
MODE=$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$CONTAINER")

if [[ "$MODE" != "none" ]]; then
    echo "[ERROR] Kontener musi używać network_mode: none."
    exit 1
fi

# Sprawdzenie, czy port nie istnieje.
if ip link show dev "$PORT" >/dev/null 2>&1; then
    echo "[ERROR] Port $PORT już istnieje."
    exit 1
fi

if nsenter -t "$PID" -n ip link show dev "$IFACE" >/dev/null 2>&1; then
    echo "[ERROR] Interfejs $IFACE już istnieje w kontenerze."
    exit 1
fi

# Tymczasowa nazwa drugiego końca pary veth.
PEER="bp$$"

echo "=== Podłączanie $CONTAINER ==="
echo "Bridge: $BRIDGE"
echo "VLAN: $VLAN"
echo "Adres: $ADDRESS"
echo "PID: $PID"

# Utworzenie pary veth.
ip link add "$PORT" type veth peer name "$PEER"

# W razie błędu usuń utworzoną parę veth.
trap 'ip link del dev "$PORT" 2>/dev/null || true' ERR

ip link set dev "$PORT" alias BEKOM

# Podłączenie pierwszego końca do przełącznika.
ip link set dev "$PORT" master "$BRIDGE"

# Konfiguracja portu access.
if [[ "$VLAN" != "0" ]]; then
    bridge vlan add dev "$PORT" vid "$VLAN" pvid untagged
fi

# Przeniesienie drugiego końca do namespace kontenera.
ip link set dev "$PEER" netns "$PID"

# Zmiana nazwy interfejsu wewnątrz kontenera.
nsenter -t "$PID" -n ip link set dev "$PEER" name "$IFACE"

# Konfiguracja adresacji.
nsenter -t "$PID" -n ip addr add "$ADDRESS" dev "$IFACE"

# Aktywacja interfejsów.
nsenter -t "$PID" -n ip link set dev lo up
nsenter -t "$PID" -n ip link set dev "$IFACE" up

ip link set dev "$PORT" up

# Opcjonalna brama domyślna.
if [[ -n "$GATEWAY" ]]; then
    nsenter -t "$PID" -n ip route replace default \
        via "$GATEWAY" dev "$IFACE"
fi

trap - ERR

echo "[OK] Podłączono $CONTAINER do $BRIDGE."
