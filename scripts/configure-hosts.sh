#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NETWORK="$ROOT/network/scripts"
CSV="$ROOT/docs/addressing.csv"

trap 'echo "[ERROR] Linia $LINENO: $BASH_COMMAND" >&2' ERR

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

if [[ ! -f "$CSV" ]]; then
    echo "[ERROR] Brak pliku adresacji: $CSV"
    exit 1
fi

COUNT=0

echo "========================================"
echo "BEKOM - konfiguracja hostów lokalnych"
echo "========================================"

while IFS=, read -r HOST ZONE VLAN IFACE IP PREFIX GATEWAY; do

    GATEWAY="${GATEWAY%$'\r'}"

    # Pominięcie nagłówka i pustych linii
    [[ "$HOST" == "hostname" || -z "$HOST" ]] && continue

    # Firewalle są konfigurowane osobnym skryptem
    [[ "$HOST" == FW-* ]] && continue

    # Wybór przełącznika na podstawie strefy i VLAN
    case "$ZONE:$VLAN" in
        YELLOW:10)
            BRIDGE="br-dmz"
            ;;
        BLUE:20|GREEN:30|RED:40|MGMT:50|SOC:60)
            BRIDGE="br-core"
            ;;
        *)
            echo "[SKIP] $HOST / $ZONE"
            continue
            ;;
    esac

    CONTAINER="${HOST,,}"
    CONTAINER="${CONTAINER//-/}"
    PORT="v-$CONTAINER"

    PID=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")

    if (( PID <= 0 )); then
        echo "[ERROR] Kontener $CONTAINER nie działa."
        exit 1
    fi

    echo
    echo "=== $HOST ==="
    echo "Kontener: $CONTAINER"
    echo "Strefa:   $ZONE"
    echo "Bridge:   $BRIDGE"
    echo "VLAN:     $VLAN"
    echo "Adres:    $IP/$PREFIX"
    echo "Brama:    $GATEWAY"

    "$NETWORK/connect-access.sh" \
        "$CONTAINER" \
        "$BRIDGE" \
        "$VLAN" \
        "$PORT" \
        "$IFACE" \
        "$IP/$PREFIX" \
        "$GATEWAY"

    # Hosty YELLOW korzystają z FW-INTERNAL
    # w komunikacji z wewnętrznymi podsieciami.
    if [[ "$ZONE" == "YELLOW" ]]; then

        nsenter -t "$PID" -n ip route replace \
            10.10.0.0/16 via 10.10.10.254 dev "$IFACE"

        echo "[OK] Dodano trasę do sieci wewnętrznych."

    fi

    COUNT=$((COUNT + 1))

done < "$CSV"

echo
echo "========================================"
echo "Skonfigurowane hosty: $COUNT"

if (( COUNT != 16 )); then
    echo "[ERROR] Oczekiwano 16 hostów lokalnych."
    exit 1
fi

echo "[OK] Konfiguracja hostów zakończona."
