# Moduł B – dostęp administracyjny (Jump Server, A.SEC.11)

Właściciel: Montjoje. Zakres: **BEKOM-09 – Jump Server**.
Integracja z infrastrukturą lokalną (VLAN 50, reguły FW-INTERNAL) – BEKOM-25.

## 1. Model dostępu

```text
 ADMIN-01 10.10.50.20 ──SSH──▶ JUMP-01 10.10.50.10 ──SSH (direct-tcpip)──▶ host / firewall :22
  klucz prywatny               bastion: brak powłoki,                    sshd: tylko z JUMP-01,
  firewall: wyjście            tylko ProxyJump do allowlisty             klucz z from="10.10.50.10"
  tylko do JUMP-01:22          (PermitOpen), firewall hosta
```

Administrator łączy się z ADMIN-01 przez `ssh <adres>`; konfiguracja klienta
wymusza `ProxyJump jump01` dla całej sieci 10.0.0.0/8. Sesja end-to-end jest
szyfrowana między ADMIN-01 a celem – JUMP-01 przekazuje tylko strumień TCP
i nie widzi treści ani klucza prywatnego.

| Element | Konfiguracja |
|---|---|
| Uwierzytelnianie | wyłącznie klucz publiczny ed25519 (`AuthenticationMethods publickey`); hasła, keyboard-interactive i puste hasła wyłączone |
| Konto | `admin`, bez hasła; `PermitRootLogin no` |
| Źródło | JUMP-01: `AllowUsers admin@10.10.50.20` + `from="10.10.50.20"` w `authorized_keys` + firewall hosta; host zarządzany: analogicznie dla 10.10.50.10 |
| Bastion | `PermitTTY no`, `ForceCommand /sbin/nologin` – brak powłoki; `AllowTcpForwarding local` – tylko ProxyJump, bez `-R`; `PermitOpen` – lista `host:22` zarządzanych hostów i firewalli (F13) |
| Inne przekierowania | agent, X11, gniazda unix, tunele, `GatewayPorts` – wyłączone; na hostach zarządzanych `DisableForwarding yes` |
| `authorized_keys` | JUMP-01: `restrict,port-forwarding,from=…`; host zarządzany: `restrict,pty,from=…` |
| Kryptografia | host key i klucze użytkownika ed25519; KEX `sntrup761x25519-sha512` (hybrydowy postkwantowy), `curve25519-sha256`; szyfry AEAD |
| Klucze hostów | generowane przy wdrożeniu; klient `StrictHostKeyChecking yes` z przypiętymi kluczami (`known_hosts`) |
| Rozliczalność | `LogLevel VERBOSE` – każde logowanie z odciskiem klucza (`/var/log/sshd.log`, do SIEM w BEKOM-25) |

## 2. Firewalle hostów

| Host | Wejście | Wyjście |
|---|---|---|
| ADMIN-01 (`firewall/admin.nft`) | tylko odpowiedzi | tylko TCP 22 i ICMP do JUMP-01 |
| JUMP-01 (`firewall/jump.nft`) | TCP 22 tylko z ADMIN-01 (F12) | TCP 22 do zbioru `managed` (F13), TCP 443 do SIEM-01 (F14) |
| Host zarządzany (`firewall/managed.nft`) | TCP 22 tylko z JUMP-01 | bez ograniczeń (usługi hosta – właściciel hosta) |

Reguły ładowane z hosta przez `nsenter` – kontenery nie potrzebują
`NET_ADMIN`.

## 3. Klucze

Para kluczy administratora powstaje **na ADMIN-01** (`ssh-keygen` w kontenerze)
i nie opuszcza go. Na JUMP-01 i hosty zarządzane trafia wyłącznie klucz
publiczny z opcjami ograniczającymi. W repozytorium nie ma żadnych kluczy;
klucze hostów generowane są przy wdrożeniu.

