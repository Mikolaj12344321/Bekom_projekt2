#!/usr/bin/env bash
set -Eeuo pipefail
[[ $EUID -eq 0 ]] || exit 1

DMZ=(v-edge-dmz v-int-dmz v-dns01 v-proxy01)
BLUE=(v-web01 v-shared01 v-dns02)
TRUNK=v-int-core
TAPS=(v-nids-tap0 v-nids-tap1)
PREF=29001
OWNER=BEKOM-NIDS

owns() { [[ -e "/sys/class/net/$1/ifalias" && "$(cat "/sys/class/net/$1/ifalias")" == "$2" ]]; }
exists() { ip link show dev "$1" >/dev/null 2>&1; }

cleanup() {
    local rc=0 p tap protocol
    # Usuwamy tylko nasz filtr z portów BEKOM, bez kasowania cudzych qdisc/filtrów.
    for p in "${DMZ[@]}" "${BLUE[@]}" "$TRUNK"; do
        exists "$p" || continue
        owns "$p" BEKOM || continue
        if tc filter show dev "$p" ingress pref "$PREF" 2>/dev/null | grep -Eq 'v-nids-tap[01]'; then
            protocol=all
            [[ "$p" != "$TRUNK" ]] || protocol=802.1Q
            tc filter del dev "$p" ingress protocol "$protocol" pref "$PREF" || rc=1
        fi
    done
    for tap in "${TAPS[@]}"; do
        exists "$tap" || continue
        if owns "$tap" "$OWNER"; then
            ip link del dev "$tap" || rc=1
        else
            echo "[ERROR] Obcy port $tap – nie usuwam." >&2
            rc=1
        fi
    done
    return "$rc"
}

offloads() {
    local dev=$1 feature
    shift
    for feature in gro gso tso lro rx tx sg; do
        "$@" ethtool -K "$dev" "$feature" off >/dev/null 2>&1 || true
    done
    # Fixed/off is OK; refuse active aggregation/segmentation on TAP.
    "$@" ethtool -k "$dev" | awk '
        /^(generic-receive-offload|generic-segmentation-offload|tcp-segmentation-offload|large-receive-offload):/ {
            seen++; if ($2 != "off") bad=1
        }
        END { exit (seen != 4 || bad) }'
}

start() {
    local pid i tap peer p
    pid=$(docker inspect -f '{{.State.Pid}}' nids01)
    (( pid > 0 ))
    for p in "${DMZ[@]}" "${BLUE[@]}" "$TRUNK"; do
        owns "$p" BEKOM || { echo "[ERROR] Port $p nie należy do BEKOM."; return 1; }
        if tc qdisc show dev "$p" | grep -qw clsact; then
            echo "[ERROR] $p ma istniejący clsact; nie nadpisuję konfiguracji." >&2
            return 1
        fi
    done
    for tap in "${TAPS[@]}" v-nids-mon0 v-nids-mon1; do
        if exists "$tap"; then
            echo "[ERROR] Konflikt nazwy $tap." >&2
            return 1
        fi
    done
    # Po walidacji kolizji rollback usuwa wyłącznie nasze porty/filtry.
    trap 'rc=$?; trap - ERR; cleanup || true; exit "$rc"' ERR
    for i in 0 1; do
        tap="v-nids-tap$i"
        peer="v-nids-mon$i"
        ip link add dev "$tap" type veth peer name "$peer"
        ip link set dev "$tap" alias "$OWNER"
        sysctl -qw "net.ipv6.conf.$tap.disable_ipv6=1"
        ip link set dev "$tap" arp off
        ip link set dev "$tap" up
        ip link set dev "$peer" netns "$pid"
        nsenter -t "$pid" -n ip link set dev "$peer" name "mon$i"
        nsenter -t "$pid" -n sysctl -qw "net.ipv6.conf.mon$i.disable_ipv6=1"
        nsenter -t "$pid" -n ip addr flush dev "mon$i"
        nsenter -t "$pid" -n ip link set dev "mon$i" arp off promisc on up
        offloads "$tap"
        offloads "mon$i" nsenter -t "$pid" -n
        # Hostowy koniec nie jest portem żadnego bridge'a. Nawet ramki
        # AF_PACKET nadane przez sensor zostaną odrzucone na tym ingress.
        tc qdisc add dev "$tap" clsact
        tc filter add dev "$tap" ingress protocol all pref 1 matchall action drop
    done
    for p in "${DMZ[@]}"; do
        tc qdisc add dev "$p" clsact
        tc filter add dev "$p" ingress protocol all pref "$PREF" matchall skip_hw \
            action mirred egress mirror dev v-nids-tap0
    done
    for p in "${BLUE[@]}"; do
        tc qdisc add dev "$p" clsact
        tc filter add dev "$p" ingress protocol all pref "$PREF" matchall skip_hw \
            action mirred egress mirror dev v-nids-tap1
    done
    tc qdisc add dev "$TRUNK" clsact
    tc filter add dev "$TRUNK" ingress protocol 802.1Q pref "$PREF" flower skip_hw vlan_id 20 \
        action mirred egress mirror dev v-nids-tap1
    trap - ERR
    echo "[OK] NIDS: YELLOW ingress wszystkich portów, BLUE ingress access i trunk VLAN 20."
}
case "${1:-}" in
    start) start ;;
    stop) cleanup ;;
    *) echo "Użycie: $0 start|stop" >&2; exit 2 ;;
esac
