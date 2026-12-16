#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPOSE="$ROOT/hosts/tests/compose.yaml"
BRIDGE="br-hosttest"

PASSED=0
FAILED=0

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Uruchom skrypt jako root."
    exit 1
fi

if ip link show "$BRIDGE" >/dev/null 2>&1; then
    echo "[ERROR] Mostek testowy $BRIDGE już istnieje."
    exit 1
fi

if [[ -n "$(docker ps -a --filter name=bekom-hosttest- -q)" ]]; then
    echo "[ERROR] Istnieją już kontenery bekom-hosttest-*."
    exit 1
fi

cleanup() {
    docker compose -f "$COMPOSE" down >/dev/null 2>&1 || true
    ip link del dev "$BRIDGE" >/dev/null 2>&1 || true
}

trap cleanup EXIT

pass() {
    echo "[PASS] $1"
    PASSED=$((PASSED + 1))
}

fail() {
    echo "[FAIL] $1"
    FAILED=$((FAILED + 1))
}

check() {
    local DESC="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        pass "$DESC"
    else
        fail "$DESC"
    fi
}

check_fail() {
    local DESC="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        fail "$DESC"
    else
        pass "$DESC"
    fi
}

attach_access() {
    local CONTAINER="$1"
    local VLAN="$2"
    local PORT="$3"
    local ADDRESS="$4"
    local GATEWAY="$5"
    local PID PEER="htp$$"

    PID=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")
    ip link add "$PORT" type veth peer name "$PEER"
    ip link set dev "$PORT" master "$BRIDGE"
    bridge vlan add dev "$PORT" vid "$VLAN" pvid untagged
    ip link set dev "$PEER" netns "$PID"
    nsenter -t "$PID" -n ip link set dev "$PEER" name eth0
    nsenter -t "$PID" -n ip addr add "$ADDRESS" dev eth0
    nsenter -t "$PID" -n ip link set dev lo up
    nsenter -t "$PID" -n ip link set dev eth0 up
    ip link set dev "$PORT" up
    nsenter -t "$PID" -n ip route replace default via "$GATEWAY" dev eth0
}

echo "=== 1. Budowanie obrazów ==="
"$ROOT/hosts/scripts/build.sh"

echo "=== 2. Kontrola braku kluczy w obrazach ==="
for IMG in bekom/host-base:1.0 bekom/host-pc:1.0 bekom/host-vault:1.0; do
    check "$IMG: brak zaszytych kluczy hosta SSH" \
        docker run --rm --entrypoint sh "$IMG" -c 'test -z "$(ls -A /etc/ssh/ssh_host_* 2>/dev/null || true)"'
done

echo "=== 3. Start kontenerów w network_mode: none ==="
docker compose -f "$COMPOSE" up -d
sleep 1

for HOST in pc01 pc02 vault01; do
    C="bekom-hosttest-$HOST"
    check "$HOST: kontener działa" \
        test "$(docker inspect -f '{{.State.Running}}' "$C")" = "true"
    check "$HOST: network_mode=none" \
        test "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$C")" = "none"
    check "$HOST: brak eth0 przed podłączeniem veth" \
        docker exec "$C" sh -c '! ip link show eth0 >/dev/null 2>&1'
    check "$HOST: sshd działa przed podłączeniem veth" \
        docker exec "$C" sh -c 'test -f /run/sshd.pid && kill -0 "$(cat /run/sshd.pid)"'
    check "$HOST: ip_forward=0 i disable_ipv6=1" \
        docker exec "$C" sh -c 'test "$(sysctl -n net.ipv4.ip_forward)" = "0" && test "$(sysctl -n net.ipv6.conf.all.disable_ipv6)" = "1"'
done

echo "=== 4. Weryfikacja narzędzi diagnostycznych i sshd ==="
for BIN in ip ss ping curl dig nc tcpdump traceroute nft openssl python3 ssh sshd psql smbclient; do
    check "pc01: narzędzie $BIN dostępne" \
        docker exec bekom-hosttest-pc01 sh -c "command -v $BIN"
done

for BIN in ip ss ping curl dig nc tcpdump traceroute nft openssl python3 ssh sshd; do
    check "vault01: narzędzie $BIN dostępne" \
        docker exec bekom-hosttest-vault01 sh -c "command -v $BIN"
done

check "pc01: konto nieuprzywilejowane worker istnieje" \
    docker exec bekom-hosttest-pc01 id worker

for HOST in pc01 vault01; do
    C="bekom-hosttest-$HOST"
    check "$HOST: sshd PermitRootLogin=no i PasswordAuthentication=no" \
        docker exec "$C" sh -c '/usr/sbin/sshd -T | grep -Fx "permitrootlogin no" && /usr/sbin/sshd -T | grep -Fx "passwordauthentication no" && /usr/sbin/sshd -T | grep -Fx "disableforwarding yes"'
done

echo "=== 5. Podłączanie interfejsów veth (VLAN 30, 40, 50) ==="
ip link add name "$BRIDGE" type bridge vlan_filtering 1
ip link set dev "$BRIDGE" up

attach_access bekom-hosttest-pc01    30 v-ht-pc01  10.10.30.10/24 10.10.30.1
attach_access bekom-hosttest-pc02    30 v-ht-pc02  10.10.30.11/24 10.10.30.1
attach_access bekom-hosttest-vault01 40 v-ht-vault 10.10.40.20/24 10.10.40.1
attach_access bekom-hosttest-redpeer 40 v-ht-redp  10.10.40.10/24 10.10.40.1
attach_access bekom-hosttest-jump    50 v-ht-jump  10.10.50.10/24 10.10.50.1

