#!/usr/bin/env bash

set -Eeuo pipefail

SSL_DIR="/etc/ssl/bekom-app"
RUN_DIR="/run/bekom-app"

mkdir -p /run /var/log "$SSL_DIR" "$RUN_DIR"
install -d -m 700 -o admin -g admin /home/admin/.ssh

if [[ ! -s /etc/ssh/ssh_host_ed25519_key ]]; then
    ssh-keygen -q -t ed25519 -N "" -f /etc/ssh/ssh_host_ed25519_key
fi
rm -f /etc/ssh/ssh_host_rsa_key* /etc/ssh/ssh_host_ecdsa_key*

if [[ -s /run/bekom-pki/app01.crt && -s /run/bekom-pki/app01.key && -s /run/bekom-pki/ca.crt ]]; then
    cp /run/bekom-pki/app01.crt "$SSL_DIR/server.crt"
    cp /run/bekom-pki/app01.key "$SSL_DIR/server.key"
    cp /run/bekom-pki/ca.crt    "$SSL_DIR/ca.crt"
else
    openssl req -x509 -newkey rsa:2048 -nodes -days 30 -sha256 \
        -keyout "$SSL_DIR/server.key" -out "$SSL_DIR/server.crt" \
        -subj "/O=BEKOM Lab/CN=app01.bekom.test" \
        -addext "subjectAltName=DNS:app01.bekom.test,IP:10.10.30.20,IP:127.0.0.1" 2>/dev/null
    cp "$SSL_DIR/server.crt" "$SSL_DIR/ca.crt"
fi

if [[ -s /run/bekom-secrets/db_app_reader.pass ]]; then
    cp /run/bekom-secrets/db_app_reader.pass "$RUN_DIR/db_app_reader.pass"
else
    openssl rand -hex 16 > "$RUN_DIR/db_app_reader.pass"
fi

chown -R app_svc:app_svc "$SSL_DIR" "$RUN_DIR"
chmod 700 "$SSL_DIR" "$RUN_DIR"
chmod 600 "$SSL_DIR/server.key"
chmod 400 "$RUN_DIR/db_app_reader.pass"
chmod 644 "$SSL_DIR/server.crt" "$SSL_DIR/ca.crt"

/usr/sbin/sshd -t
/usr/sbin/sshd -E /var/log/sshd.log

su -s /bin/sh app_svc -c "python3 /opt/bekom-app/server.py" &
APP_PID=$!

stop_handler() {
    kill "$APP_PID" 2>/dev/null || true
    if [[ -f /run/sshd.pid ]]; then
        kill "$(cat /run/sshd.pid)" 2>/dev/null || true
    fi
    exit 0
}

trap stop_handler TERM INT

wait "$APP_PID"
