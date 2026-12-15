#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPTS="$ROOT/network/scripts"
FIREWALL="$ROOT/network/firewall"
COMPOSE="$ROOT/network/tests/compose-routing.yaml"
EVIDENCE="$ROOT/evidence/bekom-02"

PASSED=0
FAILED=0
TOTAL=0

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

mkdir -p "$EVIDENCE"

HOSTS=(wan01 proxy01 web01 pc01 db01 jump01 siem01)

declare -A IPS=(
    [wan01]="192.0.2.100"
    [proxy01]="10.10.10.20"
    [web01]="10.10.20.10"
    [pc01]="10.10.30.10"
    [db01]="10.10.40.10"
    [jump01]="10.10.50.10"
    [siem01]="10.10.60.10"
)

declare -A GATEWAYS=(
    [wan01]="192.0.2.10"
    [proxy01]="10.10.10.1"
    [web01]="10.10.20.1"
    [pc01]="10.10.30.1"
    [db01]="10.10.40.1"
    [jump01]="10.10.50.1"
    [siem01]="10.10.60.1"
)

# ========================================
# Weryfikacja środowiska
# ========================================

for CONTAINER in fw-edge fw-internal; do
    if docker inspect "$CONTAINER" >/dev/null 2>&1; then
        echo "[ERROR] Kontener $CONTAINER już istnieje."
        echo "Usuń poprzednie środowisko przed testami."
        exit 1
    fi
done

if [[ -n "$(docker ps -a \
    --filter name=bekom-route- -q)" ]]; then

    echo "[ERROR] Istnieją kontenery testowe routingu."
    exit 1
fi

for BRIDGE in br-wan br-dmz br-core; do

    if ip link show dev "$BRIDGE" >/dev/null 2>&1; then

        if [[ ! -d "/sys/class/net/$BRIDGE/bridge" ]]; then
            echo "[ERROR] $BRIDGE nie jest bridge."
            exit 1
        fi

        if [[ "$(cat "/sys/class/net/$BRIDGE/ifalias")" != "BEKOM" ]]; then
            echo "[ERROR] Obcy bridge: $BRIDGE."
            exit 1
        fi

        if [[ -n "$(ls -A "/sys/class/net/$BRIDGE/brif")" ]]; then
            echo "[ERROR] $BRIDGE posiada podłączone porty."
            exit 1
        fi
    fi

done

# ========================================
# Automatyczne sprzątanie
# ========================================

