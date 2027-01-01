#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
[[ $EUID -eq 0 ]] || { echo "[ERROR] Wymagane sudo."; exit 1; }
docker build -t bekom/nids:1.0 .
echo "[OK] Obraz NIDS gotowy – ET Open oraz lokalne reguły zweryfikowane podczas budowania."
