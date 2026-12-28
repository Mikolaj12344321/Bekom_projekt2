#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
[[ "${BEKOM_LOCAL_ONLY:-0}" != 1 ]] || exit 0
PKI="$ROOT/hosts/services/.runtime/pki"
for spec in branch01=10.20.10.10 cloud01=10.30.10.10 remote01=10.40.10.10; do
    c="${spec%=*}" ip="${spec#*=}"
    # Certyfikat i klucz danego endpointu, żaden klucz CA.
    docker exec "$c" install -d -m 700 -o nobody /run/bekom-f04
    docker cp "$PKI/$c.crt" "$c:/run/bekom-f04/server.crt"
    docker cp "$PKI/$c.key" "$c:/run/bekom-f04/server.key"
    docker cp "$ROOT/vpn/remote-service.py" "$c:/run/bekom-f04/service.py"
    docker exec "$c" chown nobody /run/bekom-f04/server.key /run/bekom-f04/server.crt
    docker exec "$c" chmod 600 /run/bekom-f04/server.key
    docker exec "$c" chmod 644 /run/bekom-f04/server.crt
    # REMOTE ma już własny firewall wg0. Dla pozostałych endpointów
    # ograniczamy dodatkowo ruch przychodzący w ich namespace.
    if [[ "$c" != remote01 ]]; then
        pid=$(docker inspect -f '{{.State.Pid}}' "$c")
        nsenter -t "$pid" -n nft -f - <<'NFT'
table inet bekom_site_host {
    chain input {
        type filter hook input priority filter; policy drop;
        iifname "lo" accept
        ct state invalid counter drop
        ct state established,related counter accept
        iifname "eth0" ip saddr 10.10.10.20 tcp dport 8443 ct state new counter accept
        counter drop
    }
    chain forward {
        type filter hook forward priority filter; policy drop;
    }
}
NFT
    fi
    docker exec -d -u nobody "$c" python3 /run/bekom-f04/service.py "$c" "$ip"
    ok=0
    for _ in {1..15}; do
        if docker exec proxy01 curl -fsS --cacert /etc/ssl/bekom-proxy/ca.crt \
            --connect-timeout 2 --max-time 4 "https://$ip:8443/health" >/dev/null; then
            ok=1; break
        fi
        sleep 1
    done
    [[ "$ok" == 1 ]] || { echo "[ERROR] F04: brak HTTPS $c."; exit 1; }
    echo "[OK] F04: $c działa po zweryfikowanym TLS."
done
