#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$ROOT"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

PASSED=0
FAILED=0

check() {

    local DESCRIPTION="$1"
    shift

    if "$@" >/dev/null 2>&1; then
        echo "[PASS] $DESCRIPTION"
        PASSED=$((PASSED + 1))
    else
        echo "[FAIL] $DESCRIPTION"
        FAILED=$((FAILED + 1))
    fi

}

container_running() {
    [[ "$(docker inspect -f '{{.State.Running}}' "$1")" == "true" ]]
}

network_none() {
    [[ "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$1")" == "none" ]]
}

bridge_exists() {
    [[ -d "/sys/class/net/$1/bridge" ]] &&
    [[ "$(cat "/sys/class/net/$1/ifalias")" == "BEKOM" ]]
}

bridge_filtering() {
    [[ "$(cat "/sys/class/net/$1/bridge/vlan_filtering")" == "$2" ]]
}

bridge_ports() {
    [[ -d "/sys/class/net/$1/brif" ]] &&
    [[ "$(ls -1 "/sys/class/net/$1/brif" | wc -l)" == "$2" ]]
}

interface_address() {
    docker exec "$1" ip -o -4 addr show dev "$2" |
        awk '{print $4}' |
        grep -Fx "$3" >/dev/null
}

default_gateway() {
    docker exec "$1" ip route show default |
        grep -F "default via $2 dev $3" >/dev/null
}

access_vlan() {
    [[ -e "/sys/class/net/$1/master" ]] &&
    [[ "$(basename "$(readlink "/sys/class/net/$1/master")")" == "$2" ]] &&
    bridge vlan show dev "$1" |
        grep -E "[[:space:]]$3 PVID Egress Untagged" >/dev/null
}

trunk_vlan() {
    bridge vlan show dev "$1" |
        grep -E "[[:space:]]$2[[:space:]]*$" >/dev/null
}

forwarding_enabled() {
    [[ "$(docker exec "$1" sysctl -n net.ipv4.ip_forward)" == "1" ]]
}

drop_policy() {
    docker exec "$1" nft list chain inet bekom_filter "$2" |
        grep -F 'policy drop;' >/dev/null
}

yellow_route() {
    docker exec "$1" ip route |
        grep -F '10.10.0.0/16 via 10.10.10.254 dev eth0' >/dev/null
}

ping_allowed() {
    docker exec "$1" ping -c 2 -W 1 "$2"
}

ping_blocked() {
    local RC=0

    docker exec "$1" ping -c 2 -W 1 "$2" || RC=$?

    [[ "$RC" == "1" ]]
}

echo "========================================"
echo "BEKOM - HEALTHCHECK"
echo "========================================"

echo
echo "=== Kontenery ==="

SERVICES=$(docker compose config --services)

while IFS= read -r HOST; do

    check "$HOST: kontener działa" \
        container_running "$HOST"

    check "$HOST: network_mode=none" \
        network_none "$HOST"

done <<< "$SERVICES"

echo
echo "=== Przełączniki ==="

for BRIDGE in br-wan br-dmz br-core; do

    check "$BRIDGE: istnieje i należy do BEKOM" \
        bridge_exists "$BRIDGE"

done

check "br-wan: VLAN filtering wyłączony" \
    bridge_filtering br-wan 0

check "br-dmz: VLAN filtering włączony" \
    bridge_filtering br-dmz 1

check "br-core: VLAN filtering włączony" \
    bridge_filtering br-core 1

# W trybie lokalnym nie ma jeszcze zdalnych lokalizacji.
if [[ "${BEKOM_LOCAL_ONLY:-0}" != 1 ]]; then
    check "br-wan: 4 porty" bridge_ports br-wan 4
    for BRIDGE in br-branch br-cloud; do
        check "$BRIDGE: istnieje i należy do BEKOM" bridge_exists "$BRIDGE"
        check "$BRIDGE: VLAN filtering włączony" bridge_filtering "$BRIDGE" 1
        check "$BRIDGE: 2 porty" bridge_ports "$BRIDGE" 2
    done
    for HOST in fw-branch fw-cloud branch01 cloud01 remote01; do
        check "$HOST: kontener działa" container_running "$HOST"
        check "$HOST: network_mode=none" network_none "$HOST"
    done
    for FW in fw-branch fw-cloud; do
        check "$FW: IP forwarding" forwarding_enabled "$FW"
        for CHAIN in input output forward; do
            check "$FW: $CHAIN policy DROP" drop_policy "$FW" "$CHAIN"
        done
    done
    for IFACE in wg-branch wg-cloud wg-remote; do
        check "FW-EDGE: $IFACE istnieje" docker exec fw-edge ip link show "$IFACE"
    done
else
    check "br-wan: 1 port" bridge_ports br-wan 1
fi
check "br-dmz: 4 porty" bridge_ports br-dmz 4
check "br-core: 15 portów" bridge_ports br-core 15

echo
echo "=== Porty firewalli ==="

check "FW-EDGE: access VLAN 10" \
    access_vlan v-edge-dmz br-dmz 10

check "FW-INTERNAL: access VLAN 10" \
    access_vlan v-int-dmz br-dmz 10

for VLAN in 20 30 40 50 60; do

    check "FW-INTERNAL: trunk VLAN $VLAN" \
        trunk_vlan v-int-core "$VLAN"

done

echo
echo "=== Adresacja i VLAN hostów ==="

while IFS=, read -r HOST ZONE VLAN IFACE IP PREFIX GATEWAY; do

    GATEWAY="${GATEWAY%$'\r'}"

    [[ "$HOST" == "hostname" || -z "$HOST" ]] && continue

    case "$HOST" in

        FW-EDGE|FW-INTERNAL)

            case "$ZONE" in
                VPN-*) continue ;;
            esac

            CONTAINER="${HOST,,}"

            check "$HOST: $IFACE = $IP/$PREFIX" \
                interface_address "$CONTAINER" "$IFACE" "$IP/$PREFIX"

            if [[ -n "$GATEWAY" ]]; then
                check "$HOST: brama $GATEWAY" \
                    default_gateway "$CONTAINER" "$GATEWAY" "$IFACE"
            fi

            continue
            ;;

        FW-*)
            continue
            ;;

    esac

    case "$ZONE:$VLAN" in
        YELLOW:10)
            BRIDGE=br-dmz
            ;;
        BLUE:20|GREEN:30|RED:40|MGMT:50|SOC:60)
            BRIDGE=br-core
            ;;
        *)
            continue
            ;;
    esac

    CONTAINER="${HOST,,}"
    CONTAINER="${CONTAINER//-/}"

    check "$HOST: adres $IP/$PREFIX" \
        interface_address "$CONTAINER" "$IFACE" "$IP/$PREFIX"

    check "$HOST: brama $GATEWAY" \
        default_gateway "$CONTAINER" "$GATEWAY" "$IFACE"

    check "$HOST: access VLAN $VLAN" \
        access_vlan "v-$CONTAINER" "$BRIDGE" "$VLAN"

    if [[ "$ZONE" == "YELLOW" ]]; then

        check "$HOST: trasa do sieci wewnętrznych" \
            yellow_route "$CONTAINER"

    fi

