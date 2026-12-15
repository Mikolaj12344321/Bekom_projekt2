#!/usr/bin/env bash

# Moduł VPN (BEKOM-06): zatrzymanie lokalizacji zdalnych przed
# usunięciem infrastruktury lokalnej (make down).

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

if [[ -z "$(docker compose -f "$ROOT/vpn/compose.yaml" ps -aq)" ]] &&
   ! ip link show br-branch >/dev/null 2>&1 &&
   ! ip link show br-cloud >/dev/null 2>&1 &&
   ! docker exec fw-edge ip link show wg-branch >/dev/null 2>&1 &&
   ! docker exec fw-edge ip link show wg-cloud >/dev/null 2>&1 &&
   ! docker exec fw-edge ip link show wg-remote >/dev/null 2>&1; then
    echo "[OK] Moduł VPN nie jest uruchomiony."
    exit 0
fi

"$ROOT/vpn/scripts/down.sh"
