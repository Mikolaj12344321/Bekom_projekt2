#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

SCRIPTS="$ROOT/network/scripts"
FIREWALL="$ROOT/network/firewall"
COMPOSE="$ROOT/network/tests/compose-firewall.yaml"
EVIDENCE="$ROOT/evidence/bekom-03"

PASSED=0
FAILED=0
TOTAL=0

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

mkdir -p "$EVIDENCE"

declare -A IPS=(
    [wan01]="192.0.2.100"
    [dns01]="10.10.10.10"
    [proxy01]="10.10.10.20"
    [web01]="10.10.20.10"
    [shared01]="10.10.20.20"
    [dns02]="10.10.20.53"
    [pc01]="10.10.30.10"
    [pc02]="10.10.30.11"
    [app01]="10.10.30.20"
    [db01]="10.10.40.10"
    [vault01]="10.10.40.20"
    [jump01]="10.10.50.10"
    [admin01]="10.10.50.20"
    [siem01]="10.10.60.10"
    [hids01]="10.10.60.20"
    [nids01]="10.10.60.30"
    [scan01]="10.10.60.40"
)

HOSTS=(
    wan01 dns01 proxy01 web01 shared01 dns02
    pc01 pc02 app01 db01 vault01 jump01
    admin01 siem01 hids01 nids01 scan01
)

container() {
    echo "bekom-fwtest-$1"
}

ns() {
    local HOST="$1"
    shift

    local PID
    PID=$(docker inspect -f '{{.State.Pid}}' "$(container "$HOST")")

    nsenter -t "$PID" -n "$@"
}

cleanup() {
    local RC=$?

    trap - EXIT
    set +e

    echo
    echo "=== Sprzątanie środowiska ==="

    docker compose -f "$COMPOSE" down
    docker compose -f "$FIREWALL/compose.yaml" down

    "$SCRIPTS/cleanup-network.sh"

    exit "$RC"
}

pass() {
    TOTAL=$((TOTAL + 1))
    PASSED=$((PASSED + 1))

    printf '[PASS] T%02d %s\n' "$TOTAL" "$1"
}

fail() {
    TOTAL=$((TOTAL + 1))
    FAILED=$((FAILED + 1))

    printf '[FAIL] T%02d %s\n' "$TOTAL" "$1"
}

attach() {
    local HOST="$1"
    local BRIDGE="$2"
    local VLAN="$3"
    local GW="$4"

    "$SCRIPTS/connect-access.sh" \
        "$(container "$HOST")" \
        "$BRIDGE" \
        "$VLAN" \
        "v-f-$HOST" \
        eth0 \
        "${IPS[$HOST]}/24" \
        "$GW"
}

probe() {
    local SRC="$1"
    local PROTO="$2"
    local DST="$3"
    local PORT="$4"

    docker exec "$(container "$SRC")" \
        python3 /opt/probe.py client \
        "$PROTO" "$DST" "$PORT" \
        --timeout 2
}

expect_allow() {
    local SRC="$1"
    local DST="$2"
    local PROTO="$3"
    local PORT="$4"

    local OUTPUT

    if OUTPUT=$(probe "$SRC" "$PROTO" "${IPS[$DST]}" "$PORT" 2>&1); then

        pass "$SRC -> $DST $PROTO/$PORT ALLOW"

    else

        fail "$SRC -> $DST $PROTO/$PORT expected ALLOW: $OUTPUT"

    fi
}

expect_drop() {
    local SRC="$1"
    local DST="$2"
    local PROTO="$3"
    local PORT="$4"

    local OUTPUT RC

    # Verify that the destination service actually works.
    if ! probe "$DST" "$PROTO" 127.0.0.1 "$PORT" >/dev/null; then

        fail "$SRC -> $DST $PROTO/$PORT destination service unavailable"
        return

    fi

    if OUTPUT=$(probe "$SRC" "$PROTO" "${IPS[$DST]}" "$PORT" 2>&1); then

        fail "$SRC -> $DST $PROTO/$PORT unexpected ALLOW"

    else

        RC=$?

        if [[ "$RC" -eq 1 && "$OUTPUT" == *TIMEOUT* ]]; then

            pass "$SRC -> $DST $PROTO/$PORT DROP"

        else

            fail "$SRC -> $DST $PROTO/$PORT unexpected error: $OUTPUT"

        fi

    fi
}

