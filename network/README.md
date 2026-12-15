# Moduł infrastruktury sieciowej – BEKOM

## 1. Cel modułu

Moduł zapewnia automatyczne tworzenie wirtualnej
infrastruktury sieciowej warstwy drugiej (L2)
z wykorzystaniem Linux Bridge, VLAN 802.1Q,
interfejsów veth oraz Docker network namespaces.

Infrastruktura stanowi podstawę segmentacji sieci,
routingu, filtrowania ruchu oraz integracji usług
bezpieczeństwa projektu BEKOM.

## 2. Wymagania środowiskowe

Środowisko referencyjne:

- Ubuntu 24.04 LTS, x86_64
- Docker Engine 28.2.2
- Docker Compose 2.40.3
- Bash
- iproute2
- util-linux
- tcpdump
- Obsługa Linux Bridge, veth i 802.1Q w jądrze Linux

Instalacja podstawowych zależności:

```bash
sudo apt install -y iproute2 util-linux tcpdump
```

Skrypty sieciowe wymagają uprawnień root.

## 3. Architektura

```text
                    SW-WAN
                    br-wan
                       |
                    FW-EDGE
                       |
                    SW-DMZ
                    br-dmz
                     VLAN 10
                   /   |   \
                 DNS PROXY  FW-INTERNAL
                                |
                           Trunk 802.1Q
                                |
                             SW-CORE
                             br-core
                                |
          +---------+---------+---------+---------+
          |         |         |         |         |
        VLAN 20   VLAN 30   VLAN 40   VLAN 50   VLAN 60
         BLUE      GREEN      RED       MGMT      SOC
```

### Przełączniki

| Interfejs | Nazwa | VLAN filtering | Przeznaczenie |
|---|---|---|---|
| br-wan | SW-WAN | Nie | Symulowany Internet |
| br-dmz | SW-DMZ | Tak | Strefa YELLOW |
| br-core | SW-CORE | Tak | Strefy wewnętrzne |

### Adresacja

| Strefa | VLAN | Podsieć | Brama |
|---|---:|---|---|
| WAN | - | 192.0.2.0/24 | - |
| YELLOW | 10 | 10.10.10.0/24 | 10.10.10.1 |
| BLUE | 20 | 10.10.20.0/24 | 10.10.20.1 |
| GREEN | 30 | 10.10.30.0/24 | 10.10.30.1 |
| RED | 40 | 10.10.40.0/24 | 10.10.40.1 |
| MGMT | 50 | 10.10.50.0/24 | 10.10.50.1 |
| SOC | 60 | 10.10.60.0/24 | 10.10.60.1 |

FW-INTERNAL posiada dodatkowy interfejs w strefie
YELLOW o adresie 10.10.10.254/24.

## 4. Struktura modułu

```text
network/
├── README.md
├── scripts/
│   ├── setup-network.sh
│   ├── connect-access.sh
│   ├── connect-trunk.sh
│   └── cleanup-network.sh
└── tests/
    ├── compose.yaml
    └── test-vlan.sh
```

## 5. Tworzenie infrastruktury

Polecenia należy wykonywać z głównego katalogu repozytorium.

```bash
sudo ./network/scripts/setup-network.sh
```

Skrypt tworzy trzy przełączniki Linux Bridge.
Ponowne uruchomienie nie powoduje duplikowania
istniejących przełączników.

Przełączniki nie posiadają adresów IP ani połączeń
z fizycznymi interfejsami hosta.

## 6. Podłączanie kontenerów

Kontenery korzystające z infrastruktury BEKOM
powinny być uruchamiane z konfiguracją:

```yaml
network_mode: none
```

Interfejsy sieciowe są tworzone przez skrypty modułu
i przenoszone do network namespace kontenera.

### Port access

Składnia:

```text
connect-access.sh KONTENER BRIDGE VLAN PORT INTERFEJS IP [BRAMA]
```

Przykład podłączenia PC-01 do VLAN 30:

```bash
sudo ./network/scripts/connect-access.sh \
    pc01 br-core 30 v-pc01 eth0 \
    10.10.30.10/24 10.10.30.1
```

Przykład podłączenia serwera WWW do VLAN 20:

```bash
sudo ./network/scripts/connect-access.sh \
    web01 br-core 20 v-web01 eth0 \
    10.10.20.10/24 10.10.20.1
```

Przykład podłączenia serwera DNS do VLAN 10:

```bash
sudo ./network/scripts/connect-access.sh \
    dns01 br-dmz 10 v-dns01 eth0 \
    10.10.10.10/24 10.10.10.1
```

Port access posiada jeden VLAN oraz ustawienia
PVID i Egress Untagged.

Dla br-wan należy podać VLAN 0, oznaczający
segment bez filtrowania VLAN.

### Port trunk

Składnia:

```text
connect-trunk.sh KONTENER BRIDGE PORT INTERFEJS VLAN...
```

Przykład:

```bash
sudo ./network/scripts/connect-trunk.sh \
    fw-internal br-core v-fwint lan0 \
    20 30 40 50 60
```

Trunk przenosi ramki tagowane zgodnie z IEEE 802.1Q.
Nie posiada domyślnego PVID ani nietagowanego VLAN-u.

Konfiguracja podinterfejsów VLAN i routingu
należy do modułu firewalla.

## 7. Mechanizmy bezpieczeństwa

- Separacja domen rozgłoszeniowych przez VLAN.
- Fizycznie rozdzielone wirtualne przełączniki WAN,
  DMZ i CORE.
- Brak domyślnego przypisania portów do VLAN 1.
- Jawna lista dozwolonych VLAN-ów.
- Brak nietagowanego VLAN-u na trunku.
- Brak adresacji IP na przełącznikach.
- Izolacja stosów sieciowych kontenerów.
- Weryfikacja przynależności przełączników i portów
  do projektu przed ich usunięciem.

Segmentacja VLAN nie zastępuje firewalla.
Kontrola komunikacji pomiędzy strefami realizowana
jest przez osobny moduł routingu i filtrowania ruchu.

## 8. Testy automatyczne

Testy należy wykonywać przed uruchomieniem
docelowej infrastruktury projektu.

```bash
sudo ./network/tests/test-vlan.sh
```

Skrypt tworzy tymczasowe kontenery, podłącza je
do przełączników, wykonuje testy i usuwa
środowisko testowe po zakończeniu.

### Wyniki testów

| ID | Test | Wynik |
|---|---|---|
| T01 | Komunikacja w WAN | PASS |
| T02 | Komunikacja w VLAN 10 | PASS |
| T03 | Komunikacja w VLAN 30 | PASS |
| T04 | Trunk VLAN 20 | PASS |
| T05 | Trunk VLAN 30 | PASS |
| T06 | Trunk VLAN 40 | PASS |
| T07 | Trunk VLAN 50 | PASS |
| T08 | Trunk VLAN 60 | PASS |
| T09 | Izolacja GREEN - BLUE | PASS |
| T10 | Izolacja GREEN - RED | PASS |
| T11 | Izolacja GREEN - MGMT | PASS |
| T12 | Izolacja GREEN - SOC | PASS |
| T13 | Izolacja GREEN - YELLOW | PASS |
| T14 | Izolacja GREEN - WAN | PASS |

Podsumowanie: 14/14 testów zakończonych poprawnie.

Testy negatywne wykorzystują adresy IP należące
do wspólnej podsieci, aby zweryfikować izolację
na poziomie Ethernet niezależnie od routingu IP.

Zestaw testów stanowi podstawowy test regresyjny.
Nie obejmuje wszystkich możliwych par VLAN-ów
ani docelowych reguł firewalli.

## 9. Diagnostyka

```bash
ip -br link show type bridge
bridge vlan show
bridge link show master br-core
bridge fdb show br br-core
ip -d link show br-core
```

Przechwytywanie ramek na trunku:

```bash
sudo tcpdump -eni v-fwint
```

## 10. Usuwanie infrastruktury

```bash
sudo ./network/scripts/cleanup-network.sh
```

Skrypt usuwa przełączniki i podłączone do nich
porty należące do projektu BEKOM.

Nie usuwa kontenerów, obrazów Docker ani innych
sieci hosta.

## 11. Ograniczenia

Konfiguracja sieci jest tworzona dynamicznie.
Po restarcie hosta lub odtworzeniu kontenerów
należy ponownie utworzyć odpowiednie połączenia.

Skrypty connect-access.sh i connect-trunk.sh
odmawiają nadpisania istniejących interfejsów.

Topologia nie zawiera redundantnych połączeń L2,
dlatego STP jest wyłączony.

Moduł nie realizuje routingu, VPN ani filtrowania
ruchu między strefami. Funkcje te są implementowane
w osobnych modułach projektu.
