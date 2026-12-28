#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
RUNTIME="$ROOT/hosts/services/.runtime"
COMPOSE_NONE="$ROOT/hosts/services/compose.yaml"
COMPOSE_DEV="$ROOT/hosts/services/compose-dev.yaml"
NET="bekom-services-dev_svcnet"

PASSED=0
FAILED=0

cleanup() {
    docker rm -f bekom-svcdev-wan bekom-svcdev-vpn bekom-svcdev-pc01 >/dev/null 2>&1 || true
    docker compose -f "$COMPOSE_DEV" down >/dev/null 2>&1 || true
    docker compose -f "$COMPOSE_NONE" down >/dev/null 2>&1 || true
}

trap cleanup EXIT

pass() {
    echo "[PASS] $1"
    PASSED=$((PASSED + 1))
}

fail() {
    echo "[FAIL] $1"
    FAILED=$((FAILED + 1))
}

check() {
    local DESC="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        pass "$DESC"
    else
        fail "$DESC"
    fi
}

check_fail() {
    local DESC="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        fail "$DESC"
    else
        pass "$DESC"
    fi
}

echo "=== 1. Generowanie lokalnego PKI i sekretów runtime ==="
"$ROOT/hosts/services/scripts/init-runtime.sh"

echo "=== 2. Budowanie obrazów usług biznesowych ==="
docker compose -f "$COMPOSE_NONE" build

echo "=== 3. Weryfikacja startu w network_mode: none ==="
docker compose -f "$COMPOSE_NONE" up -d
sleep 3

check "proxy01: nasłuch TCP/443 i TCP/22 w network_mode=none" \
    docker exec proxy01 sh -c 'ss -tln | grep -q ":443 " && ss -tln | grep -q ":22 "'
check "web01: nasłuch TCP/443 i TCP/22 w network_mode=none" \
    docker exec web01 sh -c 'ss -tln | grep -q ":443 " && ss -tln | grep -q ":22 "'
check "app01: nasłuch TCP/8443 i TCP/22 w network_mode=none" \
    docker exec app01 sh -c 'ss -tln | grep -q ":8443 " && ss -tln | grep -q ":22 "'
check "db01: nasłuch TCP/5432 i TCP/22 w network_mode=none" \
    docker exec db01 sh -c 'ss -tln | grep -q ":5432 " && ss -tln | grep -q ":22 "'
check "shared01: nasłuch TCP/445 i brak NetBIOS 137-139 w network_mode=none" \
    docker exec shared01 sh -c 'ss -tln | grep -q ":445 " && ! ss -tuln | grep -Eq ":(137|138|139) "'

docker compose -f "$COMPOSE_NONE" down

echo "=== 4. Testy end-to-end na tymczasowej sieci usług ==="
docker compose -f "$COMPOSE_DEV" up -d
sleep 3

for C in bekom-svcdev-db01 bekom-svcdev-app01 bekom-svcdev-web01 bekom-svcdev-proxy01 bekom-svcdev-shared01; do
    docker exec "$C" nft -f /etc/nftables.d/host.nft
done

docker run -d --name bekom-svcdev-wan --network "$NET" --ip 10.99.99.100 \
    -v "$RUNTIME/pki:/run/bekom-pki:ro" \
    --entrypoint sleep bekom/service-shared:1.0 3600 >/dev/null

docker run -d --name bekom-svcdev-vpn --network "$NET" --ip 10.40.10.10 \
    -v "$RUNTIME/pki:/run/bekom-pki:ro" -v "$RUNTIME/secrets:/run/bekom-secrets:ro" \
    --entrypoint sleep bekom/service-shared:1.0 3600 >/dev/null

docker run -d --name bekom-svcdev-pc01 --network "$NET" --ip 10.10.30.10 \
    -v "$RUNTIME/pki:/run/bekom-pki:ro" -v "$RUNTIME/secrets:/run/bekom-secrets:ro" \
    --entrypoint sleep bekom/service-app:1.0 3600 >/dev/null

VPN_PASS="$(tr -d '\r\n' < "$RUNTIME/secrets/vpn_app_user.pass")"
SMB_PASS="$(tr -d '\r\n' < "$RUNTIME/secrets/smb_user.pass")"
DB_PASS="$(tr -d '\r\n' < "$RUNTIME/secrets/db_app_reader.pass")"

check "WAN -> PROXY-01 /public: zwraca 200 OK po zweryfikowanym TLS" \
    docker exec bekom-svcdev-wan curl -fsS --cacert /run/bekom-pki/ca.crt --resolve proxy01.bekom.test:443:10.10.10.20 https://proxy01.bekom.test/public

check "WAN -> PROXY-01 /app: dostęp zablokowany (403 Forbidden)" \
    docker exec bekom-svcdev-wan sh -c 'test "$(curl -s -o /dev/null -w "%{http_code}" --cacert /run/bekom-pki/ca.crt --resolve proxy01.bekom.test:443:10.10.10.20 https://proxy01.bekom.test/app)" = "403"'

