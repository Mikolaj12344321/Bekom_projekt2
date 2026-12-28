#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
COMPOSE="$ROOT/hosts/dns/tests/compose.yaml"
BRIDGE="br-dnstest"

PASSED=0
FAILED=0

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

if ip link show "$BRIDGE" >/dev/null 2>&1; then
    echo "[ERROR] Mostek testowy $BRIDGE już istnieje."
    exit 1
fi

if [[ -n "$(docker ps -a --filter name=bekom-dnstest- -q)" ]]; then
    echo "[ERROR] Istnieją już kontenery bekom-dnstest-*."
    exit 1
fi

cleanup() {
    docker compose -f "$COMPOSE" down >/dev/null 2>&1 || true
    ip link del dev "$BRIDGE" >/dev/null 2>&1 || true
}

trap cleanup EXIT

pass() {
    echo "[PASS] $1"
    PASSED=$((PASSED + 1))
}

fail() {
    echo "[FAIL] $1"
    FAILED=$((FAILED + 1))
}

check() {
    local DESC="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        pass "$DESC"
    else
        fail "$DESC"
    fi
}

check_fail() {
    local DESC="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        fail "$DESC"
    else
        pass "$DESC"
    fi
}

attach_access() {
    local CONTAINER="$1"
    local VLAN="$2"
    local PORT="$3"
    local ADDRESS="$4"
    local GATEWAY="$5"
    local PID PEER="dtp$$"

    PID=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")
    ip link add "$PORT" type veth peer name "$PEER"
    ip link set dev "$PORT" master "$BRIDGE"
    bridge vlan add dev "$PORT" vid "$VLAN" pvid untagged
    ip link set dev "$PEER" netns "$PID"
    nsenter -t "$PID" -n ip link set dev "$PEER" name eth0
    nsenter -t "$PID" -n ip addr add "$ADDRESS" dev eth0
    nsenter -t "$PID" -n ip link set dev lo up
    nsenter -t "$PID" -n ip link set dev eth0 up
    ip link set dev "$PORT" up
    nsenter -t "$PID" -n ip route replace default via "$GATEWAY" dev eth0
}

echo "=== 1. Budowanie obrazu DNS ==="
"$ROOT/hosts/dns/scripts/build.sh"

echo "=== 2. Uruchamianie kontenerów w network_mode: none ==="
docker compose -f "$COMPOSE" up -d
sleep 1

for ROLE in dns01 dns02; do
    C="bekom-dnstest-$ROLE"
    check "$ROLE: kontener działa w network_mode=none" \
        test "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$C")" = "none"
    check "$ROLE: proces unbound działa jako użytkownik unbound" \
        docker exec "$C" sh -c 'ps -eo user,comm | grep -E "^unbound[[:space:]]+unbound$"'
done

echo "=== 3. Podłączanie VLAN 10, 20, 30 i 40 ==="
ip link add name "$BRIDGE" type bridge vlan_filtering 1
ip link set dev "$BRIDGE" up

attach_access bekom-dnstest-dns01   10 v-dt-dns01 10.10.10.10/24 10.10.10.254
attach_access bekom-dnstest-proxy01 10 v-dt-proxy 10.10.10.20/24 10.10.10.254
attach_access bekom-dnstest-dns02   20 v-dt-dns02 10.10.20.53/24 10.10.20.1
attach_access bekom-dnstest-pc01    30 v-dt-pc01  10.10.30.10/24 10.10.30.1
attach_access bekom-dnstest-red01   40 v-dt-red01 10.10.40.10/24 10.10.40.1

RPID=$(docker inspect -f '{{.State.Pid}}' bekom-dnstest-router)
ip link add v-dt-rtr type veth peer name dtr$$
ip link set dev v-dt-rtr master "$BRIDGE"
bridge vlan del dev v-dt-rtr vid 1 2>/dev/null || true
for V in 10 20 30 40; do
    bridge vlan add dev v-dt-rtr vid "$V"
done
ip link set dev dtr$$ netns "$RPID"
nsenter -t "$RPID" -n ip link set dev dtr$$ name lan0
nsenter -t "$RPID" -n ip link set dev lo up
nsenter -t "$RPID" -n ip link set dev lan0 up
ip link set dev v-dt-rtr up
nsenter -t "$RPID" -n ip link add link lan0 name lan0.10 type vlan id 10
nsenter -t "$RPID" -n ip addr add 10.10.10.254/24 dev lan0.10
nsenter -t "$RPID" -n ip link set dev lan0.10 up
for V in 20 30 40; do
    nsenter -t "$RPID" -n ip link add link lan0 name "lan0.$V" type vlan id "$V"
    nsenter -t "$RPID" -n ip addr add "10.10.$V.1/24" dev "lan0.$V"
    nsenter -t "$RPID" -n ip link set dev "lan0.$V" up
