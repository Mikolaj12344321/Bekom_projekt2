#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
[[ $EUID -eq 0 ]] || { echo "[ERROR] Wymagane sudo."; exit 1; }
# Wyłącznie wskazane wersjonowane źródła, żadnych katalogów .runtime, PKI ani dowodów.
CTX=$(mktemp -d)
trap 'rm -rf -- "$CTX"' EXIT
mkdir "$CTX/files"
cp "$ROOT/security/hids/Dockerfile" "$CTX/Dockerfile"
cp "$ROOT/hosts/base/sshd_config" "$CTX/files/sshd_config"
cp "$ROOT/hosts/base/entrypoint.sh" "$CTX/files/pc-entrypoint.sh"
cp "$ROOT/hosts/pc/nftables.conf" "$CTX/files/pc.nft"
cp "$ROOT/hosts/services/app/entrypoint.sh" "$CTX/files/app-entrypoint.sh"
cp "$ROOT/hosts/services/app/server.py" "$CTX/files/app-server.py"
cp "$ROOT/hosts/services/app/nftables.conf" "$CTX/files/app.nft"
# OpenSSH na Debianie wymaga tego katalogu przy pierwszym starcie.
sed -i 's|^mkdir -p /run /var/log|mkdir -p /run/sshd /run /var/log|' "$CTX/files/pc-entrypoint.sh" "$CTX/files/app-entrypoint.sh"
for target in pc app manager; do
    docker build --target "$target" -t "bekom/hids-$target:1.0" "$CTX"
done
echo "[OK] Obrazy HIDS i GREEN gotowe."
