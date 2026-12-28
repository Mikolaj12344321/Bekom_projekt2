#!/usr/bin/env bash

# BEKOM-09: wdrożenie dostępu administracyjnego SSH (A.SEC.11).
#
# Użycie:
#   deploy.sh admin   KONTENER
#   deploy.sh jump    KONTENER KONTENER_ADMIN
#   deploy.sh managed KONTENER KONTENER_ADMIN
#   deploy.sh managed-ssh KONTENER KONTENER_ADMIN (bez zmiany nftables)
#   deploy.sh known-hosts KONTENER_ADMIN ADRES=KONTENER...
#
# Klucz użytkownika admin powstaje na ADMIN-01 i nie opuszcza go:
# na JUMP-01 i hosty zarządzane trafia tylko klucz publiczny.
# Firewalle hostów są ładowane z hosta (nsenter), kontenery nie
# potrzebują NET_ADMIN.

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ACCESS="$ROOT/access"

ADMIN01_IP="10.10.50.20"
JUMP01_IP="10.10.50.10"

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Wymagane uprawnienia root."
    exit 1
fi

running() {
    [[ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == "true" ]] || {
        echo "[ERROR] Kontener $1 nie działa."
        exit 1
    }
    docker exec "$1" test -x /usr/sbin/sshd || {
        echo "[ERROR] $1: brak OpenSSH (obraz bekom/access-ssh:1.0)."
        exit 1
    }
}

# put KONTENER PLIK_HOSTA ŚCIEŻKA UPRAWNIENIA [WŁAŚCICIEL]
put() {
    docker exec -i "$1" sh -c "cat > '$3' && chmod $4 '$3'" < "$2"
    [[ -n "${5:-}" ]] && docker exec "$1" chown "$5" "$3"
    return 0
}

firewall() {
    local PID
    PID=$(docker inspect -f '{{.State.Pid}}' "$1")
    nsenter -t "$PID" -n nft -c -f "$2"
    nsenter -t "$PID" -n nft -f "$2"
    echo "[OK] $1: firewall hosta $(basename "$2")"
}

admin_pub() {
    docker exec "$1" cat /home/admin/.ssh/id_ed25519.pub
}

# sshd ROLA KONTENER KONTENER_ADMIN OPCJE_KLUCZA
sshd_role() {
    local ROLE="$1" C="$2" ADMIN="$3" OPTS="$4"
    local AK

    running "$C"
    running "$ADMIN"

    docker exec "$C" sh -c '
        mkdir -p /run/sshd /var/log
        [ -s /etc/ssh/ssh_host_ed25519_key ] ||
            ssh-keygen -q -t ed25519 -N "" -f /etc/ssh/ssh_host_ed25519_key
        rm -f /etc/ssh/ssh_host_rsa_key* /etc/ssh/ssh_host_ecdsa_key*
        install -d -m 700 -o admin -g admin /home/admin/.ssh
    '

    put "$C" "$ACCESS/config/sshd_common.conf" /etc/ssh/sshd_common.conf 644
    put "$C" "$ACCESS/config/sshd_$ROLE.conf" /etc/ssh/sshd_config 644

    AK=$(mktemp)
    printf '%s %s\n' "$OPTS" "$(admin_pub "$ADMIN")" > "$AK"
    put "$C" "$AK" /home/admin/.ssh/authorized_keys 600 admin:admin
    rm -f "$AK"

    docker exec "$C" /usr/sbin/sshd -t

    docker exec "$C" sh -c '
        if [ -f /run/sshd.pid ]; then
            kill "$(cat /run/sshd.pid)" 2>/dev/null || true
        fi
        sleep 0.3
        /usr/sbin/sshd -E /var/log/sshd.log
    '

    echo "[OK] $C: sshd ($ROLE)"
}

CMD="${1:-}"
shift || true

case "$CMD" in

    admin)
        C="$1"
        running "$C"
        docker exec "$C" install -d -m 700 -o admin -g admin /home/admin/.ssh
        put "$C" "$ACCESS/config/ssh_config_admin" /home/admin/.ssh/config 600 admin:admin
        docker exec -u admin "$C" sh -c '
            [ -s ~/.ssh/id_ed25519 ] ||
                ssh-keygen -q -t ed25519 -N "" -C "admin@admin01" -f ~/.ssh/id_ed25519
        '
        firewall "$C" "$ACCESS/firewall/admin.nft"
        echo "[OK] $C: klient SSH, klucz $(docker exec "$C" ssh-keygen -lf /home/admin/.ssh/id_ed25519.pub | awk '{print $2}')"
        ;;

    jump)
        # Klucz: tylko przekierowanie portów (ProxyJump), tylko z ADMIN-01.
        sshd_role jump "$1" "$2" "restrict,port-forwarding,from=\"$ADMIN01_IP\""
        firewall "$1" "$ACCESS/firewall/jump.nft"
        ;;

    managed-ssh)
        # Zachowaj istniejące reguły urządzenia (np. routera lub usługi).
        sshd_role managed "$1" "$2" "restrict,pty,from=\"$JUMP01_IP\""
        ;;

    managed)
        # Klucz: terminal bez przekierowań, tylko z JUMP-01.
        sshd_role managed "$1" "$2" "restrict,pty,from=\"$JUMP01_IP\""
        firewall "$1" "$ACCESS/firewall/managed.nft"
        ;;

    known-hosts)
        # Przypięcie kluczy hostów (StrictHostKeyChecking yes).
        ADMIN="$1"
        shift
        KH=$(mktemp)
        for ENTRY in "$@"; do
            IP="${ENTRY%%=*}"
            C="${ENTRY#*=}"
            printf '%s %s\n' "$IP" \
                "$(docker exec "$C" cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)" >> "$KH"
        done
        put "$ADMIN" "$KH" /home/admin/.ssh/known_hosts 644 admin:admin
        rm -f "$KH"
        echo "[OK] $ADMIN: known_hosts ($#)"
        ;;

    *)
        sed -n '3,12p' "$0"
        exit 1
        ;;
esac
