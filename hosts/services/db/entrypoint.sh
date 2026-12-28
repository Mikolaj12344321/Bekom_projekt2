#!/usr/bin/env bash

set -Eeuo pipefail

PGDATA="/var/lib/postgresql/data"
SSL_DIR="/etc/ssl/bekom-db"

mkdir -p /run /run/postgresql /var/log "$SSL_DIR"
chown postgres:postgres /run/postgresql "$SSL_DIR"
chmod 750 /run/postgresql
chmod 700 "$SSL_DIR"

install -d -m 700 -o admin -g admin /home/admin/.ssh

if [[ ! -s /etc/ssh/ssh_host_ed25519_key ]]; then
    ssh-keygen -q -t ed25519 -N "" -f /etc/ssh/ssh_host_ed25519_key
fi
rm -f /etc/ssh/ssh_host_rsa_key* /etc/ssh/ssh_host_ecdsa_key*

# Kopia certyfikatów z odpowiednimi prawami właściciela postgres (0600 dla klucza prywatnego).
if [[ -s /run/bekom-pki/db01.crt && -s /run/bekom-pki/db01.key && -s /run/bekom-pki/ca.crt ]]; then
    cp /run/bekom-pki/db01.crt "$SSL_DIR/server.crt"
    cp /run/bekom-pki/db01.key "$SSL_DIR/server.key"
    cp /run/bekom-pki/ca.crt   "$SSL_DIR/ca.crt"
else
    openssl req -x509 -newkey rsa:2048 -nodes -days 30 -sha256 \
        -keyout "$SSL_DIR/server.key" -out "$SSL_DIR/server.crt" \
        -subj "/O=BEKOM Lab/CN=db01.bekom.test" \
        -addext "subjectAltName=DNS:db01.bekom.test,IP:10.10.40.10,IP:127.0.0.1" 2>/dev/null
    cp "$SSL_DIR/server.crt" "$SSL_DIR/ca.crt"
fi

chown postgres:postgres "$SSL_DIR/server.crt" "$SSL_DIR/server.key" "$SSL_DIR/ca.crt"
chmod 600 "$SSL_DIR/server.key"
chmod 644 "$SSL_DIR/server.crt" "$SSL_DIR/ca.crt"

if [[ -s /run/bekom-secrets/db_app_reader.pass ]]; then
    APP_PASS="$(tr -d '\r\n' < /run/bekom-secrets/db_app_reader.pass)"
else
    APP_PASS="$(openssl rand -hex 16)"
fi

if [[ ! -s "$PGDATA/PG_VERSION" ]]; then
    install -d -m 700 -o postgres -g postgres "$PGDATA"
    su -s /bin/sh postgres -c "initdb -D '$PGDATA' --auth-local=trust --auth-host=scram-sha-256 --encoding=UTF8 --locale=C >/dev/null"

    cp /etc/bekom/pg_hba.conf "$PGDATA/pg_hba.conf"
    chown postgres:postgres "$PGDATA/pg_hba.conf"
    chmod 600 "$PGDATA/pg_hba.conf"

    cat >> "$PGDATA/postgresql.conf" <<EOF
listen_addresses = '*'
port = 5432
password_encryption = 'scram-sha-256'
ssl = on
ssl_cert_file = '$SSL_DIR/server.crt'
ssl_key_file = '$SSL_DIR/server.key'
ssl_ca_file = '$SSL_DIR/ca.crt'
ssl_min_protocol_version = 'TLSv1.3'
log_connections = on
log_disconnections = on
logging_collector = off
EOF

    su -s /bin/sh postgres -c "pg_ctl -D '$PGDATA' -o '-k /run/postgresql -h \"\"' -w start >/dev/null"
    su -s /bin/sh postgres -c "psql -h /run/postgresql -v ON_ERROR_STOP=1 -U postgres -tc \"SELECT 1 FROM pg_database WHERE datname = 'bekom'\" | grep -q 1 || createdb -h /run/postgresql -U postgres bekom"
    su -s /bin/sh postgres -c "psql -h /run/postgresql -v ON_ERROR_STOP=1 -U postgres -d bekom -f /etc/bekom/init-bekom.sql >/dev/null"
    su -s /bin/sh postgres -c "psql -h /run/postgresql -v ON_ERROR_STOP=1 -U postgres -d bekom" >/dev/null <<EOSQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_reader') THEN
        CREATE ROLE app_reader LOGIN PASSWORD '${APP_PASS}' NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
    ELSE
        ALTER ROLE app_reader WITH LOGIN PASSWORD '${APP_PASS}' NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
    END IF;
END
\$\$;
GRANT CONNECT ON DATABASE bekom TO app_reader;
GRANT USAGE ON SCHEMA public TO app_reader;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM app_reader;
GRANT SELECT ON TABLE public.service_records TO app_reader;
EOSQL
    su -s /bin/sh postgres -c "pg_ctl -D '$PGDATA' -m fast -w stop >/dev/null"
fi

/usr/sbin/sshd -t
/usr/sbin/sshd -E /var/log/sshd.log

su -s /bin/sh postgres -c "postgres -D '$PGDATA' -k /run/postgresql" &
PG_PID=$!

stop_handler() {
    su -s /bin/sh postgres -c "pg_ctl -D '$PGDATA' -m fast -w stop" >/dev/null 2>&1 || kill "$PG_PID" 2>/dev/null || true
    if [[ -f /run/sshd.pid ]]; then
        kill "$(cat /run/sshd.pid)" 2>/dev/null || true
    fi
    exit 0
}

trap stop_handler TERM INT

wait "$PG_PID"
