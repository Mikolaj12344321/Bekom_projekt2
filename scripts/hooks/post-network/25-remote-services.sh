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
    docker exec -d -u nobody "$c" sh -c '
        exec python3 -u /run/bekom-f04/service.py "$1" "$2" \
            > /run/bekom-f04/service.log 2>&1
    ' sh "$c" "$ip"

    echo "[INFO] Oczekiwanie na nasłuch HTTPS: $c"
    pid=$(docker inspect -f '{{.State.Pid}}' "$c")
    deadline=$((SECONDS + 120))
    ready=0
    while (( SECONDS < deadline )); do
        if nsenter -t "$pid" -n ss -H -ltn 'sport = :8443' |
            grep -Fq "$ip:8443"; then
            ready=1
            break
        fi
        sleep 2
    done
    if [[ "$ready" != 1 ]]; then
        echo "[ERROR] $c: brak nasłuchu TCP/8443."
        timeout 15s docker exec "$c" cat /run/bekom-f04/service.log || true
        nsenter -t "$pid" -n ip -br addr || true
        exit 1
    fi
    echo "[OK] $c: serwer HTTPS nasłuchuje."

    deadline=$((SECONDS + 120))
    ok=0
    last_error=""
    while (( SECONDS < deadline )); do
        if last_error=$(timeout 20s docker exec proxy01 curl -fsS \
            --cacert /etc/ssl/bekom-proxy/ca.crt \
            --connect-timeout 4 --max-time 10 "https://$ip:8443/health" 2>&1); then
            ok=1
            break
        fi
        sleep 2
    done
    if [[ "$ok" != 1 ]]; then
        echo "[ERROR] F04: brak HTTPS $c."
        echo "$last_error"
        timeout 15s docker exec "$c" cat /run/bekom-f04/service.log || true
        nsenter -t "$pid" -n ss -ltn || true
        nsenter -t "$pid" -n ip route || true
        exit 1
    fi
    echo "[OK] F04: $c działa po zweryfikowanym TLS."
done
