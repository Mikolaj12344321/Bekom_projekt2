#!/usr/bin/env bash

# BEKOM-07: testy tuneli WireGuard site-to-site.
# Wymaga: make up oraz vpn/scripts/up.sh (tworzy tunele).
# Wyniki: evidence/bekom-07/

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
EVIDENCE="$ROOT/evidence/bekom-07"
PROBE_SRC="$ROOT/network/tests/firewall/probe.py"
PROBE="/tmp/bekom-probe.py"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

CONTAINERS=(fw-edge fw-branch fw-cloud branch01 cloud01
            proxy01 web01 db01 jump01 pc01 app01 admin01)

for C in "${CONTAINERS[@]}"; do
    if [[ "$(docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null)" != "true" ]]; then
        echo "[ERROR] Kontener $C nie działa. Wykonaj make up i vpn/scripts/up.sh."
        exit 1
    fi
done

mkdir -p "$EVIDENCE"
exec > >(tee "$EVIDENCE/test-results.txt") 2>&1
TEE_PID=$!

PASSED=0
FAILED=0
TOTAL=0
SERVERS=()

cleanup() {
    for H in "${SERVERS[@]}"; do
        docker exec "$H" pkill -f "$PROBE" >/dev/null 2>&1 || true
    done
    docker exec fw-branch pkill tcpdump >/dev/null 2>&1 || true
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
    # probe ŹRÓDŁO CEL PORT -> kod 0 = odpowiedź BEKOM-OK
    docker exec "$1" python3 "$PROBE" client tcp "$2" "$3" --timeout 2
}

serve() {
    # serve HOST PORT - testowa usługa TCP (probe.py modułu sieciowego)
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
    # allow ID OPIS ŹRÓDŁO CEL PORT
    local OUT RC=0
    OUT=$(probe "$3" "$4" "$5" 2>&1) || RC=$?
    if (( RC == 0 )); then
        result PASS "$1" "$2 [ALLOW: $OUT]"
    else
        result FAIL "$1" "$2 [oczekiwano ALLOW, wynik: $OUT]"
    fi
}

deny() {
    # deny ID OPIS ŹRÓDŁO CEL PORT
    local OUT RC=0
    OUT=$(probe "$3" "$4" "$5" 2>&1) || RC=$?
    if (( RC != 0 )); then
        result PASS "$1" "$2 [DROP: $OUT]"
    else
        result FAIL "$1" "$2 [oczekiwano DROP, wynik: $OUT]"
    fi
}

has_addr() {
    docker exec "$1" ip -o -4 addr show dev "$2" | awk '{print $4}' | grep -Fx "$3"
}

handshake_recent() {
    # handshake_recent FW IFACE - ostatni handshake < 180 s
    local HS
    HS=$(docker exec "$1" wg show "$2" latest-handshakes | awk '{print $2}')
    [[ -n "$HS" && "$HS" != "0" ]] && (( $(date +%s) - HS < 180 ))
}

allowed_ips() {
    # allowed_ips FW IFACE "OCZEKIWANE..." - dokładnie ten zbiór
    local GOT WANT
    GOT=$(docker exec "$1" wg show "$2" allowed-ips | cut -f2 | tr ' ' '\n' | sort | xargs)
    WANT=$(tr ' ' '\n' <<< "$3" | sort | xargs)
    [[ "$GOT" == "$WANT" ]]
}

route_dev() {
    docker exec "$1" ip route show "$2" | grep -F "dev $3"
}

