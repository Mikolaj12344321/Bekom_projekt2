#!/usr/bin/env bash

# BEKOM-09: testy Jump Servera (A.SEC.11) w izolowanym środowisku.
# Nie wymaga make up. Tworzy własny przełącznik br-acc-test i kontenery
# bekom-acctest-*, po testach je usuwa.
# Wyniki: evidence/bekom-09/

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ACCESS="$ROOT/access"
COMPOSE=(docker compose -f "$ACCESS/tests/compose.yaml")
DEPLOY="$ACCESS/scripts/deploy.sh"
EVIDENCE="$ROOT/evidence/bekom-09"
BRIDGE="br-acc-test"

ADMIN=bekom-acctest-admin
JUMP=bekom-acctest-jump
TARGET=bekom-acctest-target
INTRUDER=bekom-acctest-intruder

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

if ip link show "$BRIDGE" >/dev/null 2>&1 ||
   [[ -n "$("${COMPOSE[@]}" ps -aq 2>/dev/null)" ]]; then
    echo "[ERROR] Środowisko testowe już istnieje. Usuń je:"
    echo "  sudo docker compose -f access/tests/compose.yaml down; sudo ip link del $BRIDGE"
    exit 1
fi

mkdir -p "$EVIDENCE"
exec > >(tee "$EVIDENCE/test-results.txt") 2>&1
TEE_PID=$!

PASSED=0
FAILED=0
TOTAL=0

# KEEP=1: środowisko zostaje po teście (diagnostyka); usunięcie:
#   sudo docker compose -f access/tests/compose.yaml down
#   sudo ip link del br-acc-test
KEEP="${KEEP:-0}"

