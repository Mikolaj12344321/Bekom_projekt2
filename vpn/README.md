# Moduł B – VPN i lokalizacje zdalne

Właściciel: Montjoje. Zakres: **BEKOM-06 – lokalizacje zdalne i WAN**,
**BEKOM-07 – WireGuard site-to-site (A.SEC.1)**,
**BEKOM-08 – Remote Access VPN (A.SEC.2)**.
BEKOM-09 (Jump Server) rozszerzy ten katalog.

Dokumentacja projektowa (diagramy, hardening, klucze, model operacyjny,
uzasadnienia): [docs/vpn/README.md](../docs/vpn/README.md).

## 1. Zakres BEKOM-06

- FW-BRANCH i BRANCH-01 (Biuro 2, VLAN 110),
- FW-CLOUD i CLOUD-01 (Chmura, VLAN 210),
- REMOTE-01 (pracownik zdalny w WAN),
- podłączenie firewalli zdalnych i REMOTE-01 do symulowanego WAN 192.0.2.0/24,
- polityka bazowa nftables firewalli zdalnych (default drop).

Polityka bazowa dopuszcza ruch UDP WireGuard wyłącznie między firewallami
zdalnymi a FW-EDGE (przepływ F01). Tunele opisuje sekcja 9.

## 2. Topologia

```text
                         SW-WAN (br-wan, moduł A)
                         192.0.2.0/24, bez routera
        +-------------+-----------+-----------+-------------+
        |             |           |           |
     FW-EDGE      FW-BRANCH    FW-CLOUD    REMOTE-01
     .10 (A)        .20          .30          .40
                     |            |
                 br-branch     br-cloud
                 VLAN 110      VLAN 210
                     |            |
                 BRANCH-01     CLOUD-01
               10.20.10.10   10.30.10.10
```

Każda lokalizacja ma własny przełącznik (osobna domena L2). VLAN 110 i 210
są lokalne dla swoich lokalizacji i nie są rozciągane przez WAN ani VPN.

## 3. Adresacja

Źródłem adresacji jest [docs/addressing.csv](../docs/addressing.csv);
skrypty modułu czytają ten plik.

| Host | Interfejs | Adres | Brama | Przełącznik |
|---|---|---|---|---|
| FW-BRANCH | wan0 | 192.0.2.20/24 | – | br-wan |
| FW-BRANCH | lan0 | 10.20.10.1/24 | – | br-branch, VLAN 110 |
| BRANCH-01 | eth0 | 10.20.10.10/24 | 10.20.10.1 | br-branch, VLAN 110 |
| FW-CLOUD | wan0 | 192.0.2.30/24 | – | br-wan |
| FW-CLOUD | lan0 | 10.30.10.1/24 | – | br-cloud, VLAN 210 |
| CLOUD-01 | eth0 | 10.30.10.10/24 | 10.30.10.1 | br-cloud, VLAN 210 |
| REMOTE-01 | eth0 | 192.0.2.40/24 | – | br-wan |

## 4. Decyzje projektowe

