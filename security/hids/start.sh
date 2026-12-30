#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
[[ $EUID -eq 0 ]] || exit 1
stage=runtime
TMP=$(mktemp -d)
chmod 700 "$TMP"
trap 'rm -rf -- "$TMP"' EXIT
diagnostics() {
    local rc=$1 line=$2
    trap - ERR
    echo "[ERROR] HIDS: etap=$stage linia=$line rc=$rc" >&2
    for host in hids01 pc01 pc02 app01; do
        timeout 10s docker exec "$host" sh -c 'tail -n 25 /var/ossec/logs/ossec.log 2>/dev/null || true' >&2 || true
    done
    timeout 10s docker exec hids01 ss -ltn >&2 || true
    exit "$rc"
}
trap 'diagnostics "$?" "$LINENO"' ERR
put() {
    local host=$1 src=$2 dest=$3 mode=$4 group=${5:-root}
    docker exec -i "$host" sh -ec 'umask 077; cat > "$1"; chown "root:$3" "$1"; chmod "$2" "$1"' sh "$dest" "$mode" "$group" < "$src"
}

# Oddzielna efemeryczna PKI enrollmentu, niezależna od mTLS SIEM.
umask 077
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -sha256 -subj '/CN=BEKOM HIDS enrollment CA' \
    -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -keyout "$TMP/ca.key" -out "$TMP/ca.crt" >/dev/null 2>&1
openssl req -new -newkey rsa:2048 -nodes -subj '/CN=hids01.bekom.test' \
    -keyout "$TMP/server.key" -out "$TMP/server.csr" >/dev/null 2>&1
printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName=IP:10.10.60.20,DNS:hids01.bekom.test\n' > "$TMP/ext"
openssl x509 -req -in "$TMP/server.csr" -CA "$TMP/ca.crt" -CAkey "$TMP/ca.key" \
    -set_serial "0x$(openssl rand -hex 16)" -days 30 -sha256 -extfile "$TMP/ext" -out "$TMP/server.crt" >/dev/null 2>&1
openssl rand -hex 32 > "$TMP/pass"

echo "=== BEKOM HIDS: dedykowany Wazuh Manager ==="
stage=manager
put hids01 "$TMP/server.crt" /var/ossec/etc/bekom-enroll.crt 640 wazuh
put hids01 "$TMP/server.key" /var/ossec/etc/bekom-enroll.key 640 wazuh
put hids01 "$TMP/pass" /var/ossec/etc/authd.pass 640 wazuh
docker exec -i hids01 python3 - manager < security/hids/configure.py
# Niewielki lab: ograniczenie współbieżności; brak zmiany progu alertów.
docker exec hids01 sh -ec 'printf "\nanalysisd.event_threads=1\nanalysisd.rule_matching_threads=1\n" >> /var/ossec/etc/local_internal_options.conf'
docker exec hids01 /var/ossec/bin/wazuh-analysisd -t
docker exec hids01 /var/ossec/bin/wazuh-control start
ready=0
for ((i=0;i<60;i++)); do
    if docker exec hids01 ss -H -ltn 'sport = :1514' | grep -q ':1514' &&
       docker exec hids01 ss -H -ltn 'sport = :1515' | grep -q ':1515'; then
        ready=1
        break
    fi
    sleep 3
done
[[ "$ready" == 1 ]]
echo "[OK] HIDS-01: TCP/1514 i TCP/1515 nasłuchują."

for host in pc01 pc02 app01; do
    stage="enrollment:$host"
    docker exec "$host" install -d -m 755 /etc/bekom-hids-probe
    put "$host" "$TMP/ca.crt" /var/ossec/etc/bekom-enroll-ca.crt 644 wazuh
    put "$host" "$TMP/pass" /var/ossec/etc/authd.pass 640 wazuh
    docker exec -i "$host" python3 - "$host" < security/hids/configure.py
    # Hasło zostaje odczytane z pliku, nie trafia do argv ani logu polecenia.
    timeout 60s docker exec "$host" /var/ossec/bin/agent-auth \
        -m 10.10.60.20 -p 1515 -A "$host" -v /var/ossec/etc/bekom-enroll-ca.crt
    docker exec "$host" sh -ec 'test -s /var/ossec/etc/client.keys; rm -f /var/ossec/etc/authd.pass'
    docker exec "$host" /var/ossec/bin/wazuh-control start
    echo "[OK] $host: zarejestrowano rzeczywistego agenta Wazuh."
done
stage=agents
ready=0
for ((i=0;i<90;i++)); do
    status=$(docker exec hids01 /var/ossec/bin/agent_control -lc)
    if grep -F 'Name: pc01,' <<< "$status" | grep -q 'Active' &&
       grep -F 'Name: pc02,' <<< "$status" | grep -q 'Active' &&
       grep -F 'Name: app01,' <<< "$status" | grep -q 'Active'; then
        ready=1
        break
    fi
    sleep 3
done
[[ "$ready" == 1 ]]
printf '%s\n' "$status"
stage=exports
CERTS="$ROOT/security/siem/.runtime/certs"
docker exec hids01 install -d -m 700 /run/bekom-siem
for item in ca.crt hids01.crt hids01.key; do
    put hids01 "$CERTS/$item" "/run/bekom-siem/$item" 600
done
put hids01 "$ROOT/security/hids/forward-alerts.py" /run/bekom-siem/forward-alerts.py 700
docker exec -d hids01 sh -ec 'exec python3 -u /run/bekom-siem/forward-alerts.py >> /run/bekom-siem/hids-forward.log 2>&1'
ready=0
for ((i=0;i<30;i++)); do
    if docker exec hids01 pgrep -f '^python3 -u /run/bekom-siem/forward-alerts.py$' >/dev/null; then
        ready=1
        break
    fi
    sleep 1
done
[[ "$ready" == 1 ]]
echo "[OK] HIDS-01: alerty agentów -> SIEM po mTLS."
