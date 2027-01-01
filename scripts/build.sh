#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
[[ $EUID -eq 0 ]] || { echo "[ERROR] Wymagane sudo."; exit 1; }
./hosts/scripts/build.sh
./hosts/dns/scripts/build.sh
docker build -t bekom/access-ssh:1.0 ./access
docker build -t bekom/base-host:1.0 ./orchestration/base
docker compose build fw-edge proxy01 web01 db01 shared01
./security/hids/build.sh
./security/nids/build.sh
docker compose -f vpn/compose.yaml build remote01
./security/siem/build.sh
echo "[OK] Obrazy integracyjne zbudowane."
