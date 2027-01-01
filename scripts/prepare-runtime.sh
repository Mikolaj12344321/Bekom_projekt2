#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
umask 077
export BEKOM_RUNTIME_DIR="$ROOT/hosts/services/.runtime"
./hosts/services/scripts/init-runtime.sh
./security/siem/prepare-runtime.sh
# Pliki są montowane tylko do usług, które ich potrzebują.
chmod 700 "$BEKOM_RUNTIME_DIR" "$BEKOM_RUNTIME_DIR/pki" "$BEKOM_RUNTIME_DIR/secrets"
chmod 600 "$BEKOM_RUNTIME_DIR"/pki/*.key "$BEKOM_RUNTIME_DIR"/secrets/*
# Zatrzymaj start na brakujących certyfikatach / poświadczeniach zamiast
# pozwolić entrypointom na cichy fallback do samopodpisanego TLS.
for role in proxy01 web01 app01 db01 branch01 cloud01 remote01; do
    test -s "$BEKOM_RUNTIME_DIR/pki/$role.key"
    test -s "$BEKOM_RUNTIME_DIR/pki/$role.crt"
done
test -s "$BEKOM_RUNTIME_DIR/pki/ca.crt"
for secret in db_app_reader.pass vpn_app_user.pass smb_user.pass proxy_htpasswd; do
    test -s "$BEKOM_RUNTIME_DIR/secrets/$secret"
done