| Decyzja | Uzasadnienie |
|---|---|
| Osobny projekt Compose `bekom-vpn` | Moduł uruchamiany i zatrzymywany niezależnie od infrastruktury lokalnej; główny `compose.yaml` pozostaje w rękach modułu A. |
| Obrazy `bekom/firewall:1.0` i `bekom/base-host:1.0` | Ten sam zestaw narzędzi co FW-EDGE/FW-INTERNAL (nftables, wireguard-tools, conntrack, ulogd2). |
| Osobne przełączniki `br-branch`, `br-cloud` z `vlan_filtering=1` | Niezależne domeny L2; porty access z jednym VLAN-em, bez VLAN 1. |
| Podłączenie do WAN przez `network/scripts/connect-access.sh` | Ponowne użycie skryptu modułu A (dopuszcza `br-wan`, VLAN 0). Dla przełączników lokalizacji – `vpn/scripts/connect-site-access.sh` z listą `br-branch:110`, `br-cloud:210`. |
| WAN bez routera, REMOTE-01 bez bramy | WAN symuluje Internet jako jeden segment; nie ma trasy z lokalizacji do sieci lokalnych poza tunelem. |
| Brak NAT na firewallach zdalnych | Zgodnie z kontraktem; hosty lokalizacji nie mają bezpośredniego wyjścia do WAN. |
| Polityka `default drop` w input, forward, output | Jak na FW-EDGE i FW-INTERNAL. `ip_forward=1` dopiero po weryfikacji polityki. |
| Antyspoofing na wan0 i lan0 | Z WAN nie przychodzą adresy prywatne; z LAN tylko podsieć lokalizacji. |
| WireGuard tylko z/do 192.0.2.10 | Hub-and-spoke: firewall zdalny nie przyjmuje i nie wysyła WireGuard do innych peerów (brak spoke-to-spoke). |
| NFLOG grupa 30 (FW-BRANCH), 40 (FW-CLOUD) | Kontynuacja konwencji 10 (EDGE) / 20 (INTERNAL); prefiksy `BEKOM FW-BRANCH DROP/ALLOW`. |
| ICMP echo tylko LAN → własna brama | Diagnostyka lokalna; ICMP z WAN blokowane jak na FW-EDGE. |

## 5. Struktura

```text
vpn/
├── README.md
├── compose.yaml
├── tunnels.csv                 # parametry tuneli site-to-site
├── keys/                       # klucze WireGuard (generowane, poza git)
├── remote/                     # obraz i firewall hosta REMOTE-01
├── firewall/
│   ├── branch/nftables.conf
│   └── cloud/nftables.conf
├── scripts/
│   ├── up.sh
│   ├── down.sh
│   ├── lib-wg.sh               # wspólne funkcje WireGuard
│   ├── s2s-up.sh
│   ├── ra-up.sh
│   └── connect-site-access.sh
└── tests/
    ├── test-sites.sh
    ├── test-s2s.sh
    └── test-ra.sh
scripts/hooks/pre-down/20-vpn.sh   # zatrzymanie modułu przy make down
```

## 6. Uruchomienie

Z katalogu głównego repozytorium:

```bash
make build                       # buduje obrazy wspólne z modułem A
                                 # (obraz REMOTE-01 buduje vpn/scripts/up.sh)
make up                          # infrastruktura lokalna (br-wan, FW-EDGE)
sudo ./vpn/scripts/up.sh         # lokalizacje zdalne + tunele
sudo ./vpn/tests/test-sites.sh   # testy BEKOM-06
sudo ./vpn/tests/test-s2s.sh     # testy BEKOM-07
sudo ./vpn/tests/test-ra.sh      # testy BEKOM-08
```

Zatrzymanie:

```bash
sudo ./vpn/scripts/down.sh       # tylko moduł VPN
make down                        # całość; hook pre-down zatrzymuje też moduł VPN
```

## 7. Testy

Skrypt `vpn/tests/test-sites.sh` zapisuje wyniki do
`evidence/bekom-06/test-results.txt` (ID, opis, wynik, znacznik czasu,
liczniki nftables).

| ID | Weryfikacja | Oczekiwanie |
|---|---|---|
| S01 | Adresy i bramy zgodne z addressing.csv | PASS |
| S02 | Podsieci lokalne, zdalne, VPN i WAN rozłączne; hosty mają tylko adres swojej podsieci | PASS |
| S03 | Porty na właściwych przełącznikach, access VLAN 110/210, 2 porty na przełącznik lokalizacji | PASS |
| S04 | Polityka DROP i IP forwarding na firewallach, brak forwardingu na hostach | PASS |
| S05 | Host lokalizacji → własna brama (ICMP) | ALLOW |
| S06 | REMOTE-01 → firewalle w WAN: ICMP blokowane, ARP potwierdza adres i MAC wan0 | DROP + ARP zgodny |
| S07 | FW-BRANCH/FW-CLOUD → FW-EDGE UDP 51820/51821 przyjęty przez EDGE (conntrack) | ALLOW |
| S08 | Lokalizacja ↔ lokalizacja, lokalizacja → WAN, spoke-to-spoke WireGuard, WireGuard z obcego źródła | DROP |