done

echo "=== 4. Ładowanie firewalli hostowych DNS-01 i DNS-02 ==="
"$ROOT/hosts/dns/scripts/apply-dns-firewalls.sh" \
    "bekom-dnstest-dns01=$ROOT/hosts/dns/dns01/nftables.conf" \
    "bekom-dnstest-dns02=$ROOT/hosts/dns/dns02/nftables.conf"

echo "=== 5. Testy rozwiązywania nazw, forwardingu, cache, ACL i logów ==="
check "PC-01 -> DNS-02 (UDP): web01.bekom.test = 10.10.20.10" \
    docker exec bekom-dnstest-pc01 sh -c 'test "$(dig +short +time=2 +tries=1 @10.10.20.53 web01.bekom.test A)" = "10.10.20.10"'

check "PC-01 -> DNS-02 (TCP): db01.bekom.test = 10.10.40.10" \
    docker exec bekom-dnstest-pc01 sh -c 'test "$(dig +tcp +short +time=2 +tries=1 @10.10.20.53 db01.bekom.test A)" = "10.10.40.10"'

check "PC-01 -> DNS-02 (PTR): 10.10.30.20 = app01.bekom.test." \
    docker exec bekom-dnstest-pc01 sh -c 'test "$(dig +short +time=2 +tries=1 @10.10.20.53 -x 10.10.30.20)" = "app01.bekom.test."'

check "PROXY-01 -> DNS-01: web01.bekom.test = 10.10.20.10" \
    docker exec bekom-dnstest-proxy01 sh -c 'test "$(dig +short +time=2 +tries=1 @10.10.10.10 web01.bekom.test A)" = "10.10.20.10"'

# Weryfikacja cache na DNS-02: drugie zapytanie o ten sam rekord nie zwiększa liczby zapytań na DNS-01 (grep -i ze względu na use-caps-for-id 0x20).
BEFORE=$(docker exec bekom-dnstest-dns01 grep -ic "siem01.bekom.test. A IN" /var/log/unbound/unbound.log || true)
check "PC-01 -> DNS-02: pierwsze zapytanie o siem01.bekom.test" \
    docker exec bekom-dnstest-pc01 sh -c 'test "$(dig +short +time=2 +tries=1 @10.10.20.53 siem01.bekom.test A)" = "10.10.60.10"'
MID=$(docker exec bekom-dnstest-dns01 grep -ic "siem01.bekom.test. A IN" /var/log/unbound/unbound.log)
check "PC-01 -> DNS-02: drugie zapytanie o siem01.bekom.test z cache" \
    docker exec bekom-dnstest-pc01 sh -c 'test "$(dig +short +time=2 +tries=1 @10.10.20.53 siem01.bekom.test A)" = "10.10.60.10"'
AFTER=$(docker exec bekom-dnstest-dns01 grep -ic "siem01.bekom.test. A IN" /var/log/unbound/unbound.log)

check "DNS-02 cache: pierwsze zapytanie przekazane do DNS-01, drugie obsłużone z pamięci podręcznej" \
    test "$MID" -gt "$BEFORE" -a "$AFTER" -eq "$MID"

# Testy negatywne (zgodność z macierzą komunikacji).
check_fail "PC-01 -> DNS-01 bezpośrednio: ruch zablokowany na DNS-01" \
    docker exec bekom-dnstest-pc01 dig +time=1 +tries=1 @10.10.10.10 web01.bekom.test A

check_fail "RED (10.10.40.10) -> DNS-02: nieautoryzowana strefa zablokowana na DNS-02" \
    docker exec bekom-dnstest-red01 dig +time=1 +tries=1 @10.10.20.53 web01.bekom.test A

check "DNS-02: ukrycie wersji CHAOS version.bind" \
    docker exec bekom-dnstest-pc01 sh -c 'test -z "$(dig +short +time=2 +tries=1 @10.10.20.53 version.bind TXT CH)"'

check "DNS-01: logi zapytań dostępne w /var/log/unbound/unbound.log" \
    docker exec bekom-dnstest-dns01 grep -iq "10.10.20.53 web01.bekom.test. A IN" /var/log/unbound/unbound.log

check "DNS-02: logi zapytań dostępne w /var/log/unbound/unbound.log" \
    docker exec bekom-dnstest-dns02 grep -iq "10.10.30.10 web01.bekom.test. A IN" /var/log/unbound/unbound.log

echo
echo "=== PODSUMOWANIE ==="
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $((PASSED + FAILED))"

if (( FAILED > 0 )); then
    exit 1
fi

echo "[OK] Wszystkie testy serwerów DNS zakończone powodzeniem."
