#!/usr/bin/env bash

# Wspólne funkcje WireGuard modułu VPN (BEKOM-07/08).
# Plik dołączany przez source; wymaga zmiennej KEYS.

# Generowanie klucza w kontenerze FW-EDGE: host nie wymaga wireguard-tools.
# gen PLIK genkey|genpsk - nie nadpisuje istniejącego klucza.
gen() {
    local FILE="$1" CMD="$2"

    if [[ -s "$FILE" ]]; then
        return 0
    fi

    ( umask 077; docker exec fw-edge wg "$CMD" > "$FILE" )
    chmod 600 "$FILE"
}

# pub PLIK_KLUCZA_PRYWATNEGO -> klucz publiczny
pub() {
    docker exec -i fw-edge wg pubkey < "$1"
}

# Konfiguracja interfejsu WireGuard w kontenerze.
# Klucze trafiają do jądra przez stdin (wg setconf), bez zapisu w kontenerze.
# wg_iface KONTENER INTERFEJS ADRES KONFIGURACJA
wg_iface() {
    local FW="$1" IFACE="$2" ADDRESS="$3" CONF="$4"

    docker exec "$FW" ip link add dev "$IFACE" type wireguard
    printf '%s\n' "$CONF" |
        docker exec -i "$FW" wg setconf "$IFACE" /dev/stdin
    docker exec "$FW" ip addr add "$ADDRESS" dev "$IFACE"
    docker exec "$FW" ip link set dev "$IFACE" up
}

# handshake_age KONTENER INTERFEJS -> sekundy od ostatniego handshake
# (pusty wynik, gdy handshake nie nastąpił)
handshake_age() {
    local HS
    HS=$(docker exec "$1" wg show "$2" latest-handshakes | awk '{print $2}' | head -n1)
    [[ -n "$HS" && "$HS" != "0" ]] && echo $(( $(date +%s) - HS ))
}
