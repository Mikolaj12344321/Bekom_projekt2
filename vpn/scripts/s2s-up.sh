#!/usr/bin/env bash

# BEKOM-07: tunele WireGuard site-to-site (hub-and-spoke).
# FW-EDGE (hub) <-> FW-BRANCH, FW-EDGE (hub) <-> FW-CLOUD.
# Parametry: vpn/tunnels.csv. Klucze: vpn/keys/ (poza repozytorium).

set -Eeuo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VPN="$ROOT/vpn"
TUNNELS="$VPN/tunnels.csv"
KEYS="$VPN/keys"
EDGE_WAN="192.0.2.10"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

# Generowanie klucza w kontenerze firewalla: host nie wymaga wireguard-tools.
gen() {
    local FILE="$1" CMD="$2"

    if [[ -s "$FILE" ]]; then
        return 0
    fi

    docker exec fw-edge wg "$CMD" > "$FILE"
    chmod 600 "$FILE"
}

pub() {
    docker exec -i fw-edge wg pubkey < "$1"
}

# Konfiguracja interfejsu WireGuard w kontenerze.
# Klucze trafiają do jądra przez stdin (wg setconf), bez zapisu w kontenerze.
wg_iface() {
    local FW="$1" IFACE="$2" ADDRESS="$3" CONF="$4"

    docker exec "$FW" ip link add dev "$IFACE" type wireguard
    printf '%s\n' "$CONF" |
        docker exec -i "$FW" wg setconf "$IFACE" /dev/stdin
    docker exec "$FW" ip addr add "$ADDRESS" dev "$IFACE"
    docker exec "$FW" ip link set dev "$IFACE" up
}

echo "=== BEKOM VPN: tunele site-to-site ==="

if [[ "$(docker inspect -f '{{.State.Running}}' fw-edge 2>/dev/null)" != "true" ]]; then
    echo "[ERROR] FW-EDGE nie działa."
    exit 1
fi

install -d -m 700 "$KEYS"

while IFS=, read -r NAME EDGE_IF EDGE_IP PORT PEER_FW PEER_IF PEER_IP \
                    PEER_WAN PEER_LAN PEER_ROUTES; do

    PEER_ROUTES="${PEER_ROUTES%$'\r'}"
    [[ "$NAME" == "name" || -z "$NAME" ]] && continue

    echo
    echo "--- Tunel $NAME: FW-EDGE $EDGE_IF <-> ${PEER_FW^^} $PEER_IF ---"

    if docker exec fw-edge ip link show "$EDGE_IF" >/dev/null 2>&1; then
        echo "[ERROR] $EDGE_IF już istnieje na FW-EDGE."
        exit 1
    fi

    # Osobna para kluczy dla każdego końca każdego tunelu + PSK tunelu.
    gen "$KEYS/edge-$NAME.key" genkey
    gen "$KEYS/$NAME.key" genkey
    gen "$KEYS/$NAME.psk" genpsk

    EDGE_PUB=$(pub "$KEYS/edge-$NAME.key")
    PEER_PUB=$(pub "$KEYS/$NAME.key")

    EDGE_TUN="${EDGE_IP%/*}"
    PEER_TUN="${PEER_IP%/*}"

    # Hub: peer może nadawać tylko z adresu tunelowego i swojego LAN.
    EDGE_CONF="[Interface]
PrivateKey = $(cat "$KEYS/edge-$NAME.key")
ListenPort = $PORT

[Peer]
PublicKey = $PEER_PUB
PresharedKey = $(cat "$KEYS/$NAME.psk")
AllowedIPs = $PEER_TUN/32, $PEER_LAN
Endpoint = $PEER_WAN:$PORT"

    # Spoke: tylko adres tunelowy EDGE, strefa żółta i MGMT.
    ALLOWED="$EDGE_TUN/32"
    for NET in $PEER_ROUTES; do
        ALLOWED="$ALLOWED, $NET"
    done

    PEER_CONF="[Interface]
PrivateKey = $(cat "$KEYS/$NAME.key")
ListenPort = $PORT

[Peer]
PublicKey = $EDGE_PUB
PresharedKey = $(cat "$KEYS/$NAME.psk")
AllowedIPs = $ALLOWED
Endpoint = $EDGE_WAN:$PORT
PersistentKeepalive = 25"

    wg_iface fw-edge "$EDGE_IF" "$EDGE_IP" "$EDGE_CONF"
    docker exec fw-edge ip route replace "$PEER_LAN" dev "$EDGE_IF"
    echo "[OK] FW-EDGE: $EDGE_IF $EDGE_IP, trasa $PEER_LAN"

    wg_iface "$PEER_FW" "$PEER_IF" "$PEER_IP" "$PEER_CONF"
    for NET in $PEER_ROUTES; do
        docker exec "$PEER_FW" ip route replace "$NET" dev "$PEER_IF"
    done
    echo "[OK] ${PEER_FW^^}: $PEER_IF $PEER_IP, trasy $PEER_ROUTES"

    unset EDGE_CONF PEER_CONF

done < "$TUNNELS"

echo
echo "=== Oczekiwanie na handshake ==="

for _ in $(seq 1 10); do
    READY=1
    while IFS=, read -r NAME EDGE_IF _; do
        [[ "$NAME" == "name" || -z "$NAME" ]] && continue
        HS=$(docker exec fw-edge wg show "$EDGE_IF" latest-handshakes | awk '{print $2}')
        [[ -n "$HS" && "$HS" != "0" ]] || READY=0
    done < "$TUNNELS"
    (( READY )) && break
    sleep 1
done

while IFS=, read -r NAME EDGE_IF _; do
    [[ "$NAME" == "name" || -z "$NAME" ]] && continue
    HS=$(docker exec fw-edge wg show "$EDGE_IF" latest-handshakes | awk '{print $2}')
    if [[ -n "$HS" && "$HS" != "0" ]]; then
        echo "[OK] $EDGE_IF: handshake $(( $(date +%s) - HS )) s temu"
    else
        echo "[ERROR] $EDGE_IF: brak handshake."
        exit 1
    fi
done < "$TUNNELS"

echo "[OK] Tunele site-to-site aktywne."
