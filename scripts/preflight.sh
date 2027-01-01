#!/usr/bin/env bash

set -euo pipefail

ERRORS=0

ok() {
    echo "[OK] $*"
}

error() {
    echo "[ERROR] $*" >&2
    ERRORS=$((ERRORS + 1))
}

warning() {
    echo "[WARN] $*"
}

echo "========================================"
echo "BEKOM – weryfikacja środowiska"
echo "========================================"

if [[ "$(uname -s)" == "Linux" ]]; then
    ok "System operacyjny: Linux"
else
    error "Wymagany jest system Linux."
fi

ARCH="$(uname -m)"

case "$ARCH" in
    x86_64)
        ok "Architektura: $ARCH"
        ;;
    aarch64)
        warning "ARM64 – zgodność wszystkich obrazów wymaga weryfikacji."
        ;;
    *)
        error "Nieobsługiwana architektura: $ARCH"
        ;;
esac

echo
echo "=== Wymagane narzędzia ==="

for CMD in \
    docker \
    ip \
    ss \
    bridge \
    tc \
    ethtool \
    nsenter \
    nft \
    sysctl \
    python3 \
    openssl \
    tcpdump \
    make \
    git \
    modprobe
do
    if command -v "$CMD" >/dev/null 2>&1; then
        ok "$CMD"
    else
        error "Brak polecenia: $CMD"
    fi
done

echo
echo "=== Docker ==="

if docker info >/dev/null 2>&1; then
    ok "Docker Engine dostępny"
else
    error "Brak dostępu do Docker Engine."
fi

if docker compose version >/dev/null 2>&1; then
    ok "$(docker compose version)"
else
    error "Brak Docker Compose v2."
fi

echo
echo "=== Moduły jądra ==="

if [[ $EUID -eq 0 ]]; then

    for MODULE in \
        bridge \
        8021q \
        veth \
        nf_tables \
        nf_conntrack \
        nf_nat \
        nfnetlink_log \
        wireguard
    do
        if modprobe "$MODULE" 2>/dev/null; then
            ok "$MODULE"
        else
            error "Nie można załadować modułu: $MODULE"
        fi
    done

else

    error "Uruchom skrypt z uprawnieniami root."

fi

echo
echo "=== Zasoby sprzętowe ==="

RAM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
CPU_COUNT=$(nproc)
DISK_MB=$(df -Pm . | awk 'NR==2 {print $4}')

echo "RAM:       ${RAM_MB} MB"
echo "CPU:       ${CPU_COUNT} logicznych procesorów"
echo "Wolny dysk: ${DISK_MB} MB"

if (( RAM_MB < 8000 )); then
    warning "Mniej niż 8 GB RAM."
fi

if (( CPU_COUNT < 4 )); then
    warning "Mniej niż 4 logiczne procesory."
fi

if (( DISK_MB < 20000 )); then
    warning "Mniej niż 20 GB wolnego miejsca."
fi

echo
echo "=== Interfejsy infrastruktury ==="

for BRIDGE in br-wan br-dmz br-core; do

    if ip link show "$BRIDGE" >/dev/null 2>&1; then

        if [[ -d "/sys/class/net/$BRIDGE/bridge" ]] &&
           [[ "$(cat "/sys/class/net/$BRIDGE/ifalias")" == "BEKOM" ]]; then

            ok "$BRIDGE należy do infrastruktury BEKOM"

        else

            error "Konflikt nazwy interfejsu: $BRIDGE"

        fi

    else

        ok "Nazwa $BRIDGE jest dostępna"

    fi

done

echo
echo "========================================"

if (( ERRORS > 0 )); then
    echo "[FAIL] Liczba błędów: $ERRORS"
    exit 1
fi

echo "[OK] Środowisko spełnia podstawowe wymagania."
