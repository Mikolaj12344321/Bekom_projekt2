#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
[[ $EUID -eq 0 ]] || exit 1
diagnostics() {
    local rc=$1 line=$2
    trap - ERR
    echo "[ERROR] NIDS: linia=$line rc=$rc" >&2
    docker exec nids01 sh -c 'tail -n 40 /run/bekom-nids/suricata-console.log /var/log/suricata/suricata.log /run/bekom-nids/rsyslog.log 2>/dev/null || true' >&2 || true
    exit "$rc"
}
trap 'diagnostics "$?" "$LINENO"' ERR
echo "=== BEKOM-29: NIDS pasywny ==="
./security/nids/mirror.sh start
docker exec nids01 install -d -m 700 /run/bekom-nids /var/spool/bekom-nids

# Uprawnienia plików utworzonych przez suricata -T.
docker exec nids01 install -d -o suricata -g suricata -m 0750 /var/log/suricata /run/suricata
docker exec nids01 chown -R suricata:suricata /var/log/suricata

# Kontrola rzeczywistych uprawnień użytkownika IDS.
docker exec -u suricata nids01 sh -ec 'touch /var/log/suricata/eve.json /var/log/suricata/stats.log; test -w /var/log/suricata/eve.json; test -w /var/log/suricata/stats.log'

CERTS="$ROOT/security/siem/.runtime/certs"
for file in ca.crt nids01.crt nids01.key; do
    docker exec -i nids01 sh -ec 'umask 077; cat > "/run/bekom-nids/$1"' sh "$file" < "$CERTS/$file"
done
docker exec -i nids01 python3 - < security/nids/configure.py
docker exec nids01 suricata -V
docker exec nids01 cat /opt/bekom-nids/rules.sha256
docker exec nids01 rsyslogd -N1 -f /opt/bekom-nids/rsyslog.conf
# Suricata otwiera gniazda AF_PACKET, po czym zmienia UID na suricata.
docker exec -d nids01 sh -ec 'exec suricata --af-packet --user suricata --group suricata --set unix-command.filename=/run/suricata/suricata-command.socket -c /etc/suricata/suricata.yaml >> /run/bekom-nids/suricata-console.log 2>&1'
ready=0
for ((i=0;i<120;i++)); do
    if docker exec nids01 sh -ec 'pgrep -u suricata -x "suricata|Suricata-Main" >/dev/null && test -f /var/log/suricata/eve.json && grep -qi "engine started" /var/log/suricata/suricata.log /run/bekom-nids/suricata-console.log'; then
        ready=1
        break
    fi
    sleep 3
done
[[ "$ready" == 1 ]]
docker exec -d nids01 sh -ec 'exec rsyslogd -n -i /run/bekom-nids/rsyslog.pid -f /opt/bekom-nids/rsyslog.conf >> /run/bekom-nids/rsyslog.log 2>&1'
ready=0
for ((i=0;i<30;i++)); do
    if docker exec nids01 pgrep -x rsyslogd >/dev/null; then ready=1; break; fi
    sleep 1
done
[[ "$ready" == 1 ]]
echo "[OK] NIDS-01: rzeczywisty Suricata IDS, EVE JSON i eksport mTLS."
