#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPTS="$ROOT/network/scripts"
COMPOSE="$ROOT/network/tests/compose.yaml"

PASSED=0
FAILED=0

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

# Testy wymagają pustej infrastruktury BEKOM.
for BRIDGE in br-wan br-dmz br-core; do
    if [[ -d "/sys/class/net/$BRIDGE/brif" ]]; then
        if [[ -n "$(ls -A "/sys/class/net/$BRIDGE/brif")" ]]; then
            echo "[ERROR] $BRIDGE posiada już podłączone porty."
            exit 1
        fi
    fi
done

# Nie nadpisuj istniejących kontenerów testowych.
if [[ -n "$(docker ps -a \
    --filter name=bekom-test- -q)" ]]; then
    echo "[ERROR] Istnieją już kontenery testowe."
    exit 1
fi

cleanup() {
    docker compose -f "$COMPOSE" down
    "$SCRIPTS/cleanup-network.sh"
}

trap cleanup EXIT

attach() {
    "$SCRIPTS/connect-access.sh" \
        "bekom-test-$1" "$2" "$3" \
        "v-t-$1" eth0 "$4"
}

ns() {
    local container="$1"
    shift

    local pid
    pid=$(docker inspect -f '{{.State.Pid}}' \
        "bekom-test-$container")

    nsenter -t "$pid" -n "$@"
}

pass() {
    echo "[PASS] $1"
    PASSED=$((PASSED + 1))
}

fail() {
    echo "[FAIL] $1"
    FAILED=$((FAILED + 1))
}

expect_ping() {
    local source="$1"
    local destination="$2"

    if docker exec "bekom-test-$source" \
        ping -c 2 -W 1 "$destination" >/dev/null 2>&1
    then
        pass "$source -> $destination"
    else
        fail "$source -> $destination"
    fi
}

expect_block() {
    local source="$1"
    local destination="$2"

    if docker exec "bekom-test-$source" \
        ping -c 2 -W 1 "$destination" >/dev/null 2>&1
    then
        fail "Izolacja: $source -> $destination"
    else
        pass "Izolacja: $source -> $destination"
    fi
}

echo "=== Tworzenie infrastruktury ==="

"$SCRIPTS/setup-network.sh"

docker compose -f "$COMPOSE" up -d

echo "=== Podłączanie hostów ==="

attach wan01   br-wan  0  192.0.2.100/24
attach wan02   br-wan  0  192.0.2.101/24
attach dns01   br-dmz  10 10.10.10.10/24
attach proxy01 br-dmz  10 10.10.10.20/24
attach web01   br-core 20 10.10.20.10/24
attach pc01    br-core 30 10.10.30.10/24
attach pc02    br-core 30 10.10.30.11/24
attach db01    br-core 40 10.10.40.10/24
attach jump01  br-core 50 10.10.50.10/24
attach siem01  br-core 60 10.10.60.10/24

echo "=== Konfiguracja trunku ==="

"$SCRIPTS/connect-trunk.sh" \
    bekom-test-fwint br-core v-t-fwint lan0 \
    20 30 40 50 60

ns fwint sysctl -qw net.ipv4.ip_forward=0

for VLAN in 20 30 40 50 60; do
    ns fwint ip link add link lan0 \
        name "lan0.$VLAN" type vlan id "$VLAN"

    ns fwint ip addr add \
        "10.10.$VLAN.1/24" dev "lan0.$VLAN"

    ns fwint ip link set "lan0.$VLAN" up
done

echo "=== Tablica VLAN ==="

bridge vlan show

echo "=== Testy pozytywne ==="

expect_ping wan01 192.0.2.101
expect_ping dns01 10.10.10.20
expect_ping pc01 10.10.30.11

expect_ping web01 10.10.20.1
expect_ping pc01 10.10.30.1
expect_ping db01 10.10.40.1
expect_ping jump01 10.10.50.1
expect_ping siem01 10.10.60.1

echo "=== Testy izolacji L2 ==="

# Hosty otrzymują dodatkowe adresy z podsieci GREEN,
# ale pozostają w swoich oryginalnych VLAN-ach.

TARGETS=(web01 db01 jump01 siem01 dns01 wan01)

for INDEX in "${!TARGETS[@]}"; do
    HOST="${TARGETS[$INDEX]}"
    IP="10.10.30.$((100 + INDEX))"

    ns "$HOST" ip addr add "$IP/24" dev eth0

    expect_block pc01 "$IP"

    ns "$HOST" ip addr del "$IP/24" dev eth0
done

echo
echo "=== PODSUMOWANIE ==="
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $((PASSED + FAILED))"

if [[ "$FAILED" -ne 0 ]]; then
    exit 1
fi

echo "[OK] Wszystkie testy zakończone poprawnie."
