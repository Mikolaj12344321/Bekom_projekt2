#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
umask 077
mkdir -p .runtime
chmod 700 .runtime
if [[ ! -d .runtime/certs ]]; then
    tmp=$(mktemp -d .runtime/certs.XXXXXX)
    trap 'rm -rf -- "$tmp"' EXIT
    BEKOM_SIEM_CERT_DIR="$tmp" BEKOM_SIEM_INTEGRATED=1 bash ./generate-certs.sh
    mv -T "$tmp" .runtime/certs
    trap - EXIT
fi
cd .runtime/certs
chmod 700 .
test -s ca.crt
# Rozszerzenie istniejącej PKI bez wymiany CA i certyfikatów firewalli.
for role in dns01 dns02 web01 shared01 admin01 hids01 nids01; do
    if [[ -e "$role.key" || -e "$role.crt" ]]; then
        test -s "$role.key"
        test -s "$role.crt"
    else
        temp=$(mktemp -d .leaf.XXXXXX)
        trap 'rm -rf -- "$temp"' EXIT
        openssl req -newkey rsa:2048 -nodes -keyout "$temp/key" \
            -out "$temp/csr" -subj "/CN=$role.bekom.test"
        printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature,keyEncipherment\nextendedKeyUsage=clientAuth\nsubjectAltName=DNS:%s.bekom.test\n' "$role" > "$temp/ext"
        openssl x509 -req -in "$temp/csr" -CA ca.crt -CAkey ca.key \
            -set_serial "0x$(openssl rand -hex 16)" -days 365 -sha256 \
            -extfile "$temp/ext" -out "$temp/crt"
        install -m 600 "$temp/key" "$role.key"
        install -m 644 "$temp/crt" "$role.crt"
        rm -rf -- "$temp"
        trap - EXIT
    fi
done
for role in siem01 fw-edge fw-internal dns01 dns02 web01 shared01 admin01 hids01 nids01; do
    test -s "$role.key"
    test -s "$role.crt"
    chmod 600 "$role.key"
    purpose=sslclient
    [[ "$role" != siem01 ]] || purpose=sslserver
    openssl verify -purpose "$purpose" -CAfile ca.crt "$role.crt"
    [[ "$(openssl pkey -in "$role.key" -pubout)" == "$(openssl x509 -in "$role.crt" -pubkey -noout)" ]]
done
echo "[OK] PKI SIEM-01 gotowa."
