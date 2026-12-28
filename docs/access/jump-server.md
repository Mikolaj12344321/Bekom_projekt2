# Jump Server – A.SEC.11 (BEKOM-09)

Właściciel: moduł B (dostęp administracyjny). Implementacja: `access/`
(PR BEKOM-09). Testy: `access/tests/test-access.sh`, dowody:
`evidence/bekom-09/`. Integracja z topologią: BEKOM-25.

## 1. Cel

Jedyny punkt wejścia administracyjnego do infrastruktury. Administrator
pracuje na ADMIN-01 i łączy się z hostami oraz firewallami wyłącznie przez
JUMP-01 w strefie MGMT (VLAN 50). Brak zarządzania z WAN i ze strefy
zielonej (kontrakt §8, A.SEC.11).

## 2. Diagram

```mermaid
flowchart LR
  subgraph MGMT[MGMT - VLAN 50, 10.10.50.0/24]
    A[ADMIN-01 10.10.50.20<br/>klucz prywatny admina<br/>wyjście tylko do JUMP-01:22]
    J[JUMP-01 10.10.50.10<br/>sshd: brak powłoki<br/>tylko ProxyJump, PermitOpen]
  end
  I[FW-INTERNAL<br/>F13: tylko z JUMP-01]
  subgraph CEL[Zarządzane cele - TCP 22]
    H[Hosty: żółty, niebieski,<br/>zielony, czerwony, SOC]
    F[Firewalle: FW-EDGE 10.10.10.1,<br/>FW-INTERNAL 10.10.50.1]
    R[FW-BRANCH 10.20.10.1<br/>FW-CLOUD 10.30.10.1<br/>przez tunele WireGuard]
  end
  G[Strefa zielona / WAN]

  A -- "F12 SSH" --> J
  J -- "F13 SSH (direct-tcpip)" --> I
  I --> H
  I --> F
  I -- "FW-EDGE → wg-*" --> R
  G -. "DROP" .-> J
  G -. "DROP" .-> H
```

Sesja SSH jest szyfrowana end-to-end między ADMIN-01 a celem. JUMP-01
przekazuje jedynie strumień TCP (kanał `direct-tcpip`) – nie zna treści
sesji ani klucza prywatnego administratora i nie ma powłoki, w której
mógłby go przechowywać.

## 3. Konfiguracja i porty

| Element | ADMIN-01 | JUMP-01 | Host zarządzany |
|---|---|---|---|
| Rola | stacja administratora (klient) | bastion (sshd) | cel administracji (sshd) |
| Port | – | TCP 22 | TCP 22 |
| Logowanie z | – | tylko 10.10.50.20 | tylko 10.10.50.10 |
| Uwierzytelnianie | klucz ed25519 | wyłącznie klucz publiczny | wyłącznie klucz publiczny |
| Powłoka | tak | **nie** (`PermitTTY no`, `ForceCommand /sbin/nologin`) | tak |
| Przekierowania | `ProxyJump jump01` dla 10.0.0.0/8 | tylko lokalne do allowlisty `PermitOpen` | wyłączone (`DisableForwarding yes`) |
| `authorized_keys` | – | `restrict,port-forwarding,from="10.10.50.20"` | `restrict,pty,from="10.10.50.10"` |
| Firewall hosta | wejście: tylko odpowiedzi; wyjście: tylko JUMP-01:22 | wejście: 22 z ADMIN-01; wyjście: 22 do zarządzanych, 443 do SIEM-01 | wejście SSH tylko z JUMP-01 |

Przepływy (`docs/flows.csv`):

| ID | Ruch | Egzekwowanie |
|---|---|---|
| F12 | ADMIN-01 → JUMP-01 TCP 22 | firewall hosta ADMIN-01 i JUMP-01 (ten sam VLAN) |
| F13 | JUMP-01 → zarządzane hosty i firewalle TCP 22 | `PermitOpen`, firewall hosta JUMP-01, FW-INTERNAL (`managed_hosts`), FW-EDGE i firewalle zdalne dla 10.20.10.1/10.30.10.1, firewall hosta celu |
| F14 | JUMP-01 → SIEM-01 TCP 443 | firewall hosta JUMP-01, FW-INTERNAL |

## 4. Wymagania hardeningu

