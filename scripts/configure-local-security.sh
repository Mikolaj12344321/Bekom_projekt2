#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# Poczekaj na gotowość oryginalnych entrypointów (zwłaszcza initdb).
# To eliminuje wyścig z restartem sshd w deploy.sh.
wait_port() {
    local c="$1" port="$2" proto="${3:-t}" pid sockets
    for ((i=0; i<180; i++)); do
        pid=$(docker inspect -f '{{.State.Pid}}' "$c")
        if (( pid <= 0 )); then
            docker logs --tail 40 "$c" >&2
            return 1
        fi
        sockets=$(nsenter -t "$pid" -n ss -H -l -n "-$proto" "sport = :$port")
        if [[ -n "$sockets" ]]; then return 0; fi
        sleep 1
    done
    echo "[ERROR] $c: brak nasłuchu $port" >&2
    docker logs --tail 40 "$c" >&2
    return 1
}
for host in dns01 dns02 pc01 pc02 vault01 proxy01 web01 app01 db01 shared01; do
    wait_port "$host" 22
done
wait_port dns01 53 u
wait_port dns02 53 u
wait_port proxy01 443
wait_port web01 443
wait_port app01 8443
wait_port db01 5432
wait_port shared01 445
wait_port siem01 6514

# Uruchamiane przed dołączeniem veth. Reguły używają iifname/oifname.
./hosts/scripts/apply-host-firewalls.sh
./hosts/dns/scripts/apply-dns-firewalls.sh
./hosts/services/scripts/apply-service-firewalls.sh
./access/scripts/deploy.sh admin admin01
./access/scripts/deploy.sh jump jump01 admin01
for host in dns01 proxy01 web01 shared01 dns02 pc01 pc02 app01 db01 vault01 fw-edge fw-internal; do
    ./access/scripts/deploy.sh managed-ssh "$host" admin01
done
# SIEM-01 ma osobny, ograniczony firewall hosta (F15).
./access/scripts/deploy.sh managed-ssh siem01 admin01
pid=$(docker inspect -f '{{.State.Pid}}' siem01)
nsenter -t "$pid" -n nft -c -f security/siem/siem-host.nft
nsenter -t "$pid" -n nft -f security/siem/siem-host.nft
# HIDS: osobny firewall hostowy F17/F16, przed podłączeniem veth.
./access/scripts/deploy.sh managed-ssh hids01 admin01
pid=$(docker inspect -f '{{.State.Pid}}' hids01)
nsenter -t "$pid" -n nft -c -f security/hids/hids-host.nft
nsenter -t "$pid" -n nft -f security/hids/hids-host.nft
# NIDS ma oddzielną politykę: zarządzanie i mTLS przez eth0, TAP tylko odbiorcze.
./access/scripts/deploy.sh managed-ssh nids01 admin01
pid=$(docker inspect -f '{{.State.Pid}}' nids01)
nsenter -t "$pid" -n nft -c -f security/nids/nids-host.nft
nsenter -t "$pid" -n nft -f security/nids/nids-host.nft
# Skaner pozostaje do oddzielnej integracji.
./access/scripts/deploy.sh managed scan01 admin01