Brak odpowiedzi nie jest jedynym dowodem blokady: S06 potwierdza obecność
celu w segmencie (ARP), a S07/S08 opierają się na wpisach conntrack, które
powstają tylko dla pakietów zaakceptowanych przez filtr.

Wyniki: patrz `evidence/bekom-06/` po uruchomieniu testów.

## 8. Ograniczenia i integracja

- Moduł nie jest jeszcze uruchamiany przez `make up`. Hook `post-network`
  dodający porty do `br-wan` spowodowałby błąd `make healthcheck`
  (sprawdzenie „br-wan: 1 port”). Integracja z `make up` – w BEKOM-24,
  w uzgodnieniu z modułem A.
- `make healthcheck` przy uruchomionym module VPN zgłosi FAIL dla liczby
  portów `br-wan` (oczekiwane do czasu BEKOM-24).
- Tunele są konfigurowane na działającym kontenerze FW-EDGE (moduł A) przez
  `vpn/scripts/s2s-up.sh`; pliki modułu A nie są zmieniane. Reguły FW-EDGE
  dla F01, F03, F04 i F13 oraz antyspoofing `wg-branch`/`wg-cloud` pochodzą
  z `network/firewall/edge/nftables.conf`.
- F13 (JUMP-01 → adres LAN firewalla zdalnego, TCP 22) ma regułę na
  FW-BRANCH/FW-CLOUD i FW-EDGE; FW-INTERNAL oraz serwer SSH na firewallach
  zdalnych – BEKOM-09/25.
- `test-s2s.sh` uruchamia testową usługę TCP 22 na JUMP-01; po wdrożeniu
  sshd (BEKOM-09) test zostanie dostosowany.

## 9. WireGuard site-to-site (BEKOM-07, A.SEC.1)

### Topologia i adresacja

Hub-and-spoke: FW-EDGE jest jedynym koncentratorem, brak tunelu
FW-BRANCH ↔ FW-CLOUD.

```text
 BRANCH-01 ── FW-BRANCH wg0 10.255.1.2 ══UDP 51820══ wg-branch 10.255.1.1 ─┐
                                                                         FW-EDGE ── strefa żółta / MGMT
 CLOUD-01 ─── FW-CLOUD  wg0 10.255.2.2 ══UDP 51821══ wg-cloud  10.255.2.1 ─┘
```

| Tunel | EDGE | Peer | UDP | AllowedIPs na EDGE | AllowedIPs na peerze |
|---|---|---|---|---|---|
| branch | wg-branch 10.255.1.1/30 | FW-BRANCH wg0 10.255.1.2/30 | 51820 | 10.255.1.2/32, 10.20.10.0/24 | 10.255.1.1/32, 10.10.10.0/24, 10.10.50.0/24 |
| cloud | wg-cloud 10.255.2.1/30 | FW-CLOUD wg0 10.255.2.2/30 | 51821 | 10.255.2.2/32, 10.30.10.0/24 | 10.255.2.1/32, 10.10.10.0/24, 10.10.50.0/24 |

Parametry w `vpn/tunnels.csv`. Trasy: FW-EDGE `10.20.10.0/24 dev wg-branch`,
`10.30.10.0/24 dev wg-cloud`; peery `10.10.10.0/24` i `10.10.50.0/24 dev wg0`.
Bez NAT; hosty żółte trafiają do lokalizacji przez bramę domyślną FW-EDGE.

