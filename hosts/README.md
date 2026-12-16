# Bazowe obrazy hostów (`hosts/`)

Moduł dostarcza wspólny utwardzony obraz bazowy dla hostów końcowych oraz docelowe obrazy i reguły firewalli hostowych dla stacji roboczych `PC-01`, `PC-02` (`VLAN 30 GREEN`) i węzła `VAULT-01` (`VLAN 40 RED`).

## 1. Struktura katalogu

```text
hosts/
├── compose.yaml                    # definicje kontenerów pc01, pc02, vault01
├── base/
│   ├── Dockerfile                  # bekom/host-base:1.0 (Alpine 3.22, diagnostyka, OpenSSH, nftables)
│   ├── entrypoint.sh               # start w network_mode: none, generowanie klucza hosta, sshd
│   └── sshd_config                 # utwardzona konfiguracja OpenSSH (tylko admin@10.10.50.10)
├── pc/
│   ├── Dockerfile                  # bekom/host-pc:1.0 (PC-01, PC-02: psql, smbclient, konto worker)
│   └── nftables.conf               # firewall hostowy dla PC-01 i PC-02
├── vault/
│   ├── Dockerfile                  # bekom/host-vault:1.0 (VAULT-01 w strefie RED)
│   └── nftables.conf               # firewall hostowy dla VAULT-01 (blokada INPUT oraz OUTPUT)
├── scripts/
│   ├── build.sh                    # budowanie wszystkich obrazów bazowych
│   └── apply-host-firewalls.sh     # ładowanie reguł nftables przez nsenter
└── tests/
    ├── compose.yaml                # izolowane środowisko testowe
    └── test-base-hosts.sh          # testy obrazów, veth, izolacji L2 i SSH
```

## 2. Obrazy i zainstalowane narzędzia

| Obraz | Kontenery docelowe | Zawartość |
|---|---|---|
| `bekom/host-base:1.0` | Wspólna baza dla hostów modułu `hosts/` | `alpine:3.22`, `bash`, `iproute2` (`ip`, `ss`), `iputils` (`ping`), `curl`, `bind-tools` (`dig`, `nslookup`), `netcat-openbsd` (`nc`), `tcpdump`, `traceroute`, `nftables`, `openssl`, `procps`, `python3`, `ca-certificates`, `openssh-server`, `openssh-client`, konto `admin` bez hasła |
| `bekom/host-pc:1.0` | `PC-01` (`pc01`), `PC-02` (`pc02`) | Dziedziczy z `bekom/host-base:1.0`, dodaje `postgresql-client` (`psql`), `samba-client` (`smbclient`), nieuprzywilejowane konto `worker` oraz profil `/etc/nftables.d/host.nft` |
| `bekom/host-vault:1.0` | `VAULT-01` (`vault01`) | Dziedziczy z `bekom/host-base:1.0`, katalog `/var/lib/bekom-vault` (`0700`) oraz profil `/etc/nftables.d/host.nft` z blokadą ruchu wychodzącego |

## 3. Praca w `network_mode: none` i podłączanie `veth`

1. Kontenery uruchamiają się z `network_mode: none` bez interfejsu `eth0` i bez opublikowanych portów na hoście.
2. Skrypt `entrypoint.sh` przy pierwszym starcie generuje lokalny klucz hosta `/etc/ssh/ssh_host_ed25519_key` (w obrazach i repozytorium nie ma żadnych kluczy prywatnych), weryfikuje `sshd -t`, uruchamia `/usr/sbin/sshd -E /var/log/sshd.log` i utrzymuje kontener przy życiu w pętli obsługującej sygnały `SIGTERM`/`SIGINT` (dzięki czemu przeładowanie `sshd` przez zewnętrzne skrypty wdrożeniowe nie zatrzymuje kontenera).
3. Po uruchomieniu kontenera skrypty infrastrukturalne podłączają parę `veth` jako `eth0` do odpowiedniego portu access przełącznika (`VLAN 30` dla `pc01`/`pc02`, `VLAN 40` dla `vault01`) i ładują firewall hostowy przez `nsenter` bez nadawania kontenerom uprawnienia `NET_ADMIN`.

## 4. Firewalle hostowe i SSH

- **`sshd_config`:** wyłącznie klucze `ssh-ed25519`, `AuthenticationMethods publickey`, `PermitRootLogin no`, `PasswordAuthentication no`, `DisableForwarding yes`, `AllowUsers admin@10.10.50.10`.
- **`PC-01`, `PC-02` (`hosts/pc/nftables.conf`):** `INPUT policy drop` (akceptowane `lo`, `established,related`, `TCP/22` wyłącznie z `JUMP-01` `10.10.50.10` oraz `ICMP echo-request` z `10.10.50.10` i `10.10.30.0/24`), `FORWARD policy drop`, `OUTPUT policy accept` (umożliwia wykonywanie testów pozytywnych i negatywnych z poziomu stacji roboczych).
- **`VAULT-01` (`hosts/vault/nftables.conf`):** `INPUT policy drop` (wyłącznie `TCP/22` i `ICMP echo-request` z `10.10.50.10`, całkowita blokada ruchu od sąsiednich hostów w `VLAN 40`), `FORWARD policy drop`, `OUTPUT policy drop` (całkowity zakaz inicjowania nowych połączeń wychodzących ze strefy `RED`).

## 5. Budowanie i testowanie

Budowanie obrazów:

```bash
./hosts/scripts/build.sh
```

lub przez Docker Compose:

```bash
docker compose -f hosts/compose.yaml build
```

Uruchomienie izolowanych testów modułowych na systemie Linux (nie koliduje z głównym środowiskiem, tworzy tymczasowy mostek `br-hosttest` i kontenery `bekom-hosttest-*` usuwane automatycznie po zakończeniu):

```bash
sudo ./hosts/tests/test-base-hosts.sh
```

## 6. Wyniki weryfikacji i materiały dowodowe

Przeprowadzono budowę wszystkich trzech obrazów (`bekom/host-base:1.0`, `bekom/host-pc:1.0`, `bekom/host-vault:1.0`) oraz weryfikację kontenerów uruchomionych w `network_mode: none` (`55/55 PASS`). Artefakty zapisano w `evidence/bekom-17/`:

- `evidence/bekom-17/test-results.txt` – log weryfikacji składni skryptów, braku kluczy w obrazach, uruchomienia `pc01`, `pc02`, `vault01` w `network_mode: none`, parametrów `sysctl`, działania `sshd` oraz obecności wszystkich narzędzi diagnostycznych i kont nieuprzywilejowanych;
- `evidence/bekom-17/nftables-pc.txt` – załadowany i zweryfikowany w jądrze zestaw reguł `table inet bekom_host` dla `PC-01` i `PC-02`;
- `evidence/bekom-17/nftables-vault.txt` – załadowany i zweryfikowany w jądrze zestaw reguł `table inet bekom_host` dla `VAULT-01`;
- `evidence/bekom-17/sshd-effective.txt` – efektywna konfiguracja `/usr/sbin/sshd -T`.
