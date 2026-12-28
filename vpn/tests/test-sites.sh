#!/usr/bin/env bash

# BEKOM-06: testy lokalizacji zdalnych i WAN.
# Wymaga: make up (infrastruktura lokalna) oraz vpn/scripts/up.sh.
# Wyniki: evidence/bekom-06/test-results.txt

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CSV="$ROOT/docs/addressing.csv"
EVIDENCE="$ROOT/evidence/bekom-06"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

for C in fw-edge fw-branch fw-cloud branch01 cloud01 remote01; do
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

result() {
    # result STATUS ID OPIS
    TOTAL=$((TOTAL + 1))

    if [[ "$1" == PASS ]]; then
        PASSED=$((PASSED + 1))
    else
        FAILED=$((FAILED + 1))
    fi

    printf '[%s] %s %s | %s\n' "$1" "$2" "$3" "$(date -Is)"
}

check() {
    # check ID OPIS POLECENIE...
    local ID="$1" DESC="$2"
    shift 2

    if "$@" >/dev/null 2>&1; then
        result PASS "$ID" "$DESC"
    else
        result FAIL "$ID" "$DESC"
    fi
}

addr_is() {
    docker exec "$1" ip -o -4 addr show dev "$2" |
        awk '{print $4}' | grep -Fx "$3"
}

only_addr() {
    # only_addr KONTENER [INTERFEJS] - dokładnie jeden adres IPv4
    # (wszystkie interfejsy poza lo albo wskazany interfejs).
    if [[ -n "${2:-}" ]]; then
        [[ "$(docker exec "$1" ip -o -4 addr show dev "$2" | wc -l)" == "1" ]]
    else
        [[ "$(docker exec "$1" ip -o -4 addr show scope global | wc -l)" == "1" ]]
    fi
}

gw_is() {
    docker exec "$1" ip route show default |
        grep -F "default via $2 dev $3"
}

no_default() {
    [[ -z "$(docker exec "$1" ip route show default)" ]]
}

port_on() {
    # port_on PORT BRIDGE [VLAN]
    [[ "$(basename "$(readlink "/sys/class/net/$1/master")")" == "$2" ]] || return 1
    [[ -z "${3:-}" ]] && return 0
    bridge vlan show dev "$1" | grep -E "[[:space:]]$3 PVID Egress Untagged"
}

bridge_ports() {
    [[ "$(ls -1 "/sys/class/net/$1/brif" | wc -l)" == "$2" ]]
}

ping_ok() {
    docker exec "$1" ping -c 2 -W 1 "$2"
}

ping_blocked() {
    # Kod 1 = brak odpowiedzi (blokada); 2 = błąd lokalny.
    local RC=0
    docker exec "$1" ping -c 2 -W 1 "$2" || RC=$?
    [[ "$RC" == "1" ]]
}

wan_mac() {
    docker exec "$1" cat /sys/class/net/wan0/address
}

arp_matches() {
    # arp_matches ŹRÓDŁO IP FIREWALL
    # Sąsiedztwo L2/L3 w WAN: MAC rozwiązany przez ARP = MAC wan0 firewalla.
    local MAC
    MAC=$(docker exec "$1" ip neigh show "$2" | awk '{print $5}')
    [[ -n "$MAC" && "$MAC" == "$(wan_mac "$3")" ]]
}

forwarding() {
    # Odczyt z /proc: działa w obrazie Debian i Alpine (busybox).
    [[ "$(docker exec "$1" cat /proc/sys/net/ipv4/ip_forward)" == "$2" ]]
}

drop_policy() {
    docker exec "$1" nft list chain inet bekom_filter "$2" |
        grep -F 'policy drop;'
}

udp_conntrack() {
    # udp_conntrack FIREWALL ADRES_PEER PORT
    # Wpis conntrack powstaje tylko dla pakietu zaakceptowanego przez filtr.
    # Kierunek dowolny: po BEKOM-07 handshake może zainicjować każda strona.
    docker exec "$1" conntrack -L -p udp 2>/dev/null |
        grep -F "=$2 " | grep -F "port=$3 "
}

udp_send() {
    # udp_send ŹRÓDŁO SPORT CEL DPORT
    docker exec "$1" bash -c \
        "printf bekom-probe | nc -u -w1 -p $2 $3 $4" || true
}

