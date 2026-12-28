#!/usr/bin/env bash

# BEKOM-08: Remote Access VPN (A.SEC.2) - REMOTE-01 <-> FW-EDGE wg-remote.
# Kontrakt §7: wg-remote 10.40.10.1/24, UDP 51822, klient 10.40.10.10/32.
# Klient ma dostęp wyłącznie do PROXY-01 (split tunnel).

set -Eeuo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VPN="$ROOT/vpn"
KEYS="$VPN/keys"

EDGE_WAN="192.0.2.10"
EDGE_IF="wg-remote"
EDGE_IP="10.40.10.1/24"
PORT="51822"
CLIENT="remote01"
CLIENT_IF="wg0"
CLIENT_IP="10.40.10.10/32"
# Prefiksy dostępne przez tunel: adres EDGE i PROXY-01.
CLIENT_ROUTES="10.40.10.1/32 10.10.10.20/32"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

# shellcheck source=lib-wg.sh
source "$VPN/scripts/lib-wg.sh"

echo "=== BEKOM VPN: Remote Access (REMOTE-01) ==="

if docker exec fw-edge ip link show "$EDGE_IF" >/dev/null 2>&1; then
    echo "[ERROR] $EDGE_IF już istnieje na FW-EDGE."
    exit 1
fi

install -d -m 700 "$KEYS"

# Indywidualne klucze użytkownika i osobny klucz EDGE dla wg-remote.
gen "$KEYS/edge-remote.key" genkey
gen "$KEYS/remote.key" genkey
gen "$KEYS/remote.psk" genpsk

EDGE_PUB=$(pub "$KEYS/edge-remote.key")
CLIENT_PUB=$(pub "$KEYS/remote.key")

ALLOWED=""
for NET in $CLIENT_ROUTES; do
    ALLOWED="${ALLOWED:+$ALLOWED, }$NET"
done

# EDGE: klient bez stałego Endpoint (roaming); źródło tylko 10.40.10.10/32.
EDGE_CONF="[Interface]
PrivateKey = $(cat "$KEYS/edge-remote.key")
ListenPort = $PORT

[Peer]
PublicKey = $CLIENT_PUB
PresharedKey = $(cat "$KEYS/remote.psk")
AllowedIPs = ${CLIENT_IP%/*}/32"

# Klient: losowy port źródłowy, keepalive dla NAT po stronie użytkownika.
CLIENT_CONF="[Interface]
PrivateKey = $(cat "$KEYS/remote.key")

[Peer]
PublicKey = $EDGE_PUB
PresharedKey = $(cat "$KEYS/remote.psk")
AllowedIPs = $ALLOWED
Endpoint = $EDGE_WAN:$PORT
PersistentKeepalive = 25"

wg_iface fw-edge "$EDGE_IF" "$EDGE_IP" "$EDGE_CONF"
echo "[OK] FW-EDGE: $EDGE_IF $EDGE_IP"

wg_iface "$CLIENT" "$CLIENT_IF" "$CLIENT_IP" "$CLIENT_CONF"
for NET in $CLIENT_ROUTES; do
    docker exec "$CLIENT" ip route replace "$NET" dev "$CLIENT_IF"
done
echo "[OK] REMOTE-01: $CLIENT_IF $CLIENT_IP, trasy $CLIENT_ROUTES"

unset EDGE_CONF CLIENT_CONF

echo "=== REMOTE-01: firewall hosta ==="

docker exec -i "$CLIENT" nft -c -f - < "$VPN/remote/nftables.conf"
docker exec -i "$CLIENT" nft -f - < "$VPN/remote/nftables.conf"

RULES=$(docker exec "$CLIENT" nft list chain inet bekom_host input)
if ! grep -q 'policy drop;' <<< "$RULES"; then
    echo "[ERROR] REMOTE-01: brak polityki DROP w input."
    exit 1
fi
echo "[OK] REMOTE-01: firewall hosta załadowany."

echo "=== Oczekiwanie na handshake ==="

# Pierwszy pakiet w tunelu wyzwala handshake (keepalive po stronie klienta).
for _ in $(seq 1 10); do
    AGE=$(handshake_age fw-edge "$EDGE_IF" || true)
    [[ -n "$AGE" ]] && break
    sleep 1
done

if [[ -z "${AGE:-}" ]]; then
    echo "[ERROR] $EDGE_IF: brak handshake."
    exit 1
fi

echo "[OK] $EDGE_IF: handshake $AGE s temu"
echo "[OK] Remote Access VPN aktywny."