# Podłączenie symulowanego routera między VLAN 30, 40 i 50 na potrzeby testu SSH z JUMP-01.
RPID=$(docker inspect -f '{{.State.Pid}}' bekom-hosttest-router)
ip link add v-ht-rtr type veth peer name htr$$
ip link set dev v-ht-rtr master "$BRIDGE"
bridge vlan del dev v-ht-rtr vid 1 2>/dev/null || true
for V in 30 40 50; do
    bridge vlan add dev v-ht-rtr vid "$V"
done
ip link set dev htr$$ netns "$RPID"
nsenter -t "$RPID" -n ip link set dev htr$$ name lan0
nsenter -t "$RPID" -n ip link set dev lo up
nsenter -t "$RPID" -n ip link set dev lan0 up
ip link set dev v-ht-rtr up
for V in 30 40 50; do
    nsenter -t "$RPID" -n ip link add link lan0 name "lan0.$V" type vlan id "$V"
    nsenter -t "$RPID" -n ip addr add "10.10.$V.1/24" dev "lan0.$V"
    nsenter -t "$RPID" -n ip link set dev "lan0.$V" up
done

echo "=== 6. Ładowanie firewalli hostowych nftables ==="
"$ROOT/hosts/scripts/apply-host-firewalls.sh" \
    "bekom-hosttest-pc01=$ROOT/hosts/pc/nftables.conf" \
    "bekom-hosttest-pc02=$ROOT/hosts/pc/nftables.conf" \
    "bekom-hosttest-vault01=$ROOT/hosts/vault/nftables.conf"

echo "=== 7. Testy komunikacji, izolacji L2 i SSH ==="
# Konfiguracja tymczasowego klucza testowego w pamięci kontenera jump-sim.
docker exec -u admin bekom-hosttest-jump \
    ssh-keygen -q -t ed25519 -N "" -f /home/admin/.ssh/id_ed25519
PUBKEY=$(docker exec bekom-hosttest-jump cat /home/admin/.ssh/id_ed25519.pub)

for TARGET in bekom-hosttest-pc01 bekom-hosttest-pc02 bekom-hosttest-vault01; do
    docker exec "$TARGET" sh -c \
        "printf 'restrict,pty,from=\"10.10.50.10\" %s\n' '$PUBKEY' > /home/admin/.ssh/authorized_keys && chown admin:admin /home/admin/.ssh/authorized_keys && chmod 600 /home/admin/.ssh/authorized_keys"
done

# Skopiowanie tego samego klucza na pc01 i red-peer w celu potwierdzenia, że nawet ze skradzionym kluczem ruch spoza JUMP-01 jest blokowany.
PRIVKEY=$(docker exec bekom-hosttest-jump cat /home/admin/.ssh/id_ed25519)
for ATTACKER in bekom-hosttest-pc01 bekom-hosttest-redpeer; do
    docker exec "$ATTACKER" sh -c \
        "printf '%s\n' '$PRIVKEY' > /home/admin/.ssh/id_ed25519 && chown admin:admin /home/admin/.ssh/id_ed25519 && chmod 600 /home/admin/.ssh/id_ed25519"
done

check "PC-01 -> PC-02: ICMP echo dozwolone wewnątrz VLAN 30" \
    docker exec bekom-hosttest-pc01 ping -c 2 -W 1 10.10.30.11

docker exec -d bekom-hosttest-pc02 python3 -m http.server 8080 >/dev/null 2>&1 || true
sleep 0.5
check_fail "PC-01 -> PC-02:8080: nieautoryzowany port TCP zablokowany na PC-02" \
    docker exec bekom-hosttest-pc01 nc -z -w 1 10.10.30.11 8080

check_fail "PC-01 -> PC-02:22: SSH wewnątrz VLAN 30 zablokowane mimo posiadania klucza" \
    docker exec -u admin bekom-hosttest-pc01 ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=2 admin@10.10.30.11 true

check_fail "DB-SIM (10.10.40.10) -> VAULT-01: ICMP wewnątrz VLAN 40 zablokowane" \
    docker exec bekom-hosttest-redpeer ping -c 1 -W 1 10.10.40.20

check_fail "DB-SIM (10.10.40.10) -> VAULT-01:22: SSH wewnątrz VLAN 40 zablokowane" \
    docker exec -u admin bekom-hosttest-redpeer ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=2 admin@10.10.40.20 true

check_fail "VAULT-01 -> DB-SIM: inicjowanie połączeń wychodzących z VAULT-01 zablokowane" \
    docker exec bekom-hosttest-vault01 ping -c 1 -W 1 10.10.40.10

check "JUMP-01 -> PC-01:22: autoryzowane logowanie SSH kluczem działa" \
    docker exec -u admin bekom-hosttest-jump ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=3 admin@10.10.30.10 true

check "JUMP-01 -> PC-02:22: autoryzowane logowanie SSH kluczem działa" \
    docker exec -u admin bekom-hosttest-jump ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=3 admin@10.10.30.11 true

check "JUMP-01 -> VAULT-01:22: autoryzowane logowanie SSH kluczem działa" \
    docker exec -u admin bekom-hosttest-jump ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=3 admin@10.10.40.20 true

check_fail "JUMP-01 -> VAULT-01:22: logowanie na konto root odrzucone" \
    docker exec -u admin bekom-hosttest-jump ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=3 root@10.10.40.20 true

echo
echo "=== PODSUMOWANIE ==="
echo "PASSED: $PASSED"
echo "FAILED: $FAILED"
echo "TOTAL:  $((PASSED + FAILED))"

if (( FAILED > 0 )); then
    exit 1
fi

echo "[OK] Wszystkie testy bazowych obrazów hostów zakończone powodzeniem."