no_udp_conntrack() {
    ! udp_conntrack "$@"
}

echo "========================================"
echo "BEKOM-06 - lokalizacje zdalne i WAN"
echo "Start: $(date -Is)"
echo "========================================"

echo
echo "=== S01: Adresacja zgodna z docs/addressing.csv ==="

while IFS=, read -r HOST ZONE _VLAN IFACE IP PREFIX GATEWAY; do

    GATEWAY="${GATEWAY%$'\r'}"

    case "$HOST:$ZONE" in
        FW-BRANCH:WAN|FW-BRANCH:BRANCH|FW-CLOUD:WAN|FW-CLOUD:CLOUD)
            C="${HOST,,}" ;;
        BRANCH-01:*|CLOUD-01:*|REMOTE-01:WAN)
            C="${HOST,,}"; C="${C//-/}" ;;
        *)
            continue ;;
    esac

    check S01 "$HOST $IFACE = $IP/$PREFIX" addr_is "$C" "$IFACE" "$IP/$PREFIX"

    if [[ -n "$GATEWAY" ]]; then
        check S01 "$HOST brama $GATEWAY" gw_is "$C" "$GATEWAY" "$IFACE"
    fi

done < "$CSV"

check S01 "REMOTE-01 bez bramy domyślnej (WAN bez routera)" no_default remote01

echo
echo "=== S02: Niezależne podsieci ==="

if python3 - "$CSV" <<'EOF'
import csv, ipaddress, itertools, sys
nets = {
    "LOCAL":  ipaddress.ip_network("10.10.0.0/16"),
    "WAN":    ipaddress.ip_network("192.0.2.0/24"),
    "BRANCH": ipaddress.ip_network("10.20.10.0/24"),
    "CLOUD":  ipaddress.ip_network("10.30.10.0/24"),
    "REMOTE": ipaddress.ip_network("10.40.10.0/24"),
}
for (a, x), (b, y) in itertools.combinations(nets.items(), 2):
    if x.overlaps(y):
        print(f"overlap {a} {b}")
        sys.exit(1)
with open(sys.argv[1]) as f:
    for row in csv.DictReader(f):
        zone = row["zone"]
        if zone in ("WAN", "BRANCH", "CLOUD"):
            ip = ipaddress.ip_address(row["ip"])
            if ip not in nets[zone]:
                print(f"{row['hostname']} {ip} not in {zone}")
                sys.exit(1)
EOF
then
    result PASS S02 "Brak nakładania się podsieci; adresy w swoich podsieciach"
else
    result FAIL S02 "Brak nakładania się podsieci; adresy w swoich podsieciach"
fi

check S02 "BRANCH-01 ma tylko adres lokalizacji" only_addr branch01
check S02 "CLOUD-01 ma tylko adres lokalizacji" only_addr cloud01
# REMOTE-01 ma dodatkowo wg0 (BEKOM-08); w WAN wyłącznie jeden adres.
check S02 "REMOTE-01 eth0 ma tylko adres WAN" only_addr remote01 eth0

echo
echo "=== S03: Przełączniki i porty ==="

check S03 "FW-BRANCH wan0 -> br-wan" port_on v-fwbranch-wan br-wan
check S03 "FW-CLOUD wan0 -> br-wan" port_on v-fwcloud-wan br-wan
check S03 "REMOTE-01 eth0 -> br-wan" port_on v-remote01 br-wan
check S03 "FW-BRANCH lan0 -> br-branch access VLAN 110" port_on v-fwbranch-lan br-branch 110
check S03 "BRANCH-01 eth0 -> br-branch access VLAN 110" port_on v-branch01 br-branch 110
check S03 "FW-CLOUD lan0 -> br-cloud access VLAN 210" port_on v-fwcloud-lan br-cloud 210
check S03 "CLOUD-01 eth0 -> br-cloud access VLAN 210" port_on v-cloud01 br-cloud 210
check S03 "br-branch: 2 porty (osobna domena L2)" bridge_ports br-branch 2
check S03 "br-cloud: 2 porty (osobna domena L2)" bridge_ports br-cloud 2

echo
echo "=== S04: Polityka firewalli zdalnych ==="

