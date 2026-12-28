#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo "=== Budowanie obrazu bazowego bekom/host-base:1.0 ==="
docker build -t bekom/host-base:1.0 "$ROOT/hosts/base"

echo "=== Budowanie obrazu stacji roboczych bekom/host-pc:1.0 ==="
docker build -t bekom/host-pc:1.0 "$ROOT/hosts/pc"

echo "=== Budowanie obrazu sejfu bekom/host-vault:1.0 ==="
docker build -t bekom/host-vault:1.0 "$ROOT/hosts/vault"

echo "[OK] Wszystkie bazowe obrazy hostów zostały zbudowane."
