#!/usr/bin/env bash

set -euo pipefail

ROLE="${DNS_ROLE:-dns01}"

case "$ROLE" in
    dns01|dns02)
        CONF="/etc/unbound/profiles/$ROLE/unbound.conf"
        ;;
    *)
        echo "[ERROR] Nieobsługiwana rola DNS_ROLE=$ROLE (oczekiwano dns01 lub dns02)." >&2
        exit 1
        ;;
esac

mkdir -p /run /var/log
install -d -m 700 -o admin -g admin /home/admin/.ssh
install -d -m 750 -o unbound -g unbound /var/log/unbound /run/unbound
touch /var/log/unbound/unbound.log
chown unbound:unbound /var/log/unbound/unbound.log
chmod 640 /var/log/unbound/unbound.log

if [[ ! -s /etc/ssh/ssh_host_ed25519_key ]]; then
    ssh-keygen -q -t ed25519 -N "" -f /etc/ssh/ssh_host_ed25519_key
fi
rm -f /etc/ssh/ssh_host_rsa_key* /etc/ssh/ssh_host_ecdsa_key*

cp "$CONF" /etc/unbound/unbound.conf
chown root:unbound /etc/unbound/unbound.conf
chmod 640 /etc/unbound/unbound.conf

unbound-checkconf /etc/unbound/unbound.conf
/usr/sbin/sshd -t

/usr/sbin/sshd -E /var/log/sshd.log
/usr/sbin/unbound -c /etc/unbound/unbound.conf

if [[ $# -gt 0 ]]; then
    exec "$@"
fi

stop_handler() {
    if [[ -f /run/unbound/unbound.pid ]]; then
        kill "$(cat /run/unbound/unbound.pid)" 2>/dev/null || true
    fi
    if [[ -f /run/sshd.pid ]]; then
        kill "$(cat /run/sshd.pid)" 2>/dev/null || true
    fi
    exit 0
}

trap stop_handler TERM INT

while true; do
    sleep 3600 &
    wait $! || true
done
