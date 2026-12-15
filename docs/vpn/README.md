# Moduł B – VPN i dostęp administracyjny (A.SEC.1, A.SEC.2, A.SEC.11)

Dokumentacja projektowa modułu B (BEKOM-10). Instrukcje uruchomienia
i testów: [vpn/README.md](../../vpn/README.md),
[access/README.md](../../access/README.md).

| Wymaganie | Usługa | Dokument | Issue |
|---|---|---|---|
| A.SEC.1 | WireGuard site-to-site (Biuro 2, Chmura) | [site-to-site.md](site-to-site.md) | BEKOM-06, BEKOM-07 |
| A.SEC.2 | Remote Access VPN (pracownik zdalny) | [remote-access.md](remote-access.md) | BEKOM-08 |
| A.SEC.11 | Jump Server, administracja przez MGMT | [../access/jump-server.md](../access/jump-server.md) | BEKOM-09 |

Każdy dokument zawiera: diagram, konfigurację i porty, wymagania
hardeningu, zarządzanie kluczami, rolę (prewencja / detekcja / reakcja),
model operacyjny (kto, kiedy, jak), uzasadnienie decyzji i wyniki testów.

## 1. Widok całości

```mermaid
flowchart LR
  subgraph WAN[WAN 192.0.2.0/24 - niezaufany]
    FB[FW-BRANCH .20]
    FC[FW-CLOUD .30]
    R[REMOTE-01 .40]
  end
  B[BRANCH-01<br/>10.20.10.10] --- FB
  C[CLOUD-01<br/>10.30.10.10] --- FC

  E[FW-EDGE 192.0.2.10<br/>wg-branch / wg-cloud / wg-remote]
  FB == "A.SEC.1 UDP 51820" ==> E
  FC == "A.SEC.1 UDP 51821" ==> E
  R == "A.SEC.2 UDP 51822" ==> E

  subgraph Y[Żółty VLAN 10]
    P[PROXY-01 10.10.10.20]
  end
  E -- "F03 443 / F04 8443" --- P

  I[FW-INTERNAL]
  E --- I
  subgraph M[MGMT VLAN 50]
    A[ADMIN-01] -- "F12 SSH" --> J[JUMP-01]
  end
  J -- "A.SEC.11 F13 SSH" --> I
  J -. "F13 do 10.20.10.1 / 10.30.10.1 przez tunele" .-> E
```

## 2. Porty i adresy

| Usługa | Interfejs / host | Adres | Port | Kierunek |
|---|---|---|---|---|
| Site-to-site branch | FW-EDGE `wg-branch` ↔ FW-BRANCH `wg0` | 10.255.1.1/30 ↔ 10.255.1.2/30 | UDP 51820 | tylko 192.0.2.20 ↔ 192.0.2.10 |
| Site-to-site cloud | FW-EDGE `wg-cloud` ↔ FW-CLOUD `wg0` | 10.255.2.1/30 ↔ 10.255.2.2/30 | UDP 51821 | tylko 192.0.2.30 ↔ 192.0.2.10 |
| Remote access | FW-EDGE `wg-remote` ↔ REMOTE-01 `wg0` | 10.40.10.1/24 ↔ 10.40.10.10/32 | UDP 51822 | dowolny adres WAN → 192.0.2.10 (roaming) |
| Aplikacja przez VPN | BRANCH-01, CLOUD-01, REMOTE-01 → PROXY-01 | 10.10.10.20 | TCP 443 | F03 |
| Usługa zwrotna | PROXY-01 → BRANCH-01, CLOUD-01, REMOTE-01 | | TCP 8443 | F04 |
| Bastion | ADMIN-01 → JUMP-01 | 10.10.50.20 → 10.10.50.10 | TCP 22 | F12 |
| Administracja | JUMP-01 → hosty i firewalle | allowlista `PermitOpen` | TCP 22 | F13 |
| Panel SIEM | JUMP-01 → SIEM-01 | 10.10.60.10 | TCP 443 | F14 |

## 3. Zasady wspólne

- **Najmniejsze uprawnienia na każdej warstwie**: AllowedIPs i trasy
  (co jest w ogóle osiągalne), firewalle sieciowe (co jest dozwolone),
  firewalle hostów i konfiguracja usług (kto i skąd).
- **Indywidualne klucze**: osobny klucz na każdy koniec każdego tunelu,
  na każdego użytkownika i administratora; brak kluczy współdzielonych;
  żadnych kluczy w repozytorium.
- **Brak zarządzania z WAN**: firewalle zdalne administrowane po adresie LAN
  przez tunel, tylko z JUMP-01.
- **Rozliczalność**: brak NAT (adres źródłowy = konkretna lokalizacja,
  użytkownik VPN lub administrator), logi firewalli i sshd z odciskami
  kluczy → SIEM.
- **Testy pozytywne i negatywne**: każda blokada weryfikowana przy działającej
  usłudze i z testem kontrolnym z autoryzowanego źródła.

## 4. Wyniki testów

| Zestaw | Zakres | Wynik | Dowody |
|---|---|---|---|
| `vpn/tests/test-sites.sh` | lokalizacje zdalne i WAN (BEKOM-06) | 51/51 PASS | `evidence/bekom-06/` |
| `vpn/tests/test-s2s.sh` | site-to-site (BEKOM-07) | 38/38 PASS | `evidence/bekom-07/` |
| `vpn/tests/test-ra.sh` | remote access (BEKOM-08) | 29/29 PASS | `evidence/bekom-08/` |
| `access/tests/test-access.sh` | jump server (BEKOM-09) | 44/44 PASS | `evidence/bekom-09/` |

## 5. Otwarte punkty integracji

| Punkt | Issue |
|---|---|
| Uruchamianie modułu VPN przez `make up` (zmiana sprawdzenia liczby portów `br-wan` w healthchecku) | BEKOM-24 |
| `jump01`/`admin01` na obrazie `bekom/access-ssh:1.0`, testy blokad SSH ze strefy zielonej i z WAN | BEKOM-25 |
| Reguła FW-INTERNAL dla F13 do 10.20.10.1/10.30.10.1 i sshd na firewallach zdalnych | BEKOM-25 |
| `net.ipv4.ip_forward=0` na hostach w głównym `compose.yaml` (obecnie dziedziczone 1) | moduł sieciowy |
| Logi FW-BRANCH/FW-CLOUD (NFLOG 30/40) i sshd JUMP-01 do SIEM | BEKOM-26 |
