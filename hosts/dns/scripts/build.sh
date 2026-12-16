#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

echo "=== Budowanie obrazu serwerów DNS bekom/host-dns:1.0 ==="
docker build -t bekom/host-dns:1.0 "$ROOT/hosts/dns"
echo "[OK] Obraz bekom/host-dns:1.0 został zbudowany."
