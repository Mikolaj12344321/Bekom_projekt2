#!/usr/bin/env bash

set -Eeuo pipefail

SSL_DIR="/etc/ssl/bekom-proxy"
RUN_DIR="/run/bekom-proxy"

mkdir -p /run /run/nginx /var/log/nginx "$SSL_DIR" "$RUN_DIR"
chown nginx:nginx /run/nginx /var/log/nginx
install -d -m 700 -o admin -g admin /home/admin/.ssh

if [[ ! -s /etc/ssh/ssh_host_ed25519_key ]]; then
    ssh-keygen -q -t ed25519 -N "" -f /etc/ssh/ssh_host_ed25519_key
fi
rm -f /etc/ssh/ssh_host_rsa_key* /etc/ssh/ssh_host_ecdsa_key*

if [[ -s /run/bekom-pki/proxy01.crt && -s /run/bekom-pki/proxy01.key && -s /run/bekom-pki/ca.crt ]]; then
    cp /run/bekom-pki/proxy01.crt "$SSL_DIR/server.crt"
    cp /run/bekom-pki/proxy01.key "$SSL_DIR/server.key"
    cp /run/bekom-pki/ca.crt      "$SSL_DIR/ca.crt"
else
    openssl req -x509 -newkey rsa:2048 -nodes -days 30 -sha256 \
        -keyout "$SSL_DIR/server.key" -out "$SSL_DIR/server.crt" \
        -subj "/O=BEKOM Lab/CN=proxy01.bekom.test" \
        -addext "subjectAltName=DNS:proxy01.bekom.test,IP:10.10.10.20,IP:192.0.2.10,IP:127.0.0.1" 2>/dev/null
    cp "$SSL_DIR/server.crt" "$SSL_DIR/ca.crt"
fi

if [[ -s /run/bekom-secrets/proxy_htpasswd ]]; then
    cp /run/bekom-secrets/proxy_htpasswd "$RUN_DIR/proxy_htpasswd"
else
    TMP_PASS="$(openssl rand -hex 16)"
    htpasswd -nbB vpn_app_user "$TMP_PASS" > "$RUN_DIR/proxy_htpasswd"
fi

chown root:nginx "$SSL_DIR/server.key" "$SSL_DIR/server.crt" "$SSL_DIR/ca.crt" "$RUN_DIR/proxy_htpasswd"
chmod 640 "$SSL_DIR/server.key" "$RUN_DIR/proxy_htpasswd"
chmod 644 "$SSL_DIR/server.crt" "$SSL_DIR/ca.crt"

/usr/sbin/sshd -t
/usr/sbin/nginx -t

/usr/sbin/sshd -E /var/log/sshd.log
/usr/sbin/nginx -g "daemon off;" &
NGINX_PID=$!

stop_handler() {
    kill -QUIT "$NGINX_PID" 2>/dev/null || true
    if [[ -f /run/sshd.pid ]]; then
        kill "$(cat /run/sshd.pid)" 2>/dev/null || true
    fi
    exit 0
}

trap stop_handler TERM INT

wait "$NGINX_PID"
