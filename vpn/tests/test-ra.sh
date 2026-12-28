#!/usr/bin/env bash

# BEKOM-08: testy Remote Access VPN (REMOTE-01 <-> FW-EDGE wg-remote).
# Wymaga: make up oraz vpn/scripts/up.sh.
# Wyniki: evidence/bekom-08/

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
EVIDENCE="$ROOT/evidence/bekom-08"
KEYS="$ROOT/vpn/keys"
PROBE_SRC="$ROOT/network/tests/firewall/probe.py"
PROBE="/tmp/bekom-probe.py"

PROXY01="10.10.10.20"
REMOTE01="10.40.10.10"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

CONTAINERS=(fw-edge remote01 proxy01 web01 db01 jump01 pc01 app01 admin01 branch01)

for C in "${CONTAINERS[@]}"; do
    if [[ "$(docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null)" != "true" ]]; then
        echo "[ERROR] Kontener $C nie działa. Wykonaj make up i vpn/scripts/up.sh."
        exit 1
    fi
done

# shellcheck source=../scripts/lib-wg.sh
source "$ROOT/vpn/scripts/lib-wg.sh"

mkdir -p "$EVIDENCE"
exec > >(tee "$EVIDENCE/test-results.txt") 2>&1
TEE_PID=$!

PASSED=0
FAILED=0
TOTAL=0
SERVERS=()

CLIENT_PUB=$(pub "$KEYS/remote.key")

# Przywrócenie konfiguracji klienta i peera na EDGE po testach R06/R08.
restore() {
    docker exec remote01 ip addr del 10.40.10.99/32 dev wg0 >/dev/null 2>&1 || true
    docker exec remote01 ip route del 10.10.0.0/16 dev wg0 >/dev/null 2>&1 || true
    docker exec remote01 wg set wg0 peer "$EDGE_PUB" \
        allowed-ips 10.40.10.1/32,10.10.10.20/32 >/dev/null 2>&1 || true

    if ! docker exec fw-edge wg show wg-remote peers | grep -qF "$CLIENT_PUB"; then
        docker exec -i fw-edge wg set wg-remote peer "$CLIENT_PUB" \
            preshared-key /dev/stdin allowed-ips "$REMOTE01/32" \
            < "$KEYS/remote.psk"
        # Reset sesji klienta: nowy handshake przy następnym pakiecie.
        # Konfiguracja przechodzi przez potok, bez zapisu na dysku.
        docker exec remote01 bash -c 'wg setconf wg0 <(wg showconf wg0)'
    fi
}

cleanup() {
    restore
    for H in "${SERVERS[@]}"; do
        docker exec "$H" pkill -f "$PROBE" >/dev/null 2>&1 || true
    done
}
trap cleanup EXIT

result() {
    TOTAL=$((TOTAL + 1))
    if [[ "$1" == PASS ]]; then
        PASSED=$((PASSED + 1))
    else
        FAILED=$((FAILED + 1))
    fi
    printf '[%s] %s %s | %s\n' "$1" "$2" "$3" "$(date -Is)"
}

check() {
    local ID="$1" DESC="$2"
    shift 2
    if "$@" >/dev/null 2>&1; then
        result PASS "$ID" "$DESC"
    else
        result FAIL "$ID" "$DESC"
    fi
}

probe() {
    # probe ŹRÓDŁO CEL PORT [ADRES_ŹRÓDŁOWY]
    docker exec "$1" python3 "$PROBE" client tcp "$2" "$3" --timeout 2 \
        ${4:+--source "$4"}
}

serve() {
    local H="$1" PORT="$2"
    docker exec -d "$H" python3 "$PROBE" server --tcp "$PORT"
    SERVERS+=("$H")
    for _ in $(seq 1 20); do
        probe "$H" 127.0.0.1 "$PORT" >/dev/null 2>&1 && return 0
        sleep 0.2
    done
    echo "[WARN] $H: usługa testowa na TCP $PORT nie wystartowała."
    return 1
}

allow() {
    # allow ID OPIS ŹRÓDŁO CEL PORT [ADRES_ŹRÓDŁOWY]
    local OUT RC=0
    OUT=$(probe "$3" "$4" "$5" "${6:-}" 2>&1) || RC=$?
    if (( RC == 0 )); then
        result PASS "$1" "$2 [ALLOW: $OUT]"
    else
        result FAIL "$1" "$2 [oczekiwano ALLOW, wynik: $OUT]"
    fi
}

deny() {
    local OUT RC=0
    OUT=$(probe "$3" "$4" "$5" "${6:-}" 2>&1) || RC=$?
    if (( RC != 0 )); then
        result PASS "$1" "$2 [DROP: $OUT]"
    else
        result FAIL "$1" "$2 [oczekiwano DROP, wynik: $OUT]"
    fi
}

