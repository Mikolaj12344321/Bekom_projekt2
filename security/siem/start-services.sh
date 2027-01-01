#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
CERTS="$ROOT/security/siem/.runtime/certs"
MANAGER=bekom-wazuh-manager
stage="preflight"
host=""
diagnostics() {
    local rc=$1 line=$2
    trap - ERR
    echo "[ERROR] F14/F16: etap=$stage, linia=$line, rc=$rc" >&2
    # Przed rollbackiem pokaż diagnostykę, ale nigdy zawartość kluczy.
    timeout 15s docker exec siem01 sh -c         'ls -ld /var/log/bekom /var/log/wazuh-alerts; ls -l /var/log/wazuh-alerts/alerts.json 2>/dev/null || true; if test -f /var/log/bekom-dashboard-start.log; then tail -n 40 /var/log/bekom-dashboard-start.log; fi; ss -ltn' >&2 || true
    if [[ -n "$host" ]]; then
        timeout 15s docker exec "$host" sh -c             'if test -f /run/bekom-siem/forward-host.status.log; then tail -n 40 /run/bekom-siem/forward-host.status.log; fi' >&2 || true
    fi
    exit "$rc"
}
trap 'diagnostics "$?" "$LINENO"' ERR

echo "=== BEKOM F14/F16: panel SIEM i logi usług ==="
stage="logi kolektora"
echo "[INFO] Przygotowanie plików logów."
docker exec siem01 sh -ec 'touch /var/log/bekom/hosts.log; chmod 644 /var/log/bekom/hosts.log'

stage="certyfikat administratora"
echo "[INFO] Instalacja certyfikatu administratora."
# Certyfikat administratora nie trafia do JUMP-01 ani do innych hostów.
docker exec admin01 install -d -m 700 -o admin -g admin /home/admin/.bekom-siem
for item in ca.crt admin01.crt admin01.key; do
    docker exec -i admin01 sh -ec "umask 077; cat > /home/admin/.bekom-siem/$item; chown admin:admin /home/admin/.bekom-siem/$item; chmod 600 /home/admin/.bekom-siem/$item" < "$CERTS/$item"
done

stage="uprawnienia alertów Wazuh"
echo "[INFO] Weryfikacja uprawnień wolumenu alertów Wazuh."
# Zapis tylko po stronie Wazuh; kolektor ma wolumen RO.
docker exec "$MANAGER" sh -ec 'test -d /var/ossec/logs/alerts; chmod g+rx /var/ossec/logs/alerts; if [ -f /var/ossec/logs/alerts/alerts.json ]; then chmod g+r /var/ossec/logs/alerts/alerts.json; fi'

stage="panel HTTPS"
echo "[INFO] Uruchamianie panelu HTTPS."
docker exec siem01 sh -ec ': > /var/log/bekom-dashboard-start.log'
docker exec -d siem01 sh -ec 'exec python3 -u /opt/bekom/dashboard.py >> /var/log/bekom-dashboard-start.log 2>&1'
pid=$(docker inspect -f '{{.State.Pid}}' siem01)
deadline=$((SECONDS + 120))
ready=0
while (( SECONDS < deadline )); do
    if nsenter -t "$pid" -n ss -H -ltn 'sport = :443' | grep -Fq '10.10.60.10:443' &&
       timeout 15s docker exec siem01 grep -Fxq BEKOM-DASHBOARD-READY /var/log/bekom-dashboard-start.log; then
        ready=1
        break
    fi
    sleep 2
done
if [[ "$ready" != 1 ]]; then
    echo "[ERROR] Panel nie osiągnął gotowości." >&2
    diagnostics 1 "$LINENO"
fi
echo "[OK] Panel HTTPS uruchomiony."

for host in dns01 dns02 web01 shared01; do
    stage="eksport logów $host"
    echo "[INFO] Konfiguracja eksportu logów: $host"
    docker exec "$host" install -d -m 700 /run/bekom-siem
    for item in ca.crt "$host.crt" "$host.key"; do
        docker exec -i "$host" sh -ec "umask 077; cat > /run/bekom-siem/$item" < "$CERTS/$item"
    done
    docker exec -i "$host" sh -ec 'cat > /run/bekom-siem/forward-host.py; chmod 700 /run/bekom-siem/forward-host.py' < "$ROOT/security/siem/forward-host.py"
    docker exec -d "$host" sh -ec 'exec python3 /run/bekom-siem/forward-host.py "$1" >> /run/bekom-siem/forward-host.status.log 2>&1' sh "$host"
    deadline=$((SECONDS + 120))
    ready=0
    while (( SECONDS < deadline )); do
        if timeout 15s docker exec "$host" pgrep -f "^python3 /run/bekom-siem/forward-host.py $host" >/dev/null; then
            ready=1
            break
        fi
        sleep 2
    done
    if [[ "$ready" != 1 ]]; then
        diagnostics 1 "$LINENO"
    fi
    echo "[OK] $host: rzeczywisty eksport logów mTLS"
done
echo "[OK] F14/F16 uruchomione. Odbiór: make test-siem-services."
