#!/usr/bin/env bash

set -euo pipefail

mkdir -p /run /var/log
install -d -m 700 -o admin -g admin /home/admin/.ssh

# Klucz hosta generowany przy starcie kontenera (brak kluczy w obrazie i repozytorium).
if [[ ! -s /etc/ssh/ssh_host_ed25519_key ]]; then
    ssh-keygen -q -t ed25519 -N "" -f /etc/ssh/ssh_host_ed25519_key
fi
rm -f /etc/ssh/ssh_host_rsa_key* /etc/ssh/ssh_host_ecdsa_key*

/usr/sbin/sshd -t
/usr/sbin/sshd -E /var/log/sshd.log

if [[ $# -gt 0 ]]; then
    exec "$@"
fi

stop_handler() {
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