allow_retry() {
    # Jak allow, z ponowieniami (nowy handshake po przywróceniu peera).
    local OUT RC
    for _ in $(seq 1 10); do
        RC=0
        OUT=$(probe "$3" "$4" "$5" 2>&1) || RC=$?
        (( RC == 0 )) && break
        sleep 1
    done
    if (( RC == 0 )); then
        result PASS "$1" "$2 [ALLOW: $OUT]"
    else
        result FAIL "$1" "$2 [oczekiwano ALLOW, wynik: $OUT]"
    fi
}

has_addr() {
    docker exec "$1" ip -o -4 addr show dev "$2" | awk '{print $4}' | grep -Fx "$3"
}

handshake_recent() {
    local AGE
    AGE=$(handshake_age "$1" "$2") && [[ -n "$AGE" ]] && (( AGE < 180 ))
}

allowed_ips() {
    local GOT WANT
    GOT=$(docker exec "$1" wg show "$2" allowed-ips | cut -f2 | tr ' ' '\n' | sort | xargs)
    WANT=$(tr ' ' '\n' <<< "$3" | sort | xargs)
    [[ "$GOT" == "$WANT" ]]
}

no_default_via_tunnel() {
    # Split tunnel: brak trasy domyślnej przez wg0.
    ! docker exec remote01 ip route show default | grep -F "dev wg0"
}

keys_distinct() {
    local N
    N=$( {
        docker exec fw-edge wg show wg-branch public-key
        docker exec fw-edge wg show wg-cloud public-key
        docker exec fw-edge wg show wg-remote public-key
        docker exec fw-branch wg show wg0 public-key
        docker exec fw-cloud wg show wg0 public-key
        docker exec remote01 wg show wg0 public-key
    } | sort -u | wc -l)
    [[ "$N" == "6" ]]
}

no_private_key_on_disk() {
    # Klucz prywatny klienta nie jest zapisany w systemie plików kontenera.
    local KEY
    KEY=$(cat "$KEYS/remote.key")
    ! docker exec remote01 grep -rqsF "$KEY" /etc /root /tmp /home
}

host_fw() {
    local RULES
    RULES=$(docker exec remote01 nft list chain inet bekom_host input) &&
    grep -q 'policy drop;' <<< "$RULES"
}

peer_absent() {
    ! docker exec fw-edge wg show wg-remote peers | grep -qF "$CLIENT_PUB"
}

EDGE_PUB=$(pub "$KEYS/edge-remote.key")

echo "========================================"
echo "BEKOM-08 - Remote Access VPN"
echo "Start: $(date -Is)"
echo "========================================"

echo
echo "=== R01: Interfejsy i adresacja ==="

check R01 "FW-EDGE wg-remote = 10.40.10.1/24" has_addr fw-edge wg-remote 10.40.10.1/24
check R01 "REMOTE-01 wg0 = 10.40.10.10/32" has_addr remote01 wg0 10.40.10.10/32

echo
echo "=== R02: Handshake ==="

check R02 "FW-EDGE wg-remote: handshake < 180 s" handshake_recent fw-edge wg-remote
check R02 "REMOTE-01 wg0: handshake < 180 s" handshake_recent remote01 wg0

echo
echo "=== R03: AllowedIPs, split tunnel ==="

check R03 "FW-EDGE wg-remote AllowedIPs = 10.40.10.10/32" \
    allowed_ips fw-edge wg-remote "10.40.10.10/32"
check R03 "REMOTE-01 AllowedIPs = 10.40.10.1/32 10.10.10.20/32" \
    allowed_ips remote01 wg0 "10.40.10.1/32 10.10.10.20/32"
check R03 "REMOTE-01: brak trasy domyślnej przez tunel (split tunnel)" \
    no_default_via_tunnel

echo
echo "=== R04: Klucze i firewall klienta ==="

check R04 "6 różnych kluczy publicznych (indywidualne klucze)" keys_distinct
check R04 "Klucz prywatny klienta nie jest zapisany w kontenerze" no_private_key_on_disk
check R04 "REMOTE-01: firewall hosta, input policy DROP" host_fw

echo
echo "=== Usługi testowe (probe.py) ==="

for H in remote01 proxy01 web01 db01 jump01 pc01 app01 admin01 branch01; do
    docker cp "$PROBE_SRC" "$H:$PROBE" >/dev/null
done

serve proxy01 443
serve remote01 8443
serve remote01 2222
serve web01 443
serve db01 5432
serve jump01 22
serve branch01 8443

