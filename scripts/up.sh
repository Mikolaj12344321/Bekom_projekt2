#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

cd "$ROOT"

case "${1:-}" in
    "") export BEKOM_LOCAL_ONLY=0 ;;
    --local-only) export BEKOM_LOCAL_ONLY=1 ;;
    *) echo "Użycie: $0 [--local-only]"; exit 2 ;;
esac

START_TIME=$SECONDS

rollback() {

    local RC=$?

    trap - ERR EXIT INT TERM

    echo
    echo "[ERROR] Uruchamianie infrastruktury nie powiodło się."
    echo "=== Wycofywanie zmian ==="

    "$ROOT/scripts/down.sh" || \
        echo "[WARN] Sprzątanie wymaga ręcznej interwencji."

    exit "$RC"

}

echo "========================================"
echo "BEKOM - uruchamianie infrastruktury"
echo "========================================"

echo "=== ETAP 1: Preflight ==="

"$ROOT/scripts/preflight.sh"

echo "=== ETAP 2: Sprawdzenie konfliktów ==="

if [[ -n "$(docker compose ps -aq)" ]]; then
    echo "[ERROR] Istnieją już kontenery projektu."
    echo "Najpierw wykonaj scripts/down.sh."
    exit 1
fi

for BRIDGE in br-wan br-dmz br-core br-branch br-cloud; do

    if ip link show "$BRIDGE" >/dev/null 2>&1; then
        echo "[ERROR] Interfejs $BRIDGE już istnieje."
        exit 1
    fi

done

while IFS= read -r SERVICE; do

    if docker container inspect "$SERVICE" >/dev/null 2>&1; then
        echo "[ERROR] Kontener $SERVICE już istnieje."
        exit 1
    fi

done < <(docker compose config --services)

for SERVICE in fw-branch fw-cloud branch01 cloud01 remote01; do
    if docker container inspect "$SERVICE" >/dev/null 2>&1; then
        echo "[ERROR] Kontener $SERVICE już istnieje."
        exit 1
    fi
done

echo "[OK] Brak konfliktów."
"$ROOT/scripts/prepare-runtime.sh"

trap rollback ERR
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'RC=$?; if (( RC != 0 )); then
    trap - EXIT
    "$ROOT/scripts/down.sh" || true
fi' EXIT

echo "=== ETAP 3: Infrastruktura L2 ==="

"$ROOT/network/scripts/setup-network.sh"

echo "=== ETAP 4: Uruchamianie kontenerów ==="

SERVICES=$(docker compose config --services)

mapfile -t CORE_SERVICES < <(
    printf '%s\n' "$SERVICES" |
        grep -Fxv 'bekom-wazuh-manager'
)

docker compose up -d --no-build --pull never --no-deps "${CORE_SERVICES[@]}"

# Nie podłączamy hostów, zanim ich firewalle i dostęp SSH są gotowe.
"$ROOT/scripts/configure-local-security.sh"

echo "=== ETAP 5: Konfiguracja firewalli ==="

"$ROOT/scripts/configure-firewalls.sh"

echo "=== ETAP 6: Polityka bezpieczeństwa ==="

"$ROOT/network/scripts/apply-firewall-rules.sh"

echo "=== ETAP 7: Konfiguracja hostów ==="

"$ROOT/scripts/configure-hosts.sh"

echo "=== ETAP 8: Włączanie routingu ==="

"$ROOT/scripts/enable-forwarding.sh"

echo "=== ETAP 9: Integracja modułów ==="

"$ROOT/scripts/run-hooks.sh" post-network

echo "=== ETAP 10: Healthcheck ==="

"$ROOT/scripts/healthcheck.sh"

echo "=== ETAP 11: Stan kontenerów ==="

docker compose ps

trap - ERR EXIT INT TERM

echo
echo "========================================"
echo "[OK] Infrastruktura BEKOM uruchomiona."
echo "Czas uruchamiania: $((SECONDS - START_TIME)) s"
echo "========================================"