### Przepływy przez tunel

| ID | Ruch | FW-EDGE | Firewall zdalny |
|---|---|---|---|
| F03 | BRANCH-01/CLOUD-01 → PROXY-01 TCP 443 | forward wg-* → dmz0 | forward lan0 → wg0 |
| F04 | PROXY-01 → BRANCH-01/CLOUD-01 TCP 8443 | forward dmz0 → wg-* | forward wg0 → lan0 |
| F13 | JUMP-01 → 10.20.10.1/10.30.10.1 TCP 22 | forward dmz0 → wg-* | input wg0 |

Wszystko inne jest blokowane na trzech poziomach: AllowedIPs (kryptograficzne
powiązanie adresu źródłowego z kluczem), trasy (brak tras do stref
niebieskiej, zielonej, czerwonej i SOC na peerach) oraz nftables
(antyspoofing `wg0`, default drop).

### Klucze

| Element | Realizacja |
|---|---|
| Generowanie | `s2s-up.sh` przy pierwszym uruchomieniu, `wg genkey`/`wg genpsk` w kontenerze FW-EDGE |
| Przechowywanie | `vpn/keys/` na hoście, katalog 700, pliki 600, wykluczony w `.gitignore` |
| Separacja | osobna para kluczy dla każdego końca każdego tunelu (EDGE ma inny klucz na `wg-branch` i `wg-cloud`) + PSK na tunel |
| Przekazanie | `wg setconf` przez stdin – klucz prywatny trafia do jądra, nie do systemu plików kontenera |
| Rotacja | usunięcie plików tunelu w `vpn/keys/` i ponowne `vpn/scripts/up.sh` |
| Odebranie dostępu | `wg set wg-<tunel> peer <klucz publiczny> remove` na FW-EDGE i usunięcie plików peera |

### Testy (`vpn/tests/test-s2s.sh`)

| ID | Weryfikacja | Oczekiwanie |
|---|---|---|
| T01 | Adresy interfejsów tunelowych | PASS |
| T02 | Handshake < 180 s na obu końcach obu tuneli | PASS |
| T03 | AllowedIPs dokładnie wg tabeli, trasy przez interfejsy tunelowe | PASS |
| T04 | Uprawnienia `vpn/keys`, brak kluczy w repozytorium, 4 różne klucze publiczne | PASS |
| T05 | F03, F04 przez oba tunele (usługi testowe `probe.py`) | ALLOW |
| T06 | PCAP: w WAN tylko UDP 51820, brak TCP; TCP 443 widoczny wyłącznie w `wg0` | PASS |
| T07 | Lokalizacje → WEB-01, DB-01, JUMP-01 przy działającej usłudze (kontrola z autoryzowanego źródła) | DROP |
| T08 | BRANCH-01 ↔ CLOUD-01 (spoke-to-spoke) | DROP |

Dowody: `evidence/bekom-07/` – `test-results.txt`, `wan-branch.pcap/.txt`,
`wg0-branch.pcap/.txt`, `wg-show.txt` (klucze publiczne, bez prywatnych).

## 10. Remote Access VPN (BEKOM-08, A.SEC.2)

REMOTE-01 (`wg0` 10.40.10.10/32) ↔ FW-EDGE (`wg-remote` 10.40.10.1/24,
UDP 51822). Split tunnel: klient osiąga wyłącznie PROXY-01:443 (F03);
PROXY-01 osiąga klienta na TCP 8443 (F04). REMOTE-01 ma własny obraz
(`vpn/remote/Dockerfile`, klient WireGuard) i firewall hosta
(`vpn/remote/nftables.conf`, input drop).

Projekt, zarządzanie kluczami, porównanie z ZTNA, model operacyjny
i scenariusze testowe: [docs/vpn/remote-access.md](../docs/vpn/remote-access.md).
Testy: `vpn/tests/test-ra.sh` → `evidence/bekom-08/`.
