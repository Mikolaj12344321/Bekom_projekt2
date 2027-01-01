#!/usr/bin/env bash

# Generuje lokalne CA laboratoryjne, certyfikaty TLS dla usług oraz losowe
# poświadczenia uruchomieniowe w katalogu hosts/services/.runtime/ (poza Git).

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
RUNTIME="${BEKOM_RUNTIME_DIR:-$ROOT/hosts/services/.runtime}"

mkdir -p "$RUNTIME/pki" "$RUNTIME/secrets"
chmod 700 "$RUNTIME/secrets"

# Jeżeli na hoście brakuje openssl lub htpasswd, uruchom generator wewnątrz kontenera Alpine.
if ! command -v openssl >/dev/null 2>&1 || ! command -v htpasswd >/dev/null 2>&1; then
    docker run --rm \
        -v "$RUNTIME:/runtime" \
        alpine:3.22 sh -eu -c '
            apk add --no-cache openssl apache2-utils >/dev/null

            mkdir -p /runtime/pki /runtime/secrets

            if [ ! -s /runtime/pki/ca.key ] || [ ! -s /runtime/pki/ca.crt ]; then
                openssl genrsa -out /runtime/pki/ca.key 4096 2>/dev/null
                chmod 600 /runtime/pki/ca.key
                openssl req -x509 -new -nodes -key /runtime/pki/ca.key \
                    -sha256 -days 365 -out /runtime/pki/ca.crt \
                    -subj "/O=BEKOM Lab/CN=BEKOM Lab Root CA" \
                    -addext "basicConstraints=critical,CA:TRUE" \
                    -addext "keyUsage=critical,keyCertSign,cRLSign"
                chmod 644 /runtime/pki/ca.crt
            fi

            issue_cert() {
                NAME="$1"
                CN="$2"
                SANS="$3"
                if [ -s "/runtime/pki/$NAME.key" ] && [ -s "/runtime/pki/$NAME.crt" ]; then
                    return 0
                fi
                openssl genrsa -out "/runtime/pki/$NAME.key" 2048 2>/dev/null
                chmod 644 "/runtime/pki/$NAME.key"
                openssl req -new -key "/runtime/pki/$NAME.key" \
                    -out "/runtime/pki/$NAME.csr" \
                    -subj "/O=BEKOM Lab/CN=$CN"
                cat > "/runtime/pki/$NAME.ext" <<EOF
basicConstraints=CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth,clientAuth
subjectAltName=$SANS
EOF
                openssl x509 -req -in "/runtime/pki/$NAME.csr" \
                    -CA /runtime/pki/ca.crt -CAkey /runtime/pki/ca.key -CAcreateserial \
                    -out "/runtime/pki/$NAME.crt" -days 365 -sha256 \
                    -extfile "/runtime/pki/$NAME.ext" 2>/dev/null
                chmod 644 "/runtime/pki/$NAME.crt"
                rm -f "/runtime/pki/$NAME.csr" "/runtime/pki/$NAME.ext"
            }

            issue_cert proxy01 proxy01.bekom.test "DNS:proxy01.bekom.test,DNS:proxy-01.bekom.test,DNS:proxy01,IP:10.10.10.20,IP:192.0.2.10,IP:127.0.0.1"
            issue_cert web01   web01.bekom.test   "DNS:web01.bekom.test,DNS:web-01.bekom.test,DNS:web01,IP:10.10.20.10,IP:127.0.0.1"
            issue_cert app01   app01.bekom.test   "DNS:app01.bekom.test,DNS:app-01.bekom.test,DNS:app01,IP:10.10.30.20,IP:127.0.0.1"
            issue_cert db01    db01.bekom.test    "DNS:db01.bekom.test,DNS:db-01.bekom.test,DNS:db01,IP:10.10.40.10,IP:127.0.0.1"

            issue_cert branch01 branch01.bekom.test "DNS:branch01.bekom.test,IP:10.20.10.10"
            issue_cert cloud01 cloud01.bekom.test "DNS:cloud01.bekom.test,IP:10.30.10.10"
            issue_cert remote01 remote01.bekom.test "DNS:remote01.bekom.test,IP:10.40.10.10"

            [ -s /runtime/secrets/db_app_reader.pass ] || openssl rand -hex 16 > /runtime/secrets/db_app_reader.pass
            [ -s /runtime/secrets/vpn_app_user.pass ]  || openssl rand -hex 16 > /runtime/secrets/vpn_app_user.pass
            [ -s /runtime/secrets/smb_user.pass ]      || openssl rand -hex 16 > /runtime/secrets/smb_user.pass

            VPN_PASS="$(tr -d "\r\n" < /runtime/secrets/vpn_app_user.pass)"
            htpasswd -nbB vpn_app_user "$VPN_PASS" > /runtime/secrets/proxy_htpasswd
            chmod 644 /runtime/secrets/db_app_reader.pass /runtime/secrets/vpn_app_user.pass /runtime/secrets/smb_user.pass /runtime/secrets/proxy_htpasswd
        '
    echo "[OK] Wygenerowano lokalne CA, certyfikaty TLS i sekrety runtime w $RUNTIME"
    exit 0