| Wymaganie | Realizacja |
|---|---|
| Brak haseł | `AuthenticationMethods publickey`, `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, konto bez hasła |
| Brak roota | `PermitRootLogin no`; `AllowUsers` tylko `admin` z określonego adresu |
| Ograniczenie źródła (3 warstwy) | `AllowUsers user@IP`, `from=` w `authorized_keys`, firewall hosta |
| Minimalny bastion | brak powłoki i TTY; tylko przekierowanie lokalne; bez `-R`, agenta, X11, gniazd unix, tuneli, `GatewayPorts` |
| Allowlista celów | `PermitOpen` – 18 par `adres:22` (hosty i firewalle z F13); inne adresy i porty: „administratively prohibited” |
| Kryptografia | klucze ed25519; KEX `sntrup761x25519-sha512` (hybrydowy postkwantowy) i `curve25519-sha256`; szyfry AEAD; MAC typu ETM |
| Przypięcie kluczy hostów | klient `StrictHostKeyChecking yes`, `known_hosts` generowane przy wdrożeniu |
| Odporność na brute force | `MaxAuthTries 3`, `LoginGraceTime 20`, `MaxStartups 10:30:60` |
| Rozliczalność | `LogLevel VERBOSE` – adres źródłowy i odcisk klucza przy każdym logowaniu |
| Brak kluczy w repozytorium | klucz administratora powstaje na ADMIN-01 i nie opuszcza go; klucze hostów generowane przy wdrożeniu |

## 5. Zarządzanie kluczami

| Etap | Procedura |
|---|---|
| Nowy administrator | para kluczy na jego stacji; klucz publiczny z opcjami `restrict` do `authorized_keys` JUMP-01 i celów (`access/scripts/deploy.sh`) |
| Odebranie dostępu | usunięcie klucza z `authorized_keys` JUMP-01 – jedna zmiana odcina dostęp do wszystkich celów; następnie z celów |
| Rotacja | nowa para na stacji administratora, ponowne wdrożenie; w produkcji okresowo (np. 90 dni) |
| Kompromitacja stacji | odebranie dostępu + przegląd logów JUMP-01 po odcisku klucza |
| Zmiana klucza hosta | aktualizacja `known_hosts` (`deploy.sh known-hosts`); bez niej klient odmawia połączenia (test A06) |

## 6. Rola i model operacyjny

| Rola | Opis |
|---|---|
| Prewencja | jedyny punkt wejścia administracyjnego; brak haseł i roota; allowlista źródeł i celów; brak powłoki na bastionie |
| Detekcja | logi sshd JUMP-01 (`Accepted publickey … SHA256:…`, odmowy) i liczniki drop firewalli hostów → SIEM; nieudane logowania i połączenia spoza ADMIN-01 jako alerty |
| Reakcja | usunięcie klucza z JUMP-01, zatrzymanie sshd na JUMP-01 (odcięcie całej administracji zdalnej), analiza logów po odcisku klucza |

| Kto | Kiedy | Jak |
|---|---|---|
| Administrator systemów | codzienna administracja | `ssh <cel>` z ADMIN-01 (ProxyJump automatycznie) |
| Właściciel modułu B | przyjęcie / odejście administratora, rotacja | zarządzanie `authorized_keys` (§5) |
| SOC | alert: logowanie spoza ADMIN-01, seria odmów, nieznany odcisk klucza | weryfikacja z właścicielem klucza, eskalacja |
| Właściciel modułu B | incydent | odcięcie dostępu na JUMP-01, nowe klucze przed przywróceniem |

## 7. Uzasadnienie decyzji

| Decyzja | Uzasadnienie | Alternatywa odrzucona |
|---|---|---|
| ProxyJump zamiast sesji na bastionie | klucz prywatny i treść sesji nie trafiają na JUMP-01; bastion bez powłoki ma minimalną powierzchnię ataku | logowanie na JUMP-01 i dalej `ssh` – klucz lub agent na bastionie |
| `PermitOpen` z listą celów | przejęty klucz nie daje tunelu do dowolnej usługi w sieci | `AllowTcpForwarding yes` bez ograniczeń |
| Klucz generowany na ADMIN-01 | klucz prywatny nigdy nie jest przesyłany ani przechowywany centralnie | generowanie na serwerze i dystrybucja |
| OpenSSH | standard, dojrzałe mechanizmy ograniczeń (`restrict`, `PermitOpen`, `from=`), pełne logi | bastion komercyjny / Teleport – większa złożoność i zależności w izolowanym labie |
| Firewall hosta niezależnie od FW-INTERNAL | ochrona wewnątrz VLAN 50 (ADMIN-01 i JUMP-01 w tym samym segmencie – FW-INTERNAL tego ruchu nie widzi) | poleganie tylko na firewallu sieciowym |

## 8. Testy i wyniki

`access/tests/test-access.sh` w izolowanym środowisku – A00–A08:
łączność środowiska, efektywna konfiguracja `sshd -T`, ProxyJump, odmowy
(dostęp bezpośredni, powłoka, hasło, root, `-W` poza allowlistą, `-R`),
skradziony klucz z innego adresu, podmieniony klucz hosta, higiena kluczy,
logi i liczniki. Wynik: 44/44 PASS (`evidence/bekom-09/test-results.txt`).

Weryfikacja blokad w pełnej topologii (ze strefy zielonej, z WAN, przez
FW-INTERNAL) – BEKOM-25.
