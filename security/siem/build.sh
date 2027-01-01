#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ $EUID -eq 0 ]] || { echo "[ERROR] Wymagane sudo."; exit 1; }
./security/siem/prepare-runtime.sh
docker compose build fw-edge siem01
docker compose pull bekom-wazuh-manager
echo "[OK] Obrazy SIEM i firewalli gotowe."