cleanup() {
    local rc=$?

    trap - EXIT
    set +e

    echo
    echo "=== Usuwanie środowiska testowego ==="

    docker compose -f "$COMPOSE" down || rc=1

    docker compose \
        -f "$FIREWALL/compose.yaml" down || rc=1

    "$SCRIPTS/cleanup-network.sh" || rc=1

    exit "$rc"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ========================================
# Funkcje pomocnicze
# ========================================

pass() {
    TOTAL=$((TOTAL + 1))
    PASSED=$((PASSED + 1))

    printf '[PASS] R%02d: %s\n' "$TOTAL" "$1"
}

fail() {
    TOTAL=$((TOTAL + 1))
    FAILED=$((FAILED + 1))

    printf '[FAIL] R%02d: %s\n' "$TOTAL" "$1"
}

attach() {
    "$SCRIPTS/connect-access.sh" \
        "bekom-route-$1" "$2" "$3" \
        "v-r-$1" eth0 "$4" "$5"
}

ns() {
    local host="$1"
    shift

    local pid

    pid=$(docker inspect -f '{{.State.Pid}}' \
        "bekom-route-$host")

    nsenter -t "$pid" -n "$@"
}

expect_ping() {
    local source="$1"
    local destination="$2"
    local output

    if output=$(docker exec "bekom-route-$source" \
        ping -c 2 -W 1 "$destination" 2>&1); then

        if grep -q ' 0% packet loss' <<< "$output"; then
            pass "$source -> $destination"
        else
            fail "$source -> $destination"
            echo "$output"
        fi

    else
        fail "$source -> $destination"
        echo "$output"
    fi
}

expect_block() {
    local source="$1"
    local destination="$2"
    local output
    local rc=0

    output=$(docker exec "bekom-route-$source" \
        ping -c 2 -W 1 "$destination" 2>&1) || rc=$?

    if [[ "$rc" -eq 1 ]] &&
       grep -q '100% packet loss' <<< "$output"; then

        pass "Brak komunikacji: $source -> $destination"

    else
        fail "Oczekiwano braku komunikacji: $source -> $destination"
        echo "$output"
    fi
}

expect_route() {
    local container="$1"
    local destination="$2"
    local expected="$3"
    local output

    if output=$(docker exec "$container" \
        ip route get "$destination" 2>&1) &&
        grep -Fq "$expected" <<< "$output"; then

        pass "$container: trasa do $destination przez $expected"

    else
        fail "$container: nieprawidłowa trasa do $destination"
        echo "$output"
    fi
}

expect_ttl() {
    local source="$1"
    local destination="$2"
    local expected="$3"
    local output

    if output=$(docker exec "bekom-route-$source" \
        ping -c 1 -W 2 "$destination" 2>&1) &&
        grep -Eq "ttl=${expected}([[:space:]]|$)" <<< "$output"; then

        pass "$source -> $destination, TTL=$expected"

    else
        fail "$source -> $destination, oczekiwano TTL=$expected"
        echo "$output"
    fi
}

expect_forwarding() {
    local container="$1"
    local value

    value=$(docker exec "$container" \
        sysctl -n net.ipv4.ip_forward)

    if [[ "$value" == "1" ]]; then
        pass "$container: IP forwarding aktywny"
    else
        fail "$container: IP forwarding nieaktywny"
    fi
}

# ========================================
# Tworzenie środowiska
# ========================================

echo "=== Uruchamianie infrastruktury ==="

"$SCRIPTS/setup-firewalls.sh"

echo "=== Uruchamianie hostów testowych ==="

docker compose -f "$COMPOSE" up -d

echo "=== Podłączanie hostów ==="

attach wan01   br-wan  0  192.0.2.100/24 192.0.2.10
attach proxy01 br-dmz  10 10.10.10.20/24 10.10.10.1
attach web01   br-core 20 10.10.20.10/24 10.10.20.1
attach pc01    br-core 30 10.10.30.10/24 10.10.30.1
attach db01    br-core 40 10.10.40.10/24 10.10.40.1
attach jump01  br-core 50 10.10.50.10/24 10.10.50.1
attach siem01  br-core 60 10.10.60.10/24 10.10.60.1

# Trasa do wewnętrznych stref z YELLOW.
ns proxy01 ip route replace 10.10.0.0/16 \
    via 10.10.10.254 dev eth0

# Ujednolicenie początkowego TTL hostów testowych.
for HOST in "${HOSTS[@]}"; do
    ns "$HOST" sysctl -qw net.ipv4.ip_default_ttl=64
done

# ========================================
# Zapis konfiguracji
# ========================================

echo "=== Zapisywanie konfiguracji ==="

bridge vlan show > "$EVIDENCE/vlan-table.txt"

for FW in fw-edge fw-internal; do

    docker exec "$FW" ip -d addr \
        > "$EVIDENCE/$FW-interfaces.txt"

    docker exec "$FW" ip route \
        > "$EVIDENCE/$FW-routes.txt"

    docker exec "$FW" nft list ruleset \
        > "$EVIDENCE/$FW-ruleset.txt"

done

for HOST in "${HOSTS[@]}"; do

    ns "$HOST" ip route \
        > "$EVIDENCE/$HOST-routes.txt"

done

# ========================================
# TESTY 1-7: osiągalność bram
# ========================================

echo
echo "=== TESTY BRAM DOMYŚLNYCH ==="

for HOST in "${HOSTS[@]}"; do
    expect_ping "$HOST" "${GATEWAYS[$HOST]}"
done

# ========================================
# TESTY 8-49: routing pomiędzy strefami
# ========================================

echo
echo "=== TESTY ROUTINGU MIĘDZY STREFAMI ==="

for SOURCE in "${HOSTS[@]}"; do

    for TARGET in "${HOSTS[@]}"; do

        [[ "$SOURCE" == "$TARGET" ]] && continue

        expect_ping "$SOURCE" "${IPS[$TARGET]}"

    done

done

# ========================================
# TESTY 50-56: tablice routingu
# ========================================

echo
echo "=== TESTY TRAS STATYCZNYCH ==="

for VLAN in 20 30 40 50 60; do

    expect_route fw-edge \
        "10.10.$VLAN.10" \
        "via 10.10.10.254 dev dmz0"

done

expect_route fw-internal \
    192.0.2.100 \
    "via 10.10.10.1 dev dmz0"

expect_route bekom-route-proxy01 \
    10.10.30.10 \
    "via 10.10.10.254 dev eth0"

# ========================================
# TESTY 57-60: liczba routerów
# ========================================

echo
echo "=== TESTY TTL ==="

expect_ttl pc01 10.10.20.10 63
expect_ttl pc01 10.10.10.20 63
expect_ttl pc01 192.0.2.100 62
expect_ttl wan01 10.10.40.10 62

# ========================================
# TESTY 61-62: IP forwarding
# ========================================

echo
echo "=== TESTY IP FORWARDING ==="

expect_forwarding fw-edge
expect_forwarding fw-internal

# ========================================
# TESTY 63-64: kontrolowane wyłączenie routingu
# ========================================

echo
echo "=== TEST NEGATYWNY ROUTINGU ==="

PID=$(docker inspect -f '{{.State.Pid}}' fw-internal)

nsenter -t "$PID" -n \
    sysctl -qw net.ipv4.ip_forward=0

expect_block pc01 10.10.20.10

nsenter -t "$PID" -n \
    sysctl -qw net.ipv4.ip_forward=1

# Przywrócenie ustawień ICMP Redirect.
nsenter -t "$PID" -n bash -c '
for CONF in /proc/sys/net/ipv4/conf/*; do
    echo 0 > "$CONF/send_redirects"
    echo 0 > "$CONF/accept_redirects"
done
'

expect_ping pc01 10.10.20.10

# ========================================
# Podsumowanie
# ========================================

echo
echo "========================================"
echo "       PODSUMOWANIE BEKOM-02"
echo "========================================"
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $TOTAL"
echo "========================================"

if [[ "$FAILED" -ne 0 || "$TOTAL" -ne 64 ]]; then
    echo "[ERROR] Testy routingu niezaliczone."
    exit 1
fi

echo "[OK] Wszystkie testy routingu zaliczone."
