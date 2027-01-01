#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
CERTS="$ROOT/security/siem/.runtime/certs"
MANAGER=bekom-wazuh-manager

diagnostics() {
    local rc=$?
    trap - ERR
    echo "[ERROR] Integracja SIEM (rc=$rc). Stan przed sprzątaniem:" >&2
    docker logs --tail 30 siem01 >&2 || true
    docker logs --tail 30 "$MANAGER" >&2 || true
    for fw in fw-edge fw-internal; do
        docker exec "$fw" sh -c 'test ! -f /run/bekom-siem/ulogd-status.log || tail -n 25 /run/bekom-siem/ulogd-status.log' >&2 || true
    done
    exit "$rc"
}
trap diagnostics ERR

wait_wazuh() {
    local state
    for ((i=0; i<60; i++)); do
        state=$(docker exec "$MANAGER" /var/ossec/bin/wazuh-control status 2>/dev/null || true)
        if grep -Fq 'wazuh-analysisd is running' <<< "$state" &&
           grep -Fq 'wazuh-logcollector is running' <<< "$state" &&
           grep -Fq 'wazuh-db is running' <<< "$state"; then
            return 0
        fi
        sleep 5
    done
    echo "[ERROR] Wazuh nie osiągnął gotowości." >&2
    docker logs --tail 60 "$MANAGER" >&2
    return 1
}

echo "=== BEKOM-26: SIEM rzeczywiste logi NFLOG ==="

echo "=== Uruchamianie Wazuh Manager ==="
docker compose up -d --no-build --pull never --no-deps bekom-wazuh-manager

docker exec siem01 rsyslogd -N1 -f /etc/rsyslog.conf
docker exec siem01 sh -ec 'touch /var/log/bekom/firewall.log; chmod 644 /var/log/bekom/firewall.log'
wait_wazuh

# BEKOM-27: ograniczenie współbieżności korelacji Wazuh.
docker exec -i -u root "$MANAGER" sh -s <<'INNER'
set -eu
FILE=/var/ossec/etc/local_internal_options.conf
touch "$FILE"

sed -i -E '/^[[:space:]]*analysisd\.(event_threads|rule_matching_threads)[[:space:]]*=/d' "$FILE"

printf '\nanalysisd.event_threads=1\nanalysisd.rule_matching_threads=1\n' >> "$FILE"
INNER

echo "[OK] Wazuh: ustawiono pojedyncze wątki dekodowania i dopasowywania reguł."

# Włącz odczyt logów z wolumenu. Nie otwieramy portów zarządzania Wazuh.
if ! docker exec "$MANAGER" grep -Fq '/var/log/bekom/firewall.log' /var/ossec/etc/ossec.conf; then
    docker exec -i -u root "$MANAGER" sh -s <<'INNER'
set -eu
CONF=/var/ossec/etc/ossec.conf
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
cat "$TMP" > "$CONF"
rm -f "$TMP"
INNER
fi

docker exec "$MANAGER" /var/ossec/bin/wazuh-analysisd -t
docker exec "$MANAGER" /var/ossec/bin/wazuh-control restart
wait_wazuh

for FW in fw-edge fw-internal; do
    group=10
    [[ "$FW" != fw-internal ]] || group=20
    # Certyfikat i klucz dotyczą wyłącznie tego firewalla.
    if docker exec "$FW" pgrep -x ulogd >/dev/null ||
       docker exec "$FW" pgrep -x rsyslogd >/dev/null; then
        echo "[ERROR] $FW: proces logowania już istnieje." >&2
        exit 1
    fi
    docker exec "$FW" install -d -m 700 /run/bekom-siem
    for file in ca.crt "$FW.crt" "$FW.key"; do
        docker exec -i "$FW" sh -ec "umask 077; cat > /run/bekom-siem/$file" < "$CERTS/$file"
    done
    docker exec -i "$FW" sh -s -- "$group" <<'INNER'
set -eu
group="$1"
umask 077
cfg=/run/bekom-siem/ulogd.conf
{
    printf '[global]\nlogfile="/run/bekom-siem/ulogd-status.log"\nloglevel=3\n'
    for plugin in ulogd_inppkt_NFLOG.so ulogd_raw2packet_BASE.so ulogd_filter_IFINDEX.so ulogd_filter_IP2STR.so ulogd_filter_PRINTPKT.so ulogd_output_LOGEMU.so; do
        path=$(find /usr/lib -name "$plugin" -print -quit)
        [ -n "$path" ] || { echo "[ERROR] Nie znaleziono $plugin" >&2; exit 1; }
        printf 'plugin="%s"\n' "$path"
    done
    printf 'stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,print1:PRINTPKT,emu1:LOGEMU\n'
    printf '\n[log1]\ngroup=%s\nnetlink_qthreshold=1\n\n[emu1]\nfile="/var/log/bekom-nflog.log"\nsync=1\n' "$group"
} > "$cfg"
touch /var/log/bekom-nflog.log
INNER
    # imfile pobiera tylko rzeczywiste komunikaty ulogd (bez nagłówka LOGEMU).
    docker exec -i "$FW" sh -ec 'umask 077; cat > /run/bekom-siem/rsyslog.conf' <<EOF_RSYSLOG
global(
    workDirectory="/run/bekom-siem"
    DefaultNetstreamDriver="gtls"
    DefaultNetstreamDriverCAFile="/run/bekom-siem/ca.crt"
    DefaultNetstreamDriverCertFile="/run/bekom-siem/$FW.crt"
    DefaultNetstreamDriverKeyFile="/run/bekom-siem/$FW.key"
)
module(load="imfile")
input(type="imfile" File="/var/log/bekom-nflog.log" Tag="bekom-fw:" Facility="local0" Severity="info" PersistStateInterval="1")
template(name="BEKOMWire" type="string" string="<134>%timegenerated:::date-rfc3164% %hostname% bekom-fw: %\$!bekom%\\n")
set \$!bekom = re_extract(\$msg, "BEKOM FW-(EDGE|INTERNAL) (ALLOW|DROP) .*", 0, 0, "");
if (\$!bekom != "") then {
    action(type="omfwd"
        target="10.10.60.10" port="6514" protocol="tcp"
        StreamDriver="gtls" StreamDriverMode="1"
        StreamDriverAuthMode="x509/name"
        StreamDriverPermittedPeers="siem01.bekom.test"
        template="BEKOMWire"
        action.resumeRetryCount="-1"
        queue.type="LinkedList" queue.size="10000"
    )
}
EOF_RSYSLOG
    docker exec "$FW" rsyslogd -N1 -f /run/bekom-siem/rsyslog.conf
    docker exec -d "$FW" ulogd -c /run/bekom-siem/ulogd.conf
    sleep 1
    if ! docker exec "$FW" pgrep -x ulogd >/dev/null; then
        docker exec "$FW" cat /run/bekom-siem/ulogd-status.log >&2 || true
        exit 1
    fi
    docker exec -d "$FW" rsyslogd -n -i /run/bekom-siem/rsyslog.pid -f /run/bekom-siem/rsyslog.conf
    sleep 1
    docker exec "$FW" pgrep -x rsyslogd >/dev/null
    echo "[OK] $FW: NFLOG grupa $group -> ulogd -> rsyslog mTLS."
done
echo "[OK] SIEM gotowy. Test rzeczywistych przepływów: make test-siem."
