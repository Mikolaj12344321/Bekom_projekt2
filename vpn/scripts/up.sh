#!/usr/bin/env bash

# BEKOM-06/07/08: lokalizacje zdalne, WAN, tunele site-to-site, Remote Access.
# Wymaga działającej infrastruktury lokalnej (make up): br-wan i FW-EDGE.

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VPN="$ROOT/vpn"
NETWORK="$ROOT/network/scripts"
CSV="$ROOT/docs/addressing.csv"
COMPOSE=(docker compose -f "$VPN/compose.yaml")

FIREWALLS=(fw-branch fw-cloud)
SITE_BRIDGES=(br-branch br-cloud)

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

cd "$ROOT"

ns() {
    local CONTAINER="$1"
    shift

    local PID
    PID=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")

    nsenter -t "$PID" -n "$@"
}

create_bridge() {
    local NAME="$1"

    ip link add name "$NAME" type bridge \
        vlan_filtering 1 \
        vlan_default_pvid 0 \
        stp_state 0

    ip link set dev "$NAME" alias BEKOM
    sysctl -qw "net.ipv6.conf.${NAME}.disable_ipv6=1"
    ip link set dev "$NAME" up

    echo "[OK] Utworzono $NAME."
}

echo "========================================"
echo "BEKOM VPN - lokalizacje zdalne i WAN"
echo "========================================"

echo "=== ETAP 1: Warunki wstępne ==="

if [[ ! -d /sys/class/net/br-wan/bridge ]] ||
   [[ "$(cat /sys/class/net/br-wan/ifalias)" != "BEKOM" ]]; then
    echo "[ERROR] Brak przełącznika br-wan. Najpierw wykonaj make up."
    exit 1
fi

if [[ "$(docker inspect -f '{{.State.Running}}' fw-edge 2>/dev/null)" != "true" ]]; then
    echo "[ERROR] FW-EDGE nie działa. Najpierw wykonaj make up."
    exit 1
fi

if [[ ! -f "$CSV" ]]; then
    echo "[ERROR] Brak pliku adresacji: $CSV"
    exit 1
fi

for BRIDGE in "${SITE_BRIDGES[@]}"; do
    if ip link show "$BRIDGE" >/dev/null 2>&1; then
        echo "[ERROR] Interfejs $BRIDGE już istnieje."
        echo "Najpierw wykonaj vpn/scripts/down.sh."
        exit 1
    fi
done

while IFS= read -r SERVICE; do
    if docker container inspect "$SERVICE" >/dev/null 2>&1; then
        echo "[ERROR] Kontener $SERVICE już istnieje."
        echo "Najpierw wykonaj vpn/scripts/down.sh."
        exit 1
    fi
done < <("${COMPOSE[@]}" config --services)

echo "[OK] Brak konfliktów."

rollback() {
    local RC=$?

    trap - ERR EXIT INT TERM

    echo
    echo "[ERROR] Uruchamianie modułu VPN nie powiodło się."
    echo "=== Wycofywanie zmian ==="

    "$VPN/scripts/down.sh" ||
        echo "[WARN] Sprzątanie wymaga ręcznej interwencji."

    exit "$RC"
}

trap rollback ERR
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'RC=$?; if (( RC != 0 )); then
    trap - EXIT
    "$VPN/scripts/down.sh" || true
fi' EXIT

echo "=== ETAP 2: Przełączniki lokalizacji ==="

for BRIDGE in "${SITE_BRIDGES[@]}"; do
    create_bridge "$BRIDGE"
done

echo "=== ETAP 3: Uruchamianie kontenerów ==="

# Obraz REMOTE-01 (klient WireGuard) budowany przy pierwszym uruchomieniu.
if ! docker image inspect bekom/vpn-remote:1.0 >/dev/null 2>&1; then
    "${COMPOSE[@]}" build remote01
fi

"${COMPOSE[@]}" up -d --no-build

for FW in "${FIREWALLS[@]}"; do
    ns "$FW" sysctl -qw net.ipv4.ip_forward=0
done

echo "=== ETAP 4: Podłączanie interfejsów ==="

COUNT=0