for FW in fw-branch fw-cloud; do
    for CHAIN in input output forward; do
        check S04 "$FW: $CHAIN policy DROP" drop_policy "$FW" "$CHAIN"
    done
    check S04 "$FW: IP forwarding = 1" forwarding "$FW" 1
done

for H in branch01 cloud01 remote01; do
    check S04 "$H: IP forwarding = 0" forwarding "$H" 0
done

echo
echo "=== S05: Łączność LAN -> brama (ALLOW) ==="

check S05 "BRANCH-01 -> FW-BRANCH 10.20.10.1 ICMP" ping_ok branch01 10.20.10.1
check S05 "CLOUD-01 -> FW-CLOUD 10.30.10.1 ICMP" ping_ok cloud01 10.30.10.1

echo
echo "=== S06: Sąsiedztwo w WAN (ARP) i blokada ICMP z WAN ==="

# ICMP z WAN do firewalli jest blokowane polityką (oczekiwane).
# ARP nie podlega filtrowi inet, więc potwierdza obecność w segmencie WAN.
for PAIR in "192.0.2.10 fw-edge FW-EDGE" \
            "192.0.2.20 fw-branch FW-BRANCH" \
            "192.0.2.30 fw-cloud FW-CLOUD"; do
    read -r IP FW NAME <<< "$PAIR"
    check S06 "REMOTE-01 -> $NAME $IP ICMP DROP" ping_blocked remote01 "$IP"
    check S06 "REMOTE-01: ARP $IP = MAC wan0 $NAME" arp_matches remote01 "$IP" "$FW"
done

echo
echo "=== S07: Ścieżka WireGuard przez WAN (F01) ==="

udp_send fw-branch 51820 192.0.2.10 51820
udp_send fw-cloud 51821 192.0.2.10 51821

check S07 "FW-BRANCH -> FW-EDGE UDP 51820 przyjęty (conntrack EDGE)" \
    udp_conntrack fw-edge 192.0.2.20 51820
check S07 "FW-CLOUD -> FW-EDGE UDP 51821 przyjęty (conntrack EDGE)" \
    udp_conntrack fw-edge 192.0.2.30 51821

echo
echo "=== S08: Brak niedozwolonej komunikacji (DROP) ==="

check S08 "BRANCH-01 -> CLOUD-01 ICMP DROP" ping_blocked branch01 10.30.10.10
check S08 "CLOUD-01 -> BRANCH-01 ICMP DROP" ping_blocked cloud01 10.20.10.10
check S08 "BRANCH-01 -> REMOTE-01 (WAN) ICMP DROP" ping_blocked branch01 192.0.2.40
check S08 "CLOUD-01 -> REMOTE-01 (WAN) ICMP DROP" ping_blocked cloud01 192.0.2.40
check S08 "BRANCH-01 -> FW-BRANCH wan0 ICMP DROP" ping_blocked branch01 192.0.2.20

# Spoke-to-spoke w WAN: FW-BRANCH nie wysyła WireGuard do FW-CLOUD.
udp_send fw-branch 51820 192.0.2.30 51821
check S08 "FW-BRANCH -> FW-CLOUD UDP 51821 DROP (brak conntrack FW-CLOUD)" \
    no_udp_conntrack fw-cloud 192.0.2.20 51821

# WireGuard z obcego źródła WAN nie jest przyjmowany przez firewall zdalny.
udp_send remote01 40000 192.0.2.20 51820
check S08 "REMOTE-01 -> FW-BRANCH UDP 51820 DROP (tylko FW-EDGE)" \
    no_udp_conntrack fw-branch 192.0.2.40 51820

echo
echo "=== Liczniki nftables ==="

for FW in fw-branch fw-cloud; do
    echo "--- $FW ---"
    docker exec "$FW" nft list chain inet bekom_filter allow_log | grep counter
    docker exec "$FW" nft list chain inet bekom_filter drop_log | grep counter
done

echo
echo "========================================"
echo "BEKOM-06 TEST RESULTS"
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $TOTAL"
echo "Koniec: $(date -Is)"
echo "========================================"

RC=0
(( FAILED == 0 )) || RC=1

exec 1>&- 2>&-
wait "$TEE_PID"
exit "$RC"