echo
echo "=== R05: Dozwolony dostęp (F03, F04) ==="

allow R05 "F03 REMOTE-01 -> PROXY-01 TCP 443" remote01 "$PROXY01" 443
allow R05 "F04 PROXY-01 -> REMOTE-01 TCP 8443" proxy01 "$REMOTE01" 8443

echo
echo "=== R06: Brak dostępu poza PROXY-01 (kontrola: usługa działa) ==="

allow R06 "kontrola: PC-01 -> WEB-01 TCP 443 (F07)" pc01 10.10.20.10 443
deny  R06 "REMOTE-01 -> WEB-01 TCP 443 (niebieski)" remote01 10.10.20.10 443
allow R06 "kontrola: APP-01 -> DB-01 TCP 5432 (F11)" app01 10.10.40.10 5432
deny  R06 "REMOTE-01 -> DB-01 TCP 5432 (czerwony)" remote01 10.10.40.10 5432
allow R06 "kontrola: ADMIN-01 -> JUMP-01 TCP 22 (F12)" admin01 10.10.50.10 22
deny  R06 "REMOTE-01 -> JUMP-01 TCP 22 (MGMT)" remote01 10.10.50.10 22
allow R06 "kontrola: PROXY-01 -> BRANCH-01 TCP 8443 (F04)" proxy01 10.20.10.10 8443
deny  R06 "REMOTE-01 -> BRANCH-01 TCP 8443 (zdalny -> Biuro 2)" remote01 10.20.10.10 8443

echo
echo "=== R07: Skradziony klucz / zmodyfikowany klient ==="

# Atakujący z kluczem użytkownika poszerza AllowedIPs i trasy po stronie
# klienta. Egzekwowanie po stronie EDGE (forward) nadal blokuje ruch.
docker exec remote01 wg set wg0 peer "$EDGE_PUB" \
    allowed-ips 10.40.10.1/32,10.10.10.20/32,10.10.0.0/16
docker exec remote01 ip route replace 10.10.0.0/16 dev wg0

deny R07 "Zmodyfikowany klient -> WEB-01 TCP 443 (blokada FW-EDGE)" remote01 10.10.20.10 443
deny R07 "Zmodyfikowany klient -> DB-01 TCP 5432 (blokada FW-EDGE)" remote01 10.10.40.10 5432
deny R07 "Zmodyfikowany klient -> JUMP-01 TCP 22 (blokada FW-EDGE)" remote01 10.10.50.10 22

# Podszycie się pod inny adres VPN: EDGE przyjmuje z tego klucza tylko
# 10.40.10.10/32 (cryptokey routing).
docker exec remote01 ip addr add 10.40.10.99/32 dev wg0
deny R07 "Źródło 10.40.10.99 -> PROXY-01 TCP 443 (AllowedIPs EDGE)" \
    remote01 "$PROXY01" 443 10.40.10.99

restore
allow R07 "Po przywróceniu: REMOTE-01 -> PROXY-01 TCP 443" remote01 "$PROXY01" 443

echo
echo "=== R08: Port poza zatwierdzoną usługą ==="

deny R08 "PROXY-01 -> REMOTE-01 TCP 2222 (tylko 8443)" proxy01 "$REMOTE01" 2222

echo
echo "=== R09: Odebranie dostępu (usunięcie peera) ==="

docker exec fw-edge wg set wg-remote peer "$CLIENT_PUB" remove
check R09 "Peer REMOTE-01 usunięty z FW-EDGE" peer_absent
deny  R09 "Po odebraniu: REMOTE-01 -> PROXY-01 TCP 443" remote01 "$PROXY01" 443

restore
allow_retry R09 "Po ponownym nadaniu: REMOTE-01 -> PROXY-01 TCP 443" remote01 "$PROXY01" 443

echo
echo "=== Stan tunelu (bez kluczy prywatnych) ==="

{
    echo "--- fw-edge wg-remote ---"
    docker exec fw-edge wg show wg-remote
    echo
    echo "--- remote01 wg0 ---"
    docker exec remote01 wg show wg0
} | tee "$EVIDENCE/wg-show.txt"

echo
echo "=== Liczniki ==="

docker exec fw-edge nft list chain inet bekom_filter drop_log | grep counter
docker exec remote01 nft list chain inet bekom_host input | grep counter

echo
echo "========================================"
echo "BEKOM-08 TEST RESULTS"
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $TOTAL"
echo "Koniec: $(date -Is)"
echo "========================================"

RC=0
(( FAILED == 0 )) || RC=1

cleanup
trap - EXIT
exec 1>&- 2>&-
wait "$TEE_PID"
exit "$RC"
