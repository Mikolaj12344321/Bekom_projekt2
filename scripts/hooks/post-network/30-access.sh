#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DEPLOY="$ROOT/access/scripts/deploy.sh"
entries=(10.10.50.10=jump01 10.10.10.1=fw-edge 10.10.50.1=fw-internal)
while IFS=, read -r host zone vlan iface ip prefix gateway; do
    case "$zone" in YELLOW|BLUE|GREEN|RED|SOC) ;; *) continue ;; esac
    [[ "$host" != FW-* ]] || continue
    c="${host,,}"; c="${c//-/}"
    entries+=("$ip=$c")
done < "$ROOT/docs/addressing.csv"
if [[ "${BEKOM_LOCAL_ONLY:-0}" != 1 ]]; then
    for fw in fw-branch fw-cloud; do
        "$DEPLOY" managed-ssh "$fw" admin01
    done
    entries+=(10.20.10.1=fw-branch 10.30.10.1=fw-cloud)
fi
"$DEPLOY" known-hosts admin01 "${entries[@]}"
# CA publiczne, bez kluczy i haseł. Systemowy trust store klientów.
clients=(pc01 pc02)
if [[ "${BEKOM_LOCAL_ONLY:-0}" != 1 ]]; then
    clients+=(branch01 cloud01 remote01)
fi
for c in "${clients[@]}"; do
    docker exec -i "$c" sh -ec 'cat > /usr/local/share/ca-certificates/bekom-lab.crt; update-ca-certificates' < "$ROOT/hosts/services/.runtime/pki/ca.crt"
done
# DNS w kontenerach network_mode:none jest zarządzany jawnie po podłączeniu.
for c in pc01 pc02 app01 web01 shared01; do
    docker exec "$c" sh -ec 'printf "nameserver 10.10.20.53\nsearch bekom.test\n" > /etc/resolv.conf'
done
docker exec proxy01 sh -ec 'printf "nameserver 10.10.10.10\nsearch bekom.test\n" > /etc/resolv.conf'