fi

if [[ ! -s "$RUNTIME/pki/ca.key" || ! -s "$RUNTIME/pki/ca.crt" ]]; then
    openssl genrsa -out "$RUNTIME/pki/ca.key" 4096 2>/dev/null
    chmod 600 "$RUNTIME/pki/ca.key"
    openssl req -x509 -new -nodes -key "$RUNTIME/pki/ca.key" \
        -sha256 -days 365 -out "$RUNTIME/pki/ca.crt" \
        -subj "/O=BEKOM Lab/CN=BEKOM Lab Root CA" \
        -addext "basicConstraints=critical,CA:TRUE" \
        -addext "keyUsage=critical,keyCertSign,cRLSign"
    chmod 644 "$RUNTIME/pki/ca.crt"
fi

issue_cert_host() {
    local NAME="$1" CN="$2" SANS="$3"
    if [[ -s "$RUNTIME/pki/$NAME.key" && -s "$RUNTIME/pki/$NAME.crt" ]]; then
        return 0
    fi
    openssl genrsa -out "$RUNTIME/pki/$NAME.key" 2048 2>/dev/null
    chmod 644 "$RUNTIME/pki/$NAME.key"
    openssl req -new -key "$RUNTIME/pki/$NAME.key" \
        -out "$RUNTIME/pki/$NAME.csr" \
        -subj "/O=BEKOM Lab/CN=$CN"
    cat > "$RUNTIME/pki/$NAME.ext" <<EOF
basicConstraints=CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth,clientAuth
subjectAltName=$SANS
EOF
    openssl x509 -req -in "$RUNTIME/pki/$NAME.csr" \
        -CA "$RUNTIME/pki/ca.crt" -CAkey "$RUNTIME/pki/ca.key" -CAcreateserial \
        -out "$RUNTIME/pki/$NAME.crt" -days 365 -sha256 \
        -extfile "$RUNTIME/pki/$NAME.ext" 2>/dev/null
    chmod 644 "$RUNTIME/pki/$NAME.crt"
    rm -f "$RUNTIME/pki/$NAME.csr" "$RUNTIME/pki/$NAME.ext"
}

issue_cert_host proxy01 proxy01.bekom.test "DNS:proxy01.bekom.test,DNS:proxy-01.bekom.test,DNS:proxy01,IP:10.10.10.20,IP:192.0.2.10,IP:127.0.0.1"
issue_cert_host web01   web01.bekom.test   "DNS:web01.bekom.test,DNS:web-01.bekom.test,DNS:web01,IP:10.10.20.10,IP:127.0.0.1"
issue_cert_host app01   app01.bekom.test   "DNS:app01.bekom.test,DNS:app-01.bekom.test,DNS:app01,IP:10.10.30.20,IP:127.0.0.1"
issue_cert_host db01    db01.bekom.test    "DNS:db01.bekom.test,DNS:db-01.bekom.test,DNS:db01,IP:10.10.40.10,IP:127.0.0.1"

issue_cert_host branch01 branch01.bekom.test "DNS:branch01.bekom.test,IP:10.20.10.10"
issue_cert_host cloud01 cloud01.bekom.test "DNS:cloud01.bekom.test,IP:10.30.10.10"
issue_cert_host remote01 remote01.bekom.test "DNS:remote01.bekom.test,IP:10.40.10.10"

[[ -s "$RUNTIME/secrets/db_app_reader.pass" ]] || openssl rand -hex 16 > "$RUNTIME/secrets/db_app_reader.pass"
[[ -s "$RUNTIME/secrets/vpn_app_user.pass" ]]  || openssl rand -hex 16 > "$RUNTIME/secrets/vpn_app_user.pass"
[[ -s "$RUNTIME/secrets/smb_user.pass" ]]      || openssl rand -hex 16 > "$RUNTIME/secrets/smb_user.pass"

VPN_PASS="$(tr -d '\r\n' < "$RUNTIME/secrets/vpn_app_user.pass")"
htpasswd -nbB vpn_app_user "$VPN_PASS" > "$RUNTIME/secrets/proxy_htpasswd"
chmod 644 "$RUNTIME/secrets/db_app_reader.pass" "$RUNTIME/secrets/vpn_app_user.pass" "$RUNTIME/secrets/smb_user.pass" "$RUNTIME/secrets/proxy_htpasswd"

echo "[OK] Wygenerowano lokalne CA, certyfikaty TLS i sekrety runtime w $RUNTIME"
