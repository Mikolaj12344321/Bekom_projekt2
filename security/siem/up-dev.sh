#!/usr/bin/env bash
set -euo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -f .env ]] || cp .env.example .env
[[ -f certs/ca.key ]] || ./generate-certs.sh
docker compose up -d

READY=0
for _ in $(seq 1 30); do
    ST="$(docker exec bekom-wazuh-manager \
        /var/ossec/bin/wazuh-control status 2>/dev/null || true)"
    if docker exec bekom-wazuh-manager test -s /var/ossec/etc/ossec.conf 2>/dev/null \
       && grep -q "wazuh-analysisd is running" <<< "$ST" \
       && grep -q "wazuh-logcollector is running" <<< "$ST" \
       && grep -q "wazuh-db is running" <<< "$ST"; then
        READY=1; break
    fi
    sleep 5
done
(( READY == 1 )) || { echo "[ERROR] Wazuh nie uruchomil sie w czasie." >&2; exit 1; }
echo "[OK] Wazuh gotowy."

docker exec siem-collector sh -c \
    'mkdir -p /var/log/bekom && touch /var/log/bekom/firewall.log && chmod 644 /var/log/bekom/firewall.log'

CHANGED=0
if ! docker exec bekom-wazuh-manager grep -q "/var/log/bekom/firewall.log" /var/ossec/etc/ossec.conf; then
    CHANGED=1
    docker exec -i -u root bekom-wazuh-manager sh -s <<'INNER'
set -eu
CONF=/var/ossec/etc/ossec.conf
cp "$CONF" "$CONF.bak"
TMP=$(mktemp)
awk '
  { a[NR]=$0 } /<\/ossec_config>/ { last=NR }
  END {
    if (!last) exit 2
    for (i=1; i<=NR; i++) {
      if (i==last) {
        print "  <localfile>"
        print "    <log_format>syslog</log_format>"
        print "    <location>/var/log/bekom/firewall.log</location>"
        print "  </localfile>"
      }
      print a[i]
    }
  }' "$CONF" > "$TMP"
cat "$TMP" > "$CONF" && rm -f "$TMP"
INNER
fi

docker exec bekom-wazuh-manager /var/ossec/bin/wazuh-analysisd -t
if (( CHANGED == 1 )); then
    docker exec bekom-wazuh-manager /var/ossec/bin/wazuh-control restart
fi
echo "[OK] SIEM-01 dev stack gotowy."