keys_private() {
    local K="$ROOT/vpn/keys"
    [[ "$(stat -c %a "$K")" == "700" ]] || return 1
    for F in "$K"/*; do
        [[ "$(stat -c %a "$F")" == "600" ]] || return 1
    done
}

keys_ignored() {
    git -C "$ROOT" check-ignore -q vpn/keys/branch.key &&
    [[ -z "$(git -C "$ROOT" ls-files vpn/keys)" ]]
}

keys_distinct() {
    # 4 różne klucze publiczne: EDGE (2 interfejsy), BRANCH, CLOUD.
    local KEYS
    KEYS=$( {
        docker exec fw-edge wg show wg-branch public-key
        docker exec fw-edge wg show wg-cloud public-key
        docker exec fw-branch wg show wg0 public-key
        docker exec fw-cloud wg show wg0 public-key
    } | sort -u | wc -l)
    [[ "$KEYS" == "4" ]]
}

echo "========================================"
echo "BEKOM-07 - WireGuard site-to-site"
echo "Start: $(date -Is)"
echo "========================================"

echo
echo "=== T01: Interfejsy i adresacja tuneli ==="

check T01 "FW-EDGE wg-branch = 10.255.1.1/30" has_addr fw-edge wg-branch 10.255.1.1/30
check T01 "FW-EDGE wg-cloud = 10.255.2.1/30" has_addr fw-edge wg-cloud 10.255.2.1/30
check T01 "FW-BRANCH wg0 = 10.255.1.2/30" has_addr fw-branch wg0 10.255.1.2/30
check T01 "FW-CLOUD wg0 = 10.255.2.2/30" has_addr fw-cloud wg0 10.255.2.2/30

echo
echo "=== T02: Handshake ==="

check T02 "FW-EDGE wg-branch: handshake < 180 s" handshake_recent fw-edge wg-branch
check T02 "FW-EDGE wg-cloud: handshake < 180 s" handshake_recent fw-edge wg-cloud
check T02 "FW-BRANCH wg0: handshake < 180 s" handshake_recent fw-branch wg0
check T02 "FW-CLOUD wg0: handshake < 180 s" handshake_recent fw-cloud wg0

echo
echo "=== T03: AllowedIPs i routing ==="

check T03 "FW-EDGE wg-branch AllowedIPs = 10.255.1.2/32 10.20.10.0/24" \
    allowed_ips fw-edge wg-branch "10.255.1.2/32 10.20.10.0/24"
check T03 "FW-EDGE wg-cloud AllowedIPs = 10.255.2.2/32 10.30.10.0/24" \
    allowed_ips fw-edge wg-cloud "10.255.2.2/32 10.30.10.0/24"
check T03 "FW-BRANCH AllowedIPs = 10.255.1.1/32 10.10.10.0/24 10.10.50.0/24" \
    allowed_ips fw-branch wg0 "10.255.1.1/32 10.10.10.0/24 10.10.50.0/24"
check T03 "FW-CLOUD AllowedIPs = 10.255.2.1/32 10.10.10.0/24 10.10.50.0/24" \
    allowed_ips fw-cloud wg0 "10.255.2.1/32 10.10.10.0/24 10.10.50.0/24"
check T03 "FW-EDGE: 10.20.10.0/24 dev wg-branch" route_dev fw-edge 10.20.10.0/24 wg-branch
check T03 "FW-EDGE: 10.30.10.0/24 dev wg-cloud" route_dev fw-edge 10.30.10.0/24 wg-cloud
for FW in fw-branch fw-cloud; do
    check T03 "${FW^^}: 10.10.10.0/24 dev wg0" route_dev "$FW" 10.10.10.0/24 wg0
    check T03 "${FW^^}: 10.10.50.0/24 dev wg0" route_dev "$FW" 10.10.50.0/24 wg0
done

echo
echo "=== T04: Klucze ==="

check T04 "vpn/keys: katalog 700, pliki 600" keys_private
check T04 "vpn/keys poza repozytorium (.gitignore, brak w indeksie)" keys_ignored
check T04 "Osobne klucze: 4 różne klucze publiczne" keys_distinct

echo
echo "=== Usługi testowe (probe.py) ==="

for H in branch01 cloud01 proxy01 web01 db01 jump01 pc01 app01 admin01; do
    docker cp "$PROBE_SRC" "$H:$PROBE" >/dev/null
done

serve proxy01 443
serve branch01 8443
serve cloud01 8443
serve web01 443
serve db01 5432
serve jump01 22

echo
echo "=== T05: Ruch dozwolony przez tunel (F03, F04) ==="

# PCAP: WAN FW-BRANCH (host) i wnętrze tunelu (wg0 FW-BRANCH) podczas F03.
timeout 8 tcpdump -i v-fwbranch-wan -nn -U -w "$EVIDENCE/wan-branch.pcap" \
    >/dev/null 2>&1 &
TCPDUMP_WAN=$!
docker exec -d fw-branch timeout 8 tcpdump -i wg0 -nn -U -w /tmp/wg0-branch.pcap
sleep 1.5

allow T05 "F03 BRANCH-01 -> PROXY-01 TCP 443" branch01 10.10.10.20 443
allow T05 "F03 CLOUD-01 -> PROXY-01 TCP 443" cloud01 10.10.10.20 443
allow T05 "F04 PROXY-01 -> BRANCH-01 TCP 8443" proxy01 10.20.10.10 8443
allow T05 "F04 PROXY-01 -> CLOUD-01 TCP 8443" proxy01 10.30.10.10 8443

wait "$TCPDUMP_WAN" 2>/dev/null
sleep 1
docker cp fw-branch:/tmp/wg0-branch.pcap "$EVIDENCE/wg0-branch.pcap" >/dev/null 2>&1

echo
echo "=== T06: PCAP - w WAN tylko zaszyfrowany UDP ==="

tcpdump -nn -r "$EVIDENCE/wan-branch.pcap" > "$EVIDENCE/wan-branch.txt" 2>/dev/null
tcpdump -nn -r "$EVIDENCE/wg0-branch.pcap" > "$EVIDENCE/wg0-branch.txt" 2>/dev/null

WAN_UDP=$(tcpdump -nn -r "$EVIDENCE/wan-branch.pcap" 'udp port 51820' 2>/dev/null | wc -l)
WAN_TCP=$(tcpdump -nn -r "$EVIDENCE/wan-branch.pcap" 'tcp' 2>/dev/null | wc -l)
TUN_TCP=$(tcpdump -nn -r "$EVIDENCE/wg0-branch.pcap" 'tcp port 443' 2>/dev/null | wc -l)

echo "WAN UDP/51820: $WAN_UDP pakietów, WAN TCP: $WAN_TCP, wg0 TCP/443: $TUN_TCP"

check T06 "WAN FW-BRANCH: pakiety UDP 51820 obecne" test "$WAN_UDP" -gt 0
check T06 "WAN FW-BRANCH: brak TCP (HTTPS niewidoczny w WAN)" test "$WAN_TCP" -eq 0
check T06 "wg0 FW-BRANCH: TCP 443 widoczny wewnątrz tunelu" test "$TUN_TCP" -gt 0

echo
echo "=== T07: Ruch niedozwolony (kontrola: ta sama usługa działa) ==="

allow T07 "kontrola: PC-01 -> WEB-01 TCP 443 (F07)" pc01 10.10.20.10 443
deny  T07 "BRANCH-01 -> WEB-01 TCP 443 (niebieski)" branch01 10.10.20.10 443
deny  T07 "CLOUD-01 -> WEB-01 TCP 443 (niebieski)" cloud01 10.10.20.10 443

allow T07 "kontrola: APP-01 -> DB-01 TCP 5432 (F11)" app01 10.10.40.10 5432
deny  T07 "BRANCH-01 -> DB-01 TCP 5432 (czerwony)" branch01 10.10.40.10 5432

allow T07 "kontrola: ADMIN-01 -> JUMP-01 TCP 22 (F12)" admin01 10.10.50.10 22
deny  T07 "BRANCH-01 -> JUMP-01 TCP 22 (MGMT)" branch01 10.10.50.10 22
deny  T07 "CLOUD-01 -> JUMP-01 TCP 22 (MGMT)" cloud01 10.10.50.10 22

echo
echo "=== T08: Brak spoke-to-spoke ==="

# Kontrola: usługi na BRANCH-01/CLOUD-01 działają (T05 F04).
deny T08 "BRANCH-01 -> CLOUD-01 TCP 8443" branch01 10.30.10.10 8443
deny T08 "CLOUD-01 -> BRANCH-01 TCP 8443" cloud01 10.20.10.10 8443

echo
echo "=== Stan tuneli (bez kluczy prywatnych) ==="

{
    for FW in fw-edge fw-branch fw-cloud; do
        echo "--- $FW ---"
        docker exec "$FW" wg show
        echo
    done
} | tee "$EVIDENCE/wg-show.txt"

echo
echo "=== Liczniki nftables ==="

for FW in fw-edge fw-branch fw-cloud; do
    echo "--- $FW ---"
    docker exec "$FW" nft list chain inet bekom_filter allow_log | grep counter
    docker exec "$FW" nft list chain inet bekom_filter drop_log | grep counter
done

echo
echo "========================================"
echo "BEKOM-07 TEST RESULTS"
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