expect_ip_allow() {
    local SRC="$1"
    local DST="$2"
    local PROTO="$3"
    local PORT="$4"
    local OUTPUT

    if OUTPUT=$(probe "$SRC" "$PROTO" "$DST" "$PORT" 2>&1); then
        pass "$SRC -> $DST $PROTO/$PORT ALLOW"
    else
        fail "$SRC -> $DST $PROTO/$PORT expected ALLOW: $OUTPUT"
    fi
}

expect_ip_drop() {
    local SRC="$1"
    local DST="$2"
    local PROTO="$3"
    local PORT="$4"
    local OUTPUT RC

    if OUTPUT=$(probe "$SRC" "$PROTO" "$DST" "$PORT" 2>&1); then

        fail "$SRC -> $DST $PROTO/$PORT unexpected ALLOW"

    else

        RC=$?

        if [[ "$RC" -eq 1 && "$OUTPUT" == *TIMEOUT* ]]; then
            pass "$SRC -> $DST $PROTO/$PORT DROP"
        else
            fail "$SRC -> $DST $PROTO/$PORT unexpected error: $OUTPUT"
        fi

    fi
}

expect_fw_allow() {
    local FW="$1"
    local DST="$2"
    local PORT="$3"
    local PID OUTPUT

    PID=$(docker inspect -f '{{.State.Pid}}' "$FW")

    if OUTPUT=$(nsenter -t "$PID" -n \
        python3 -c '
import socket
import sys

with socket.create_connection((sys.argv[1], int(sys.argv[2])), timeout=2) as s:
    s.settimeout(2)
    s.sendall(b"BEKOM-TEST")
    data = b""
    while len(data) < 8:
        chunk = s.recv(8 - len(data))
        if not chunk:
            break
        data += chunk
    if data != b"BEKOM-OK":
        sys.exit(1)
' "${IPS[$DST]}" "$PORT" 2>&1); then

        pass "$FW -> $DST tcp/$PORT ALLOW"

    else

        fail "$FW -> $DST tcp/$PORT expected ALLOW: $OUTPUT"

    fi
}

echo "=== Weryfikacja środowiska ==="

for FW in fw-edge fw-internal; do

    if docker inspect "$FW" >/dev/null 2>&1; then
        echo "[ERROR] Kontener $FW już istnieje."
        exit 1
    fi

done

if [[ -n "$(docker ps -aq --filter name=bekom-fwtest-)" ]]; then
    echo "[ERROR] Istnieją kontenery testowe."
    exit 1
fi

for BRIDGE in br-wan br-dmz br-core; do

    if ip link show "$BRIDGE" >/dev/null 2>&1; then

        if [[ ! -d "/sys/class/net/$BRIDGE/bridge" ]] ||
           [[ "$(cat "/sys/class/net/$BRIDGE/ifalias")" != "BEKOM" ]]; then
            echo "[ERROR] Obcy interfejs $BRIDGE."
            exit 1
        fi

        if [[ -n "$(ls -A "/sys/class/net/$BRIDGE/brif")" ]]; then
            echo "[ERROR] Bridge $BRIDGE posiada aktywne porty."
            exit 1
        fi

    fi

done

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "=== Uruchamianie infrastruktury ==="

"$SCRIPTS/setup-firewalls.sh"

echo "=== Uruchamianie hostów testowych ==="

docker compose -f "$COMPOSE" up -d --no-build

echo "=== Podłączanie hostów ==="

attach wan01    br-wan  0  192.0.2.10

attach dns01    br-dmz  10 10.10.10.1
attach proxy01  br-dmz  10 10.10.10.1

attach web01    br-core 20 10.10.20.1
attach shared01 br-core 20 10.10.20.1
attach dns02    br-core 20 10.10.20.1

attach pc01     br-core 30 10.10.30.1
attach pc02     br-core 30 10.10.30.1
attach app01    br-core 30 10.10.30.1

attach db01     br-core 40 10.10.40.1
attach vault01  br-core 40 10.10.40.1

attach jump01   br-core 50 10.10.50.1
attach admin01  br-core 50 10.10.50.1

attach siem01   br-core 60 10.10.60.1
attach hids01   br-core 60 10.10.60.1
attach nids01   br-core 60 10.10.60.1
attach scan01   br-core 60 10.10.60.1

echo "=== Konfiguracja tras YELLOW ==="

for HOST in dns01 proxy01; do

    ns "$HOST" ip route replace \
        10.10.0.0/16 via 10.10.10.254 dev eth0

done

echo "=== Uruchamianie serwerów testowych ==="

for HOST in "${HOSTS[@]}"; do

    docker exec -d "$(container "$HOST")" \
        python3 /opt/probe.py server \
        --tcp 22 53 80 443 445 5432 6514 8443 1514 1515 9999 \
        --udp 53 9999

done

sleep 2

echo "=== Weryfikacja usług testowych ==="

for HOST in "${HOSTS[@]}"; do

    for PORT in 22 53 80 443 445 5432 6514 8443 1514 1515 9999; do
        probe "$HOST" tcp 127.0.0.1 "$PORT" >/dev/null
    done

    for PORT in 53 9999; do
        probe "$HOST" udp 127.0.0.1 "$PORT" >/dev/null
    done

    echo "[OK] $HOST"

done

echo "=== Ładowanie polityki bezpieczeństwa ==="

"$SCRIPTS/apply-firewall-rules.sh"
echo "=== Uruchamianie przechwytywania NFLOG ==="

for ROLE in edge internal; do

    if [[ "$ROLE" == "edge" ]]; then
        GROUP=10
    else
        GROUP=20
    fi

    FW="fw-$ROLE"

    docker exec "$FW" tcpdump -D

    docker exec -d "$FW" \
        tcpdump -i "nflog:$GROUP" -U -s 0 \
        -w /tmp/nflog.pcap

done

sleep 2


echo
echo "=== TESTY POZYTYWNE ==="

# F05: Reverse proxy
expect_allow proxy01 web01 tcp 443

# F06: Application backend
expect_allow web01 app01 tcp 8443

# F07: Office clients
expect_allow pc01 web01 tcp 443
expect_allow pc02 web01 tcp 443

# F08: SMB
expect_allow pc01 shared01 tcp 445
expect_allow pc02 shared01 tcp 445

# F09: DNS
for HOST in pc01 pc02 app01; do

    expect_allow "$HOST" dns02 tcp 53
    expect_allow "$HOST" dns02 udp 53

done

# F10: DNS forwarding
expect_allow dns02 dns01 tcp 53
expect_allow dns02 dns01 udp 53

# F11: PostgreSQL
expect_allow app01 db01 tcp 5432

# F12: Management VLAN
expect_allow admin01 jump01 tcp 22

# F13: Administrative SSH
for HOST in \
    dns01 proxy01 web01 shared01 dns02 \
    pc01 pc02 app01 db01 vault01 \
    siem01 hids01 nids01 scan01
do

    expect_allow jump01 "$HOST" tcp 22

done

# F14: SIEM dashboard
expect_allow jump01 siem01 tcp 443

# F15: Firewall logs
expect_fw_allow fw-edge siem01 6514
expect_fw_allow fw-internal siem01 6514

# F16: System logs
for HOST in dns01 dns02 web01 shared01 nids01 hids01; do

    expect_allow "$HOST" siem01 tcp 6514

done

# F17: HIDS
for HOST in pc01 pc02 app01; do

    expect_allow "$HOST" hids01 tcp 1514
    expect_allow "$HOST" hids01 tcp 1515

done

# F02: DNAT
expect_ip_allow wan01 192.0.2.10 tcp 443

echo
echo "=== TESTY NEGATYWNE ==="

# YELLOW -> BLUE: wrong ports and sources
expect_drop proxy01 web01 tcp 80
expect_drop proxy01 web01 tcp 22
expect_drop dns01 web01 tcp 443

# BLUE -> GREEN
expect_drop web01 app01 tcp 22
expect_drop web01 pc01 tcp 8443
expect_drop shared01 app01 tcp 8443

# GREEN -> BLUE
expect_drop pc01 web01 tcp 22
expect_drop pc02 web01 tcp 80
expect_drop pc01 shared01 tcp 443
expect_drop app01 web01 tcp 443

# DNS restrictions
expect_drop pc01 dns01 tcp 53
expect_drop pc01 dns01 udp 53
expect_drop pc02 dns01 udp 53
expect_drop web01 dns01 tcp 53
expect_drop web01 dns01 udp 53
expect_drop pc01 dns02 udp 9999

# RED isolation
expect_drop pc01 db01 tcp 5432
expect_drop pc02 db01 tcp 5432
expect_drop app01 db01 tcp 22
expect_drop app01 vault01 tcp 5432
expect_drop web01 db01 tcp 5432
expect_drop proxy01 db01 tcp 5432
expect_drop db01 app01 tcp 8443
expect_drop db01 pc01 tcp 22
expect_drop vault01 web01 tcp 443

# YELLOW / GREEN isolation
expect_drop proxy01 pc01 tcp 443
expect_drop dns01 app01 tcp 8443
expect_drop pc01 proxy01 tcp 443

# Management isolation
expect_drop admin01 web01 tcp 22
expect_drop admin01 db01 tcp 22
expect_drop pc01 jump01 tcp 22
expect_drop web01 jump01 tcp 22
expect_drop db01 jump01 tcp 22

# SOC isolation
expect_drop pc01 siem01 tcp 443
expect_drop pc01 siem01 tcp 6514
expect_drop app01 siem01 tcp 6514
expect_drop web01 siem01 tcp 443
expect_drop db01 siem01 tcp 6514
expect_drop pc01 hids01 tcp 22
expect_drop pc01 hids01 tcp 443
expect_drop web01 hids01 tcp 1514
expect_drop db01 hids01 tcp 1515

# Scanner profile not approved yet
expect_drop scan01 web01 tcp 443
expect_drop scan01 pc01 tcp 22
expect_drop scan01 db01 tcp 5432

# WAN isolation
expect_drop wan01 web01 tcp 443
expect_drop wan01 pc01 tcp 22
expect_drop wan01 db01 tcp 5432
expect_drop wan01 jump01 tcp 22
expect_drop wan01 siem01 tcp 443
expect_drop wan01 proxy01 tcp 443
expect_drop wan01 proxy01 tcp 22

# FW-EDGE input and non-published ports
expect_ip_drop wan01 192.0.2.10 tcp 22
expect_ip_drop wan01 192.0.2.10 tcp 80
expect_ip_drop wan01 192.0.2.10 tcp 5432

# Default deny
expect_drop pc01 web01 tcp 9999
expect_drop pc01 web01 udp 9999
expect_drop web01 app01 udp 9999
expect_drop db01 dns01 udp 53

echo
echo "=== TESTY ANTI-SPOOFING ==="

ns pc01 ip addr add 10.10.50.10/32 dev eth0

if OUTPUT=$(docker exec "$(container pc01)" \
    python3 /opt/probe.py client \
    tcp 10.10.40.10 22 \
    --source 10.10.50.10 \
    --timeout 2 2>&1); then

    fail "GREEN spoofing JUMP-01 unexpected ALLOW"

else

    RC=$?

    if [[ "$RC" -eq 1 && "$OUTPUT" == *TIMEOUT* ]]; then
        pass "GREEN spoofing JUMP-01 blocked"
    else
        fail "GREEN spoofing unexpected error: $OUTPUT"
    fi

fi

ns pc01 ip addr del 10.10.50.10/32 dev eth0

echo
echo "=== ZAPIS DOWODÓW ==="
for ROLE in edge internal; do

    FW="fw-$ROLE"

    docker exec "$FW" pkill -INT -x tcpdump || true

    sleep 1

    docker cp "$FW:/tmp/nflog.pcap" \
        "$EVIDENCE/$FW-nflog.pcap"

    docker exec "$FW" tcpdump -nn -vv \
        -r /tmp/nflog.pcap \
        > "$EVIDENCE/$FW-nflog.txt" 2>&1

done


bridge vlan show > "$EVIDENCE/vlan-table.txt"

for ROLE in edge internal; do

    FW="fw-$ROLE"

    docker exec "$FW" nft -a list ruleset \
        > "$EVIDENCE/$FW-ruleset-after-tests.txt"

    docker exec "$FW" conntrack -L \
        > "$EVIDENCE/$FW-conntrack.txt" 2>&1

    docker exec "$FW" ip route \
        > "$EVIDENCE/$FW-routes.txt"

    docker exec "$FW" nft list chain inet bekom_filter allow_log \
        > "$EVIDENCE/$FW-allow-counter.txt"

    docker exec "$FW" nft list chain inet bekom_filter drop_log \
        > "$EVIDENCE/$FW-drop-counter.txt"

done

for HOST in "${HOSTS[@]}"; do

    docker exec "$(container "$HOST")" ss -lntu

done > "$EVIDENCE/listening-services.txt"

echo
echo "========================================"
echo "BEKOM-03: FIREWALL TEST RESULTS"
echo "========================================"
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $TOTAL"
echo "========================================"

if [[ "$FAILED" -ne 0 ]]; then
    exit 1
fi

echo "[OK] Wszystkie testy zakończone poprawnie."