while IFS=, read -r HOST ZONE VLAN IFACE IP PREFIX GATEWAY; do

    GATEWAY="${GATEWAY%$'\r'}"

    [[ "$HOST" == "hostname" || -z "$HOST" ]] && continue

    case "$HOST" in
        FW-BRANCH|FW-CLOUD)
            CONTAINER="${HOST,,}"
            ;;
        BRANCH-01|CLOUD-01|REMOTE-01)
            CONTAINER="${HOST,,}"
            CONTAINER="${CONTAINER//-/}"
            ;;
        *)
            continue
            ;;
    esac

    # Port na hoście: v-<kontener> lub v-<firewall>-wan/-lan.
    if [[ "$HOST" == FW-* ]]; then
        PORT="v-${CONTAINER//-/}-${IFACE%%[0-9]*}"
    else
        PORT="v-$CONTAINER"
    fi

    case "$ZONE:$VLAN" in
        WAN:0)
            "$NETWORK/connect-access.sh" \
                "$CONTAINER" br-wan 0 "$PORT" "$IFACE" \
                "$IP/$PREFIX" ${GATEWAY:+"$GATEWAY"}
            ;;
        BRANCH:110)
            "$VPN/scripts/connect-site-access.sh" \
                "$CONTAINER" br-branch 110 "$PORT" "$IFACE" \
                "$IP/$PREFIX" ${GATEWAY:+"$GATEWAY"}
            ;;
        CLOUD:210)
            "$VPN/scripts/connect-site-access.sh" \
                "$CONTAINER" br-cloud 210 "$PORT" "$IFACE" \
                "$IP/$PREFIX" ${GATEWAY:+"$GATEWAY"}
            ;;
        *)
            # Interfejsy tunelowe (VPN-*, REMOTE) - BEKOM-07/08.
            echo "[SKIP] $HOST / $ZONE / $IFACE"
            continue
            ;;
    esac

    COUNT=$((COUNT + 1))

done < "$CSV"

if (( COUNT != 7 )); then
    echo "[ERROR] Oczekiwano 7 interfejsów, podłączono $COUNT."
    exit 1
fi

echo "[OK] Podłączono $COUNT interfejsów."

echo "=== ETAP 5: Polityka bezpieczeństwa firewalli ==="

for FW in "${FIREWALLS[@]}"; do

    ROLE="${FW#fw-}"
    CONFIG="$VPN/firewall/$ROLE/nftables.conf"

    ns "$FW" bash -c '
        set -e
        for CONF in /proc/sys/net/ipv4/conf/*; do
            echo 0 > "$CONF/send_redirects"
            echo 0 > "$CONF/accept_redirects"
        done
    '

    docker exec -i "$FW" nft -c -f - < "$CONFIG"
    docker exec -i "$FW" nft -f - < "$CONFIG"

    # Wynik zapisywany do zmiennej: grep -q w potoku z pipefail
    # kończy się przed docker exec, który dostaje SIGPIPE (fałszywy błąd).
    for CHAIN in input output forward; do
        RULES=$(docker exec "$FW" nft list chain inet bekom_filter "$CHAIN")
        if ! grep -q 'policy drop;' <<< "$RULES"; then
            echo "[ERROR] $FW: brak polityki DROP w $CHAIN."
            exit 1
        fi
    done

    echo "[OK] $FW: załadowano reguły ($CONFIG)."

done

echo "=== ETAP 6: Włączanie routingu ==="

for FW in "${FIREWALLS[@]}"; do
    ns "$FW" sysctl -qw net.ipv4.ip_forward=1
    # Zmiana ip_forward resetuje część parametrów IPv4.
    ns "$FW" bash -ec '
        for CONF in /proc/sys/net/ipv4/conf/*; do
            echo 0 > "$CONF/send_redirects"
            echo 0 > "$CONF/accept_redirects"
        done
    '
    echo "[OK] $FW: IP forwarding = 1"
done

echo "=== ETAP 7: Tunele site-to-site (BEKOM-07) ==="

"$VPN/scripts/s2s-up.sh"

echo "=== ETAP 8: Remote Access VPN (BEKOM-08) ==="

"$VPN/scripts/ra-up.sh"

trap - ERR EXIT INT TERM

"${COMPOSE[@]}" ps

echo
echo "========================================"
echo "[OK] Lokalizacje zdalne uruchomione."
echo "Testy: sudo ./vpn/tests/test-sites.sh"
echo "       sudo ./vpn/tests/test-s2s.sh"
echo "       sudo ./vpn/tests/test-ra.sh"
echo "========================================"