| Operacja | Procedura |
|---|---|
| Nowy administrator | klucz na jego stacji, dopisanie klucza publicznego do `authorized_keys` JUMP-01 i hostów |
| Odebranie dostępu | usunięcie linii klucza z `authorized_keys` (najpierw JUMP-01 – odcina dostęp do wszystkich celów naraz) |
| Rotacja | nowa para na ADMIN-01, `deploy.sh` ponownie dla JUMP-01 i hostów |
| Zmiana klucza hosta | aktualizacja `known_hosts` (`deploy.sh known-hosts`); inaczej klient odmawia połączenia |

## 4. Struktura

```text
access/
├── Dockerfile                  # bekom/access-ssh:1.0 (Alpine, OpenSSH)
├── config/
│   ├── sshd_common.conf        # wspólne utwardzenie sshd
│   ├── sshd_jump.conf          # bastion
│   ├── sshd_managed.conf       # host zarządzany / firewall
│   └── ssh_config_admin        # klient na ADMIN-01 (ProxyJump)
├── firewall/
│   ├── admin.nft
│   ├── jump.nft
│   └── managed.nft
├── scripts/
│   └── deploy.sh               # admin | jump | managed | known-hosts
└── tests/
    ├── compose.yaml            # izolowane środowisko testowe
    └── test-access.sh
```

## 5. Testy

Środowisko izolowane – nie wymaga `make up` i nie koliduje z laboratorium
(własny przełącznik `br-acc-test`, kontenery `bekom-acctest-*`, usuwane po
testach). Cel testowy zajmuje adres FW-INTERNAL w MGMT (10.10.50.1),
obecny na allowliście JUMP-01. Intruz (10.10.50.40) ma skradziony klucz
administratora.

```bash
sudo ./access/tests/test-access.sh
```

| ID | Weryfikacja | Oczekiwanie |
|---|---|---|
| A01 | Efektywna konfiguracja sshd JUMP-01 (`sshd -T`) | PASS |
| A02 | Efektywna konfiguracja sshd hosta zarządzanego | PASS |
| A03 | ADMIN-01 → JUMP-01 → cel przez ProxyJump i `ssh -J` | ALLOW |
| A04 | Bezpośrednio do celu; powłoka na JUMP-01; hasło; root; `-W` poza allowlistą i na inny port; `-R` | DROP / odmowa |
| A04 | Kontrola: `-W` do celu z allowlisty zwraca baner SSH | ALLOW |
| A05 | Skradziony klucz z innego hosta → JUMP-01, cel przez ProxyJump, cel bezpośrednio | DROP |
| A06 | Podmieniony klucz hosta JUMP-01 | odmowa klienta |
| A07 | Brak kluczy prywatnych na JUMP-01/celu i w repozytorium; klucz na ADMIN-01 600 | PASS |
| A08 | Logi z odciskiem klucza; liczniki drop firewalli hostów | PASS |

Dowody: `evidence/bekom-09/` – `test-results.txt`, `sshd-jump01.log`,
`sshd-managed.log`, `sshd-T-jump01.txt`, `host-firewalls.txt`.

## 6. Integracja (BEKOM-25)

- `jump01` i `admin01` w głównym `compose.yaml` na obrazie
  `bekom/access-ssh:1.0`, wdrożenie `deploy.sh` jako hook `post-network`.
- „Bezpośredni dostęp blokowany” w pełnej topologii: FW-INTERNAL
  (F13 tylko z JUMP-01 – reguła już istnieje), brak SSH z zielonej strefy
  i WAN; testy blokad z PC-01 i REMOTE-01.
- F13 do firewalli zdalnych (10.20.10.1, 10.30.10.1) przez tunele:
  reguły FW-EDGE i FW-BRANCH/FW-CLOUD istnieją; potrzebna reguła
  FW-INTERNAL `lan0.50 → dmz0` i sshd na firewallach zdalnych.
- sshd na hostach zarządzanych – w uzgodnieniu z właścicielem hostów
  (moduł D); `sshd_managed.conf` i `managed.nft` są gotowe do użycia.
