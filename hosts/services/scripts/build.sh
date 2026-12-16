#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

"$ROOT/hosts/services/scripts/init-runtime.sh"

echo "=== Budowanie obrazów usług biznesowych ==="
docker compose -f "$ROOT/hosts/services/compose.yaml" build
echo "[OK] Wszystkie obrazy usług biznesowych zostały zbudowane."
