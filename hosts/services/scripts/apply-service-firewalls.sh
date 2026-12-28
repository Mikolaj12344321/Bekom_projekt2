#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

apply_rules() {
    local CONTAINER="$1"
    local RULESET="$2"
    local PID

    if [[ ! -f "$RULESET" ]]; then
        echo "[ERROR] Brak pliku reguł: $RULESET"
        exit 1
    fi

    if [[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null)" != "true" ]]; then
        echo "[ERROR] Kontener $CONTAINER nie działa."
        exit 1
    fi

    PID=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")

    nsenter -t "$PID" -n sysctl -qw \
        net.ipv4.ip_forward=0 \
        net.ipv4.conf.all.accept_redirects=0 \
        net.ipv4.conf.default.accept_redirects=0 \
        net.ipv4.conf.all.send_redirects=0 \
        net.ipv4.conf.default.send_redirects=0 \
        net.ipv4.conf.all.accept_source_route=0

    nsenter -t "$PID" -n nft -c -f "$RULESET"
    nsenter -t "$PID" -n nft -f "$RULESET"

    echo "[OK] $CONTAINER: załadowano $(basename "$RULESET")"
}

if [[ $# -gt 0 ]]; then
    for SPEC in "$@"; do
        CONTAINER="${SPEC%%=*}"
        RULESET="${SPEC#*=}"
        apply_rules "$CONTAINER" "$RULESET"
    done
else
    apply_rules proxy01  "$ROOT/hosts/services/proxy/nftables.conf"
    apply_rules web01    "$ROOT/hosts/services/web/nftables.conf"
    apply_rules app01    "$ROOT/hosts/services/app/nftables.conf"
    apply_rules db01     "$ROOT/hosts/services/db/nftables.conf"
    apply_rules shared01 "$ROOT/hosts/services/shared/nftables.conf"
fi