done < "$ROOT/docs/addressing.csv"

echo
echo "=== Polityka bezpieczeństwa ==="

for FW in fw-edge fw-internal; do

    check "$FW: IP forwarding" \
        forwarding_enabled "$FW"

    for CHAIN in input output forward; do

        check "$FW: $CHAIN policy DROP" \
            drop_policy "$FW" "$CHAIN"

    done

done

echo
echo "=== SIEM ==="
check "SIEM-01: rsyslog działa" docker exec siem01 pgrep -x rsyslogd
for FW in fw-edge fw-internal; do
    check "$FW: ulogd działa" docker exec "$FW" pgrep -x ulogd
    check "$FW: rsyslog działa" docker exec "$FW" pgrep -x rsyslogd
done
wazuh_ready() {
    local state
    state=$(docker exec bekom-wazuh-manager /var/ossec/bin/wazuh-control status 2>&1 || true)
    grep -Fq 'wazuh-analysisd is running' <<< "$state" &&
    grep -Fq 'wazuh-logcollector is running' <<< "$state" &&
    grep -Fq 'wazuh-db is running' <<< "$state"
}
check "Wazuh: analysisd, logcollector i db" wazuh_ready
check "SIEM-01: plik logów" docker exec siem01 test -f /var/log/bekom/firewall.log
siem_https_ready() {
    docker exec siem01 ss -H -ltn 'sport = :443' | grep -q '10.10.60.10:443'
}
check "SIEM-01: panel HTTPS nasłuchuje" siem_https_ready
for HOST in dns01 dns02 web01 shared01; do
    check "$HOST: eksport logów mTLS" docker exec "$HOST" pgrep -f "^python3 /run/bekom-siem/forward-host.py $HOST"
