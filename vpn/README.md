# Moduł B – VPN i lokalizacje zdalne

Właściciel: Montjoje. Zakres bieżący: **BEKOM-06 – lokalizacje zdalne i WAN**.
Kolejne etapy (BEKOM-07 WireGuard site-to-site, BEKOM-08 Remote Access VPN,
BEKOM-09 Jump Server) rozszerzają ten katalog.

## 1. Zakres BEKOM-06

- FW-BRANCH i BRANCH-01 (Biuro 2, VLAN 110),
- FW-CLOUD i CLOUD-01 (Chmura, VLAN 210),
- REMOTE-01 (pracownik zdalny w WAN),
- podłączenie firewalli zdalnych i REMOTE-01 do symulowanego WAN 192.0.2.0/24,
- polityka bazowa nftables firewalli zdalnych (default drop).

Tunele WireGuard nie są częścią tego etapu. Polityka bazowa dopuszcza już
ruch UDP WireGuard między firewallami zdalnymi a FW-EDGE (przepływ F01),
co pozwala zweryfikować ścieżkę WAN przed konfiguracją tuneli.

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
├── firewall/
│   ├── branch/nftables.conf
│   └── cloud/nftables.conf
├── scripts/
│   ├── up.sh
│   ├── down.sh
│   └── connect-site-access.sh
└── tests/
    └── test-sites.sh
scripts/hooks/pre-down/20-vpn.sh   # zatrzymanie modułu przy make down
```

## 6. Uruchomienie

Z katalogu głównego repozytorium:

```bash
make build                       # buduje obrazy wspólne z modułem A
make up                          # infrastruktura lokalna (br-wan, FW-EDGE)
sudo ./vpn/scripts/up.sh         # lokalizacje zdalne
sudo ./vpn/tests/test-sites.sh   # testy BEKOM-06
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
- Interfejsy tunelowe (wiersze `VPN-*` i `REMOTE` w addressing.csv) są
  pomijane w tym etapie.