check "VPN (REMOTE-01) -> PROXY-01 /app bez poświadczeń: odrzucone (401 Unauthorized)" \
    docker exec bekom-svcdev-vpn sh -c 'test "$(curl -s -o /dev/null -w "%{http_code}" --cacert /run/bekom-pki/ca.crt --resolve proxy01.bekom.test:443:10.10.10.20 https://proxy01.bekom.test/app)" = "401"'

check "VPN (REMOTE-01) -> PROXY-01 -> WEB-01 -> APP-01 -> DB-01 (/app z kontem vpn_app_user): pełny łańcuch zwraca rekordy z bazy bekom" \
    docker exec bekom-svcdev-vpn sh -c "curl -fsS -u 'vpn_app_user:$VPN_PASS' --cacert /run/bekom-pki/ca.crt --resolve proxy01.bekom.test:443:10.10.10.20 https://proxy01.bekom.test/app | grep -q 'BEKOM-REC-01'"

check "PC-01 -> WEB-01 -> APP-01 -> DB-01 (/app): dostęp z biura działa po zweryfikowanym TLS" \
    docker exec bekom-svcdev-pc01 sh -c "curl -fsS --cacert /run/bekom-pki/ca.crt --resolve web01.bekom.test:443:10.10.20.10 https://web01.bekom.test/app | grep -q 'BEKOM-REC-02'"

check_fail "PC-01 -> APP-01:8443 bezpośrednio (ten sam VLAN 30): zablokowane przez firewall hostowy APP-01" \
    docker exec bekom-svcdev-pc01 curl -fsS --connect-timeout 2 --cacert /run/bekom-pki/ca.crt https://10.10.30.20:8443/health

check_fail "PC-01 -> DB-01:5432 bezpośrednio: zablokowane przez firewall hostowy DB-01" \
    docker exec bekom-svcdev-pc01 nc -z -w 1 10.10.40.10 5432

check "APP-01 -> DB-01 (app_reader): SELECT dozwolony" \
    docker exec -e PGPASSWORD="$DB_PASS" bekom-svcdev-app01 psql "host=10.10.40.10 port=5432 dbname=bekom user=app_reader sslmode=verify-full sslrootcert=/etc/ssl/bekom-app/ca.crt" -c "SELECT code FROM public.service_records;"

check_fail "APP-01 -> DB-01 (app_reader): INSERT odrzucony (brak uprawnień zapisu)" \
    docker exec -e PGPASSWORD="$DB_PASS" bekom-svcdev-app01 psql -v ON_ERROR_STOP=1 "host=10.10.40.10 port=5432 dbname=bekom user=app_reader sslmode=verify-full sslrootcert=/etc/ssl/bekom-app/ca.crt" -c "INSERT INTO public.service_records(code,title,classification) VALUES ('X','X','X');"

check_fail "APP-01 -> DB-01 (postgres po sieci): logowanie odrzucone przez pg_hba.conf" \
    docker exec bekom-svcdev-app01 psql -v ON_ERROR_STOP=1 "host=10.10.40.10 port=5432 dbname=bekom user=postgres sslmode=require" -c "SELECT 1;"

check_fail "PC-01 -> SHARED-01: dostęp anonimowy SMB odrzucony" \
    docker exec bekom-svcdev-vpn smbclient -N //10.10.20.20/office -c "ls"

# Dodanie smbclient na hoście w podsieci PC-01 (10.10.30.10): test konta smb_user i blokady anonimowej z 10.10.30.10.
docker rm -f bekom-svcdev-pc01 >/dev/null 2>&1
docker run -d --name bekom-svcdev-pc01 --network "$NET" --ip 10.10.30.10 \
    -v "$RUNTIME/pki:/run/bekom-pki:ro" -v "$RUNTIME/secrets:/run/bekom-secrets:ro" \
    --entrypoint sleep bekom/service-shared:1.0 3600 >/dev/null

check_fail "PC-01 (10.10.30.10) -> SHARED-01: dostęp anonimowy SMB odrzucony" \
    docker exec bekom-svcdev-pc01 smbclient -N --option="client min protocol=SMB3" //10.10.20.20/office -c "ls"

check "PC-01 (10.10.30.10) -> SHARED-01: uwierzytelniony dostęp SMB3 (smb_user) działa" \
    docker exec bekom-svcdev-pc01 sh -c "smbclient --option='client min protocol=SMB3' --option='client smb encrypt=required' //10.10.20.20/office -U 'smb_user%$SMB_PASS' -c 'ls' | grep -q 'README-BEKOM.txt'"

echo
echo "=== PODSUMOWANIE ==="
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $((PASSED + FAILED))"

if (( FAILED > 0 )); then
    exit 1
fi

echo "[OK] Wszystkie testy usług biznesowych zakończone powodzeniem."