done

echo
echo "=== HIDS ==="
hids_active() {
    docker exec hids01 /var/ossec/bin/agent_control -lc |
        grep -F "Name: $1," | grep -q 'Active'
}
for HOST in pc01 pc02 app01; do
    check "$HOST: agent Wazuh aktywny" hids_active "$HOST"
done
hids_listen() {
    docker exec hids01 ss -H -ltn "sport = :$1" | grep -q ":$1"
}
check "HIDS-01: TCP/1514" hids_listen 1514
check "HIDS-01: TCP/1515" hids_listen 1515
check "HIDS-01: eksport alertów mTLS" docker exec hids01 pgrep -f '^python3 -u /run/bekom-siem/forward-alerts.py$'

echo
echo "=== NIDS ==="
check "NIDS-01: Suricata działa jako użytkownik suricata" docker exec nids01 pgrep -u suricata -x "suricata|Suricata-Main"
check "NIDS-01: rsyslog działa" docker exec nids01 pgrep -x rsyslogd
nids_mon() {
    docker exec nids01 ip -j addr show dev "$1" | python3 -c 'import json,sys; p=json.load(sys.stdin)[0]; sys.exit(0 if not p["addr_info"] and {"UP","PROMISC","NOARP"} <= set(p["flags"]) else 1)'
}
check "NIDS-01: mon0 UP/PROMISC/NOARP bez IP" nids_mon mon0
check "NIDS-01: mon1 UP/PROMISC/NOARP bez IP" nids_mon mon1
nids_mirror() {
    local tap=$1 port
    shift
    for port in "$@"; do
        tc filter show dev "$port" ingress pref 29001 | grep -q "$tap" || return 1
    done
    if [[ "$tap" == v-nids-tap1 ]]; then
        tc filter show dev v-int-core ingress pref 29001 | grep -Eq 'vlan_id[[:space:]]+20' || return 1
    fi
}
check "NIDS: mirroring YELLOW" nids_mirror v-nids-tap0 v-edge-dmz v-int-dmz v-dns01 v-proxy01
check "NIDS: mirroring BLUE tylko VLAN 20" nids_mirror v-nids-tap1 v-web01 v-shared01 v-dns02 v-int-core
check "NIDS-01: IP forwarding wyłączony" docker exec nids01 sh -ec 'test "$(cat /proc/sys/net/ipv4/ip_forward)" = 0'

echo
echo "=== Testy komunikacji ==="

check "PC-01 -> PC-02: ICMP ALLOW" \
    ping_allowed pc01 10.10.30.11

check "JUMP-01 -> FW-INTERNAL: ICMP ALLOW" \
    ping_allowed jump01 10.10.50.1

check "PC-01 -> DB-01: ICMP DROP" \
    ping_blocked pc01 10.10.40.10

check "PC-01 -> MGMT: ICMP DROP" \
    ping_blocked pc01 10.10.50.20

echo
echo "========================================"
echo "BEKOM HEALTHCHECK RESULTS"
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $((PASSED + FAILED))"
echo "========================================"

if (( FAILED > 0 )); then
    exit 1
fi

echo "[OK] Infrastruktura lokalna jest gotowa."
