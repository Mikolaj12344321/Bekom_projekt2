#!/usr/bin/env bash
# Test rzeczywistych usług po make up; bez podmiany nasłuchów i reguł.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
[[ $EUID -eq 0 ]] || { echo "[ERROR] Wymagane sudo."; exit 1; }
case "${1:-}" in
    "") export BEKOM_LOCAL_ONLY=0 ;;
    --local-only) export BEKOM_LOCAL_ONLY=1 ;;
    *) echo "Użycie: $0 [--local-only]"; exit 2 ;;
esac
PASS=0 FAIL=0
check() {
    local label="$1"; shift
    if "$@"; then
        printf '[PASS] %s\n' "$label"
        PASS=$((PASS+1))
    else
        printf '[FAIL] %s\n' "$label"
        FAIL=$((FAIL+1))
    fi
}
tcp() {
    docker exec "$1" python3 -c 'import socket,sys; s=socket.create_connection((sys.argv[1],int(sys.argv[2])),3); s.close()' "$2" "$3"
}
blocked() {
    # Rozróżnienie timeout (DROP), odmowa (REJECT) i błąd lokalny.
    docker exec "$1" python3 -c '
import socket,sys
try:
    s=socket.create_connection((sys.argv[1],int(sys.argv[2])),3)
except TimeoutError: sys.exit(0)
except OSError as e: print(e); sys.exit(2)
else: s.close(); sys.exit(1)
' "$2" "$3"
}
deny() {
    local src="$1" dst="$2" ip="$3" port="$4"
    tcp "$dst" 127.0.0.1 "$port" && blocked "$src" "$ip" "$port"
}
status_is() {
    local host="$1" url="$2" want="$3" got
    shift 3
    got=$(docker exec "$host" curl -sS --connect-timeout 4 --max-time 10 -o /dev/null -w '%{http_code}' "$@" "$url") || return 1
    [[ "$got" == "$want" ]]
}
app_records() {
    local host="$1" url="$2"
    docker exec "$host" curl -fsS --connect-timeout 4 --max-time 15 "$url" |
        grep -F 'BEKOM-REC-01' >/dev/null
}
dns_record() {
    [[ "$(docker exec pc01 dig +short +time=2 +tries=1 web01.bekom.test A)" == 10.10.20.10 ]]
}
ssh_ok() {
    docker exec -u admin admin01 ssh -o BatchMode=yes "$1" 'test "$(id -un)" = admin'
}
host_drop() {
    local h="$1" pid rules
    pid=$(docker inspect -f '{{.State.Pid}}' "$h") || return 1
    rules=$(nsenter -t "$pid" -n nft list chain inet bekom_host input) || return 1
    grep -F 'policy drop;' <<< "$rules" >/dev/null
}
handshake() {
    local hs
    hs=$(docker exec fw-edge wg show "$1" latest-handshakes | awk '{print $2}') || return 1
    [[ "$hs" =~ ^[0-9]+$ ]] && (( hs > 0 && $(date +%s) - hs < 180 ))
}

check "Topologia i podstawowa polityka" ./scripts/healthcheck.sh
for host in pc01 pc02 dns01 dns02 proxy01 web01 shared01 app01 db01 vault01 jump01 admin01; do
    check "$host: hostowy input DROP" host_drop "$host"
done
check "F09/F10 DNS: PC-01 -> DNS-02 -> DNS-01" dns_record
check "F07/F06/F11 PC-01 -> WEB -> APP -> DB (TLS)" app_records pc01 https://10.10.20.10/app
check "F07 PC-02 -> WEB (TLS)" status_is pc02 https://10.10.20.10/public 200
check "F08 PC-01 -> SMB" tcp pc01 10.10.20.20 445
check "F99 PC-01 -> DB TCP/5432 DROP" deny pc01 db01 10.10.40.10 5432
check "F99 PC-01 -> APP TCP/8443 DROP (ten sam VLAN)" deny pc01 app01 10.10.30.20 8443
check "F99 PC-01 -> JUMP SSH DROP" deny pc01 jump01 10.10.50.10 22
check "F99 WEB -> SHARED SMB DROP (ten sam VLAN)" deny web01 shared01 10.10.20.20 445
for target in 10.10.30.10 10.10.40.10 10.10.40.20 10.10.10.1 10.10.50.1; do
    check "F12/F13 ProxyJump -> $target" ssh_ok "$target"
done

if docker inspect -f '{{.State.Running}}' remote01 2>/dev/null | grep -Fx true >/dev/null; then
    for iface in wg-branch wg-cloud wg-remote; do
        check "F01 handshake $iface" handshake "$iface"
    done
    check "F02 WAN DNAT -> public HTTPS" status_is remote01 https://192.0.2.10/public 200 --interface 192.0.2.40
    check "F02 WAN -> /app HTTP 403" status_is remote01 https://192.0.2.10/app 403 --interface 192.0.2.40
    for host in branch01 cloud01 remote01; do
        check "F03 $host -> PROXY (TLS)" status_is "$host" https://10.10.10.20/public 200
        check "F03 $host -> /app bez uwierzytelnienia HTTP 401" status_is "$host" https://10.10.10.20/app 401
    done
    # Nie zapisuj hasła w logu, argumentach procesu curl ani w Git.
    vpn_auth() {
        local pass
        pass=$(cat hosts/services/.runtime/secrets/vpn_app_user.pass) || return 1
        printf 'user = "vpn_app_user:%s"\n' "$pass" |
            docker exec -i remote01 curl -fsS --config - --connect-timeout 4 --max-time 15 https://10.10.10.20/app |
            grep -F 'BEKOM-REC-01' >/dev/null
    }
    check "F03 VPN -> /app z autoryzacją i rekordami DB" vpn_auth
    for spec in branch01=10.20.10.10 cloud01=10.30.10.10 remote01=10.40.10.10; do
        check "F04 PROXY -> ${spec%=*}: HTTPS 8443" status_is proxy01 "https://${spec#*=}:8443/health" 200 --cacert /etc/ssl/bekom-proxy/ca.crt
    done
    check "F13 ProxyJump -> FW-BRANCH" ssh_ok 10.20.10.1
    check "F13 ProxyJump -> FW-CLOUD" ssh_ok 10.30.10.1
else
    echo "[INFO] VPN nieuruchomiony: testy lokalne (nie odbiór całej topologii)."
fi
printf '\nPASSED: %d\nFAILED: %d\nTOTAL:  %d\n' "$PASS" "$FAIL" "$((PASS+FAIL))"
(( FAIL == 0 ))
