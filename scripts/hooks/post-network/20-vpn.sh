#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
if [[ "${BEKOM_LOCAL_ONLY:-0}" == 1 ]]; then
    echo "[INFO] Tryb lokalny: pominięto VPN."
    exit 0
fi
"$ROOT/vpn/scripts/up.sh"