cleanup() {
    if [[ "$KEEP" == "1" ]]; then
        echo
        echo "[INFO] KEEP=1 - środowisko testowe pozostawione."
        return 0
    fi
    echo
    echo "=== Sprzątanie środowiska testowego ==="
    "${COMPOSE[@]}" down --remove-orphans >/dev/null 2>&1
    if ip link show "$BRIDGE" >/dev/null 2>&1; then
        for P in /sys/class/net/$BRIDGE/brif/*; do
            [[ -e "$P" ]] && ip link del "$(basename "$P")" 2>/dev/null
        done
        ip link del "$BRIDGE"
    fi
    echo "[OK] Usunięto kontenery bekom-acctest-* i $BRIDGE."
}
trap cleanup EXIT

result() {
    TOTAL=$((TOTAL + 1))
    if [[ "$1" == PASS ]]; then
        PASSED=$((PASSED + 1))
    else
        FAILED=$((FAILED + 1))
    fi
    printf '[%s] %s %s | %s\n' "$1" "$2" "$3" "$(date -Is)"
}

check() {
    local ID="$1" DESC="$2"
    shift 2
    if "$@" >/dev/null 2>&1; then
        result PASS "$ID" "$DESC"
    else
        result FAIL "$ID" "$DESC"
    fi
}

attach() {
    # attach KONTENER PORT ADRES
    # Unikalna nazwa tymczasowa i jawny losowy MAC: udev na Ubuntu nadaje
    # interfejsom wirtualnym MAC wyliczony z nazwy (MACAddressPolicy=
    # persistent) - ta sama nazwa w jednym procesie dawała ten sam MAC.
    local PID PEER="t${2#v-acc-}" MAC
    MAC=$(printf '02:%02x:%02x:%02x:%02x:%02x' \
        $((RANDOM % 256)) $((RANDOM % 256)) $((RANDOM % 256)) \
        $((RANDOM % 256)) $((RANDOM % 256)))
    PID=$(docker inspect -f '{{.State.Pid}}' "$1")
    {
        ip link add "$2" type veth peer name "$PEER" address "$MAC" &&
        ip link set dev "$2" alias BEKOM &&
        ip link set dev "$2" master "$BRIDGE" &&
        ip link set dev "$PEER" netns "$PID" &&
        nsenter -t "$PID" -n ip link set dev "$PEER" name eth0 &&
        nsenter -t "$PID" -n ip addr add "$3/24" dev eth0 &&
        nsenter -t "$PID" -n ip link set dev lo up &&
        nsenter -t "$PID" -n ip link set dev eth0 up &&
        ip link set dev "$2" up
    } || echo "[ERROR] attach $1 $2 $3 nie powiodło się."
    echo "[OK] $1: eth0 $3 ($2, MAC $(nsenter -t "$PID" -n cat /sys/class/net/eth0/address))"
}

macs_unique() {
    local C
    for C in "$ADMIN" "$JUMP" "$TARGET" "$INTRUDER"; do
        docker exec "$C" cat /sys/class/net/eth0/address
    done | sort | uniq -d | grep -q . && return 1
    return 0
}

# Diagnostyka sieci środowiska testowego -> evidence/bekom-09/diag.txt
diag() {
    local F="$EVIDENCE/diag.txt" C PID
    {
        echo "### $(date -Is) $1"
        echo "--- host"
        uname -r
        lsmod | grep -E '^br_netfilter' || echo "br_netfilter: brak"
        sysctl net.bridge.bridge-nf-call-iptables \
               net.bridge.bridge-nf-call-arptables 2>&1
        echo "--- bridge"
        ip -d link show "$BRIDGE" | head -n 3
        bridge link show master "$BRIDGE"
        bridge fdb show br "$BRIDGE" | grep -v permanent
        for C in "$ADMIN" "$JUMP" "$TARGET" "$INTRUDER"; do
            PID=$(docker inspect -f '{{.State.Pid}}' "$C")
            echo "--- $C (pid $PID)"
            nsenter -t "$PID" -n ip -br link
            nsenter -t "$PID" -n ip -br addr
            nsenter -t "$PID" -n ip neigh
            nsenter -t "$PID" -n sysctl net.ipv4.conf.eth0.arp_ignore \
                net.ipv4.conf.eth0.arp_filter net.ipv4.conf.all.rp_filter 2>&1
        done
        echo "--- arping ADMIN-01 -> JUMP-01 (L2, bez filtrów inet)"
        docker exec "$ADMIN" arping -c 2 -w 3 -I eth0 10.10.50.10 2>&1
        echo "--- ping INTRUDER -> JUMP-01 / TARGET (bez firewalla po stronie intruza)"
        docker exec "$INTRUDER" ping -c 1 -W 1 10.10.50.10 2>&1 | tail -n 2
        docker exec "$INTRUDER" ping -c 1 -W 1 10.10.50.1 2>&1 | tail -n 2
        echo
    } >> "$F" 2>&1
}

# ssh_as KONTENER ARGUMENTY... (użytkownik admin, bez interakcji)
ssh_as() {
    local C="$1"
    shift
    docker exec -u admin "$C" timeout 20 ssh -o BatchMode=yes "$@"
}

sshd_opt() {
    # sshd_opt KONTENER "opcja wartość" - efektywna konfiguracja sshd -T
    docker exec "$1" /usr/sbin/sshd -T -C "user=admin,host=x,addr=${3:-10.10.50.20}" |
        grep -Fx "$2"
}

# expect_fail ID OPIS WZORZEC_STDERR ŹRÓDŁO ARGUMENTY_SSH...
expect_fail() {
    local ID="$1" DESC="$2" PATTERN="$3" C="$4" OUT RC=0
    shift 4
    OUT=$(ssh_as "$C" "$@" 2>&1 </dev/null) || RC=$?
    if (( RC != 0 )) && { [[ -z "$PATTERN" ]] || grep -qiE "$PATTERN" <<< "$OUT"; }; then
        result PASS "$ID" "$DESC [odmowa: $(tail -n1 <<< "$OUT")]"
    else
        result FAIL "$ID" "$DESC [rc=$RC: $(tail -n1 <<< "$OUT")]"
    fi
}

no_private_keys() {
    # Na JUMP-01 i hoście zarządzanym brak kluczy prywatnych użytkowników.
    for C in "$JUMP" "$TARGET"; do
        [[ -z "$(docker exec "$C" find /home /root -name 'id_*' ! -name '*.pub' 2>/dev/null)" ]] ||
            return 1
    done
}

admin_key_mode() {
    [[ "$(docker exec "$ADMIN" stat -c '%a %U' /home/admin/.ssh/id_ed25519)" == "600 admin" ]]
}

repo_clean() {
    # Wzorzec nie dopasowuje sam siebie (nawias kwadratowy w źródle).
    ! git -C "$ROOT" grep -lE -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' -- access evidence >/dev/null 2>&1
}

log_has() {
    docker exec "$1" grep -E "$2" /var/log/sshd.log
}

drop_counter() {
    local PID N
    PID=$(docker inspect -f '{{.State.Pid}}' "$1")
    N=$(nsenter -t "$PID" -n nft list chain inet bekom_host input |
        awk '/counter packets .* drop$/ {print $3}' | tail -n1)
    [[ -n "$N" && "$N" -gt 0 ]]
}

echo "========================================"
echo "BEKOM-09 - Jump Server (A.SEC.11)"
echo "Start: $(date -Is)"
echo "========================================"

echo
echo "=== Środowisko testowe ==="

if ! docker image inspect bekom/access-ssh:1.0 >/dev/null 2>&1; then
    "${COMPOSE[@]}" build
fi

# Parametry jak br-wan modułu A (działający przełącznik bez VLAN).
ip link add name "$BRIDGE" type bridge \
    vlan_filtering 0 vlan_default_pvid 0 stp_state 0
ip link set dev "$BRIDGE" alias BEKOM
sysctl -qw "net.ipv6.conf.$BRIDGE.disable_ipv6=1"
ip link set dev "$BRIDGE" up

"${COMPOSE[@]}" up -d --no-build

attach "$ADMIN"    v-acc-admin  10.10.50.20
attach "$JUMP"     v-acc-jump   10.10.50.10
attach "$TARGET"   v-acc-target 10.10.50.1
attach "$INTRUDER" v-acc-intrud 10.10.50.40

rm -f "$EVIDENCE/diag.txt"
diag "po podłączeniu, przed wdrożeniem"

echo
echo "=== A00: Środowisko testowe L2/L3 ==="

check A00 "Unikalne adresy MAC kontenerów" macs_unique
check A00 "L2/L3: INTRUZ -> JUMP-01 ICMP (przed firewallami)" \
    docker exec "$INTRUDER" ping -c 1 -W 1 10.10.50.10
check A00 "L2/L3: INTRUZ -> cel 10.10.50.1 ICMP (przed firewallami)" \
    docker exec "$INTRUDER" ping -c 1 -W 1 10.10.50.1

echo
echo "=== Wdrożenie ==="

"$DEPLOY" admin "$ADMIN"
"$DEPLOY" jump "$JUMP" "$ADMIN"
"$DEPLOY" managed "$TARGET" "$ADMIN"
"$DEPLOY" known-hosts "$ADMIN" "10.10.50.10=$JUMP" "10.10.50.1=$TARGET"

# Intruz: ta sama konfiguracja klienta i SKRADZIONY klucz administratora,
# ale inny adres w sieci (10.10.50.40).
"$DEPLOY" admin "$INTRUDER"
for F in id_ed25519 id_ed25519.pub known_hosts; do
    docker exec "$ADMIN" cat "/home/admin/.ssh/$F" |
        docker exec -i -u admin "$INTRUDER" sh -c "cat > ~/.ssh/$F && chmod 600 ~/.ssh/$F"
done
# Intruz nie ma firewalla stacji administratora.
nsenter -t "$(docker inspect -f '{{.State.Pid}}' "$INTRUDER")" -n nft flush ruleset

diag "po wdrożeniu (sshd + firewalle hostów)"

echo
echo "=== A01: Konfiguracja sshd JUMP-01 (sshd -T) ==="

for OPT in \
    "passwordauthentication no" \
    "kbdinteractiveauthentication no" \
    "permitemptypasswords no" \
    "permitrootlogin no" \
    "pubkeyauthentication yes" \
    "authenticationmethods publickey" \
    "allowusers admin@10.10.50.20" \
    "permittty no" \
    "forcecommand /sbin/nologin" \
    "allowtcpforwarding local" \
    "allowagentforwarding no" \
    "allowstreamlocalforwarding no" \
    "x11forwarding no" \
    "permittunnel no" \
    "gatewayports no" \
    "loglevel VERBOSE"
do
    check A01 "JUMP-01: $OPT" sshd_opt "$JUMP" "$OPT"
done

echo
echo "=== A02: Konfiguracja sshd hosta zarządzanego ==="

for OPT in \
    "passwordauthentication no" \
    "permitrootlogin no" \
    "allowusers admin@10.10.50.10" \
    "disableforwarding yes"
do
    check A02 "MANAGED: $OPT" sshd_opt "$TARGET" "$OPT" 10.10.50.10
done

echo
echo "=== A03: Dostęp przez ProxyJump (ALLOW) ==="

OUT=$(ssh_as "$ADMIN" 10.10.50.1 hostname 2>&1)
if [[ "$OUT" == "managed01" ]]; then
    result PASS A03 "ADMIN-01 -> JUMP-01 -> 10.10.50.1: ssh hostname = $OUT"
else
    result FAIL A03 "ADMIN-01 -> JUMP-01 -> 10.10.50.1 [$OUT]"
fi

OUT=$(ssh_as "$ADMIN" -J jump01 10.10.50.1 id -un 2>&1)
if [[ "$OUT" == "admin" ]]; then
    result PASS A03 "ssh -J jump01: użytkownik na celu = $OUT"
else
    result FAIL A03 "ssh -J jump01 [$OUT]"
fi

echo
echo "=== A04: Ograniczenia bastionu ==="

expect_fail A04 "ADMIN-01 -> 10.10.50.1 bezpośrednio (bez JUMP-01)" "" \
    "$ADMIN" -o ProxyJump=none 10.10.50.1 true
expect_fail A04 "Powłoka na JUMP-01 niedostępna (ssh jump01 id)" "not available|PTY" \
    "$ADMIN" jump01 id
expect_fail A04 "Uwierzytelnianie hasłem odrzucone" "Permission denied \(publickey\)" \
    "$ADMIN" -o PubkeyAuthentication=no -o PasswordAuthentication=yes \
    -o KbdInteractiveAuthentication=yes jump01 true
expect_fail A04 "Logowanie root odrzucone" "Permission denied" \
    "$ADMIN" -l root jump01 true
expect_fail A04 "ssh -W do celu spoza allowlisty (10.10.50.40:22)" "administratively prohibited" \
    "$ADMIN" -W 10.10.50.40:22 jump01
expect_fail A04 "ssh -W do niedozwolonego portu (10.10.50.1:80)" "administratively prohibited" \
    "$ADMIN" -W 10.10.50.1:80 jump01
expect_fail A04 "Przekierowanie zdalne -R odrzucone" "forwarding failed|prohibited" \
    "$ADMIN" -N -o ExitOnForwardFailure=yes -R 2222:127.0.0.1:22 jump01

OUT=$(docker exec -u admin "$ADMIN" timeout 10 \
    ssh -o BatchMode=yes -W 10.10.50.1:22 jump01 </dev/null 2>/dev/null | head -c 64)
if grep -q '^SSH-2.0' <<< "$OUT"; then
    result PASS A04 "kontrola: ssh -W do celu z allowlisty działa [$(tr -d '\r\n' <<< "$OUT")]"
else
    result FAIL A04 "kontrola: ssh -W 10.10.50.1:22 [$OUT]"
fi

echo
echo "=== A05: Skradziony klucz z innego hosta ==="

expect_fail A05 "Intruz (10.10.50.40, klucz admina) -> JUMP-01" "" \
    "$INTRUDER" jump01 true
expect_fail A05 "Intruz -> 10.10.50.1 przez ProxyJump" "" \
    "$INTRUDER" 10.10.50.1 true
expect_fail A05 "Intruz -> 10.10.50.1 bezpośrednio" "" \
    "$INTRUDER" -o ProxyJump=none 10.10.50.1 true

echo
echo "=== A06: Przypięcie klucza hosta ==="

docker exec -u admin "$ADMIN" sh -c '
    ssh-keygen -q -t ed25519 -N "" -f /tmp/fake_host
    echo "10.10.50.10 $(cut -d" " -f1,2 /tmp/fake_host.pub)" > /tmp/bad_known_hosts
'
expect_fail A06 "Podmieniony klucz JUMP-01 -> połączenie odrzucone" "verification failed|IDENTIFICATION HAS CHANGED" \
    "$ADMIN" -o UserKnownHostsFile=/tmp/bad_known_hosts jump01 true

echo
echo "=== A07: Klucze ==="

check A07 "Brak kluczy prywatnych użytkowników na JUMP-01 i hoście zarządzanym" no_private_keys
check A07 "Klucz prywatny tylko na ADMIN-01 (600, admin)" admin_key_mode
check A07 "Brak kluczy prywatnych w repozytorium (access/, evidence/)" repo_clean

echo
echo "=== A08: Rozliczalność i firewalle hostów ==="

check A08 "JUMP-01 log: Accepted publickey od 10.10.50.20 z odciskiem klucza" \
    log_has "$JUMP" "Accepted publickey for admin from 10.10.50.20 .*SHA256:"
check A08 "Host zarządzany log: logowanie wyłącznie z 10.10.50.10" \
    log_has "$TARGET" "Accepted publickey for admin from 10.10.50.10 "
check A08 "JUMP-01: firewall odrzucił ruch intruza (licznik drop > 0)" drop_counter "$JUMP"
check A08 "Host zarządzany: firewall odrzucił ruch spoza JUMP-01 (licznik drop > 0)" drop_counter "$TARGET"

echo
echo "=== Dowody ==="

docker exec "$JUMP" cat /var/log/sshd.log > "$EVIDENCE/sshd-jump01.log"
docker exec "$TARGET" cat /var/log/sshd.log > "$EVIDENCE/sshd-managed.log"
docker exec "$JUMP" /usr/sbin/sshd -T -C user=admin,host=x,addr=10.10.50.20 \
    > "$EVIDENCE/sshd-T-jump01.txt"
for C in "$ADMIN" "$JUMP" "$TARGET"; do
    echo "--- $C ---"
    nsenter -t "$(docker inspect -f '{{.State.Pid}}' "$C")" -n nft list ruleset
done > "$EVIDENCE/host-firewalls.txt"
echo "[OK] evidence/bekom-09: sshd-jump01.log, sshd-managed.log, sshd-T-jump01.txt, host-firewalls.txt"

echo
echo "========================================"
echo "BEKOM-09 TEST RESULTS"
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $TOTAL"
echo "Koniec: $(date -Is)"
echo "========================================"

RC=0
(( FAILED == 0 )) || RC=1

cleanup
trap - EXIT
exec 1>&- 2>&-
wait "$TEE_PID"
exit "$RC"
