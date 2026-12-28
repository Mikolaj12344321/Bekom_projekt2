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
for role in siem01 fw-edge fw-internal; do
    test -s "$role.key"
    test -s "$role.crt"
    chmod 600 "$role.key"
    purpose=sslclient
    [[ "$role" != siem01 ]] || purpose=sslserver
    openssl verify -purpose "$purpose" -CAfile ca.crt "$role.crt"
    [[ "$(openssl pkey -in "$role.key" -pubout)" == "$(openssl x509 -in "$role.crt" -pubkey -noout)" ]]
done
echo "[OK] PKI SIEM-01 gotowa."
