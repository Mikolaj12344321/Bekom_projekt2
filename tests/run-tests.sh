#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v python3 >/dev/null 2>&1; then
    echo "[ERROR] Wymagany jest interpreter python3." >&2
    exit 2
fi

exec python3 "$ROOT/tests/run_matrix.py" "$@"
