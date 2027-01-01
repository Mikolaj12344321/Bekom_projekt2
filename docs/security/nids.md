# Projekt NIDS – Suricata (A.SEC.3, BEKOM-13)

**Zakres:** projekt docelowy i wdrożenie BEKOM-29; odbiór 30/30.
**Rola bezpieczeństwa:** detekcja sieciowa (wsparcie reakcji poprzez alerty do SIEM).
**Powiązane dokumenty:** `docs/network/architecture.md`, `docs/addressing.csv`, `docs/flows.csv`, `docs/security/logging-soc.md`.

## 1. Cel i zakres

`NIDS-01` (Suricata) prowadzi pasywny nasłuch ruchu w strefach najbardziej narażonych na kontakt z sieciami zewnętrznymi i usługami współdzielonymi:

- **YELLOW (VLAN 10, `10.10.10.0/24`)** na przełączniku `br-dmz` (ruch między `FW-EDGE`, `FW-INTERNAL`, `DNS-01`, `PROXY-01`).
- **BLUE (VLAN 20, `10.10.20.0/24`)** na przełączniku `br-core` (ruch `WEB-01`, `SHARED-01`, `DNS-02` oraz ruch przechodzący przez port trunk `v-int-core` dla VLAN 20).

Sensor nie pełni funkcji routera ani IPS (brak blokowania pakietów inline), dzięki czemu awaria lub przeciążenie `NIDS-01` nie przerywa ruchu biznesowego.

## 2. Diagram architektury i kopiowania ruchu

```mermaid
flowchart LR
    subgraph DMZ["br-dmz (VLAN 10 – YELLOW)"]
        E[FW-EDGE dmz0] --- BD[br-dmz]
        BD --- D1[DNS-01]
        BD --- P1[PROXY-01]
        BD --- ID[FW-INTERNAL dmz0]
    end

    subgraph CORE["br-core (VLAN 20–60)"]
        IC[FW-INTERNAL lan0 trunk] --- BC[br-core]
        BC --- B20[VLAN 20: WEB-01, SHARED-01, DNS-02]
        BC --- S60[VLAN 60: SOC]
    end

    subgraph NIDS["NIDS-01 (Suricata, ip_forward=0)"]
        M0["mon0 (bez IP, tryb promisc)"]
        M1["mon1 (bez IP, tryb promisc)"]
        E0["eth0: 10.10.60.30/24"]
    end

    BD -.->|"SPAN / tc mirred (kopia TX/RX)"| M0
    BC -.->|"SPAN / tc mirred (filtr VLAN 20)"| M1
    E0 ---|"access 60"| S60
    E0 -->|"EVE JSON / rsyslog TLS TCP/6514"| SIEM["SIEM-01 (10.10.60.10)"]
    JUMP["JUMP-01 (10.10.50.10)"] -->|"F13b: SSH TCP/22"| E0
```

## 3. Interfejsy i wymagania sieciowe

| Interfejs | Adres IPv4 | Podłączenie | Tryb i funkcja |
|---|---|---|---|
| `eth0` | `10.10.60.30/24` (brama `10.10.60.1`) | `br-core`, port access VLAN 60 (`v-nids01`) | Zarządzanie (`SSH TCP/22` z `JUMP-01`, reguła `F13b`) i wysyłka alertów (`TCP/6514` TLS do `SIEM-01`) |
| `mon0` | brak | Kopia portu z `br-dmz` (VLAN 10) | Pasywny odbiór (`NO-ARP`, `PROMISC`, bez IP, bez trasy domyślnej) |
| `mon1` | brak | Kopia ruchu VLAN 20 z `br-core` | Pasywny odbiór (`NO-ARP`, `PROMISC`, bez IP, bez trasy domyślnej) |

### Mechanizm mirroringu w środowisku Linux Bridge
Wirtualne przełączniki `br-dmz` i `br-core` nie realizują natywnego protokołu SPAN znanego z przełączników sprzętowych. Do kopiowania ramek projekt przewiduje:
- **`tc mirred` (ingress/egress action mirror)** na portach `v-edge-dmz` i `v-int-dmz` (lub portach hostów VLAN 10) z przekierowaniem do `mon0` – zapewnia widoczność ruchu `WAN/VPN ↔ YELLOW` oraz `YELLOW ↔ INTERNAL` bez duplikowania ramek przez sam mostek.
- **`tc mirred`** na porcie `v-int-core` z filtrowaniem tagu 802.1Q `vlan_id 20` (plus opcjonalnie porty `v-web01`, `v-shared01`, `v-dns02`, jeśli wymagana jest także inspekcja ruchu wewnątrz VLAN 20) kierującym kopię do `mon1`.
- W środowisku produkcyjnym lub na hiperwizorze typu 1 odpowiednikiem są odpowiednio port SPAN/TAP albo lustro portu na Open vSwitch / `tc mirred` na interfejsach maszyn wirtualnych.

### Przepływy z udziałem `NIDS-01`
- `NIDS-01` (`10.10.60.30`) → `SIEM-01` (`10.10.60.10`), `TCP/6514` (TLS) – ruch wewnątrz VLAN 60, nie przechodzi przez `FW-INTERNAL`; egzekwowany przez lokalny firewall hostowy na `SIEM-01` (dozwolone źródło `10.10.60.30`).
- `JUMP-01` (`10.10.50.10`) → `NIDS-01` (`10.10.60.30`), `TCP/22` – dozwolone przez `F13b` na `FW-INTERNAL` oraz hostowy firewall `NIDS-01`.
- Wszystkie pozostałe połączenia przychodzące do `NIDS-01` i wychodzące z `mon0`/`mon1` są blokowane.

## 4. Wymagania konfiguracyjne i hardening

- **System i sieć:** `net.ipv4.ip_forward=0`; interfejsy `mon0`/`mon1` bez adresów IPv4/IPv6 (`ipv6.disable=1` lub brak autoconfig), wyłączony ARP i wyłączone offloadingi kart (`gro`, `lro`, `tso`, `rx/tx checksum offload`) na interfejsach monitorujących, aby Suricata widziała niezmienione ramki.
- **Konfiguracja Suricata (`suricata.yaml`):**
  - Tryb `af-packet` na `mon0` i `mon1` (`cluster-type: cluster_flow`, `tpacket-v3: yes`).
  - `HOME_NET`: `[10.10.10.0/24, 10.10.20.0/24]` (oraz definicje zmiennych dla serwerów `DNS_SERVERS`, `HTTP_SERVERS`).
  - Wyjście strukturalne `eve-log` w formacie JSON z włączonymi typami: `alert`, `dns`, `tls`, `http`, `smb`, `anomaly`, `flow`.
  - Praca usługi na koncie nieuprzywilejowanym po inicjalizacji gniazd (zminimalizowane capabilities: `CAP_NET_RAW`, `CAP_NET_ADMIN` tylko w zakresie potrzebnym do odbioru).
- **Eksport do SIEM (`A.SEC.3.1`):** lokalny `rsyslog` (moduł `imfile`) odczytuje plik `eve.json`, nakłada nagłówek identyfikujący `NIDS-01` i przesyła zdarzenia przez `TCP/6514` z TLS (wspólne CA, bez kluczy prywatnych w repozytorium) do `SIEM-01`. Kolejka dyskowa (`LinkedList`) zabezpiecza przed utratą alertów podczas chwilowej niedostępności kolektora.
- **Hardening:** wyłączone zbędne usługi; SSH wyłącznie z `JUMP-01` na klucze; brak logowania `root`; lokalny `nftables` z polityką domyślną `DROP` dla ruchu na `eth0`.

## 5. Reguły detekcji

Oprócz standardowego zestawu sygnatur (np. ET Open aktualizowanego w kontrolowanym procesie offline/staging) projekt definiuje lokalne reguły dopasowane do macierzy komunikacji i architektury BEKOM:

| ID reguły (propozycja) | Monitorowany VLAN | Warunek detekcji | Znaczenie |
|---|---|---|---|
| `SID 900001` | 10 (YELLOW) | Bezpośrednie zapytanie `DNS` do portu `53` z adresu innego niż `DNS-02` (`10.10.20.53`) do `DNS-01` (`10.10.10.10`) lub poza `DNS-01` | Ominięcie hierarchii DNS / próba eksfiltracji przez DNS |
| `SID 900002` | 10 (YELLOW) | Ruch `TCP/22` z hosta innego niż `JUMP-01` (`10.10.50.10`) kierowany do `DNS-01`/`PROXY-01` lub dalej | Próba nieautoryzowanej administracji / ruchu bocznego |
| `SID 900003` | 10 (YELLOW) | Ruch `HTTP` lub niespodziewane próby dostępu do `/app` na `PROXY-01` z adresów spoza zakresów VPN/zdalnych | Próba ominięcia segmentacji lub nadużycia reverse proxy |
| `SID 900004` | 20 (BLUE) | Próba połączenia z `WEB-01`/`SHARED-01`/`DNS-02` do `10.10.40.0/24` (RED) lub `10.10.50.0/24` (MGMT) | Naruszenie macierzy komunikacji (próba przejścia z DMZ do danych krytycznych) |
| `SID 900005` | 20 (BLUE) | Nietypowy skan portów (wysoka liczba pakietów `SYN` do wielu portów `SMB`/`HTTP`/`SSH`) spoza zatwierdzonego okna `SCAN-01` | Rozpoznanie sieciowe w strefie BLUE |
| `SID 900006` | 10, 20 | Połączenie `SMB` (`TCP/445`) do hosta innego niż `SHARED-01` (`10.10.20.20`) | Boczny ruch / szukanie udziałów sieciowych |

Proponowana postać przykładowej reguły lokalnej:

```text
alert tcp any any -> 10.10.40.0/24 any (msg:"BEKOM NIDS Unauthorized flow attempt from VLAN20 to RED"; flow:stateless; flags:S; threshold:type limit, track by_src, count 1, seconds 60; sid:900004; rev:1;)
```

## 6. Ograniczenia wynikające z szyfrowania

Ruch HTTPS (`PROXY-01:443`, `WEB-01:443`, `APP-01:8443`), tunele WireGuard oraz ewentualne szyfrowanie SMB3 ograniczają widoczność treści aplikacyjnej dla pasywnego NIDS:

- **Brak inspekcji payloadu (DPI):** przy TLS 1.3 i braku deszyfrowania na `NIDS-01` nie widać nagłówków HTTP, ścieżek (`/public` vs `/app`), ciał żądań ani prób wstrzyknięć SQL/XSS w warstwie aplikacyjnej.
- **Ruch tunelowany WireGuard:** na styku WAN pakiety są w całości zaszyfrowane w UDP (`51820–51822`); dlatego sensor monitoruje odszyfrowany ruch dopiero po terminacji tunelu na `FW-EDGE` (VLAN 10, `br-dmz`).
- **Co pozostaje widoczne:** adresy źródłowe i docelowe, porty, rozmiary i czasy pakietów, anomalie protokołów L3/L4, zapytania i odpowiedzi DNS (`DNS-01`, `DNS-02`), metadane handshake’u TLS (wersja, szyfry, odciski JA3/JA4, częściowo SNI przy braku ECH) oraz negocjacja połączeń SMB.
- **Mitygacja luk:** połączenie danych z NIDS z logami aplikacyjnymi (`PROXY-01`, `WEB-01`), logami `DNS-01`/`DNS-02`, logami `nftables` (`A.SEC.7`) i monitoringiem hostowym `HIDS-01` (`A.SEC.4`).

## 7. Model operacyjny (propozycja do zatwierdzenia)

| Rola | Odpowiedzialność | Częstotliwość |
|---|---|---|
| Analityk SOC | Przegląd alertów `NIDS-01` w `SIEM-01`, triaging fałszywych alarmów, eskalacja naruszeń macierzy | Bieżący dyżur; priorytet High w < 30 min (propozycja) |
| Administrator sieci/bezpieczeństwa | Utrzymanie reguł Suricata, strojenie `suppress`/wyjątków, kontrola działania `tc mirred` i statystyk dropów pakietów | Przegląd tygodniowy i po każdej zmianie `flows.csv` |
| Właściciel incydentu | Izolacja przejętego hosta, korelacja z logami firewalla i HIDS, raport poincydentowy | Na żądanie przy potwierdzonym zdarzeniu |

Scenariusz reakcji na alert wysoki (np. `SID 900004`):
1. Analityk sprawdza w `SIEM-01`, czy równolegle wystąpił `BEKOM FW-INTERNAL DROP` i czy zdarzenie dotyczy testu `SCAN-01` w zatwierdzonym oknie.
2. Jeśli brak okna zmian – weryfikuje logi hosta źródłowego i `HIDS-01` (gdy źródło jest w VLAN 30).
3. Przy podejrzeniu kompromitacji powiadamia administratora sieci w celu tymczasowej izolacji portu lub hosta oraz zabezpiecza zrzut PCAP i wpis `eve.json`.

## 8. Plan testów projektowych (dowody wykonawcze w sekcji 9)

| ID testu | Typ | Opis testu | Oczekiwany wynik i dowód |
|---|---|---|---|
| `NIDS-T1` | Pozytywny (monitoring) | Zapytanie DNS z `DNS-02` do `DNS-01` (UDP/53) | Rekord `dns` w `eve.json` oraz zdarzenie odebrane w `SIEM-01` |
| `NIDS-T2` | Pozytywny (detekcja) | Kontrolowane wywołanie ruchu pasującego do `SID 900004` z `WEB-01` do `10.10.40.10:5432` | Alert `SID 900004` w `eve.json` i widoczny w `SIEM-01` (równolegle `DROP` na `FW-INTERNAL`) |
| `NIDS-T3` | Negatywny (brak IP na portach pasywnych) | Próba wysłania `ping` / `TCP` z VLAN 10/20 w kierunku `NIDS-01` poza `eth0` | Brak odpowiedzi i brak adresu IP na `mon0`/`mon1` (`ip addr`) |
| `NIDS-T4` | Negatywny (brak routingu) | Próba użycia `NIDS-01` jako bramy dla innego hosta | `net.ipv4.ip_forward=0`, brak przekazywania pakietów |
| `NIDS-T5` | Pozytywny (ograniczenia TLS) | Ruch HTTPS `PROXY-01` → `WEB-01:443` | Widoczne metadane `tls`/`flow`, brak niezaszyfrowanego ciała HTTP (udokumentowane ograniczenie) |
| `NIDS-T6` | Pozytywny (odporność) | Chwilowe zatrzymanie odbiornika na `SIEM-01` i wygenerowanie alertu | Buforowanie w kolejce `rsyslog` i dosłanie po wznowieniu odbioru |

## 9. Implementacja integracyjna BEKOM-29

Zachowujemy adres NIDS-01 i zarządzanie przez istniejący port VLAN 60.
Wdrażamy osobny kontener Bekom NIDS oparty na Debian 13 (pakiet
Suricata 7 z repozytorium dystrybucji). Podczas budowania pobieramy
ET Open narzędziem suricata-update, dokładamy sześć lokalnych sygnatur
i wykonujemy test konfiguracji silnika. Wersję programu oraz skróty
obu plików reguł zapisujemy jako dowód. Jeśli pobranie ET Open się
nie powiedzie, budowanie kończy się błędem; w działającej sieci
nie otwieramy dostępu do Internetu w celu aktualizacji reguł.

### Mechanizm TAP

Tworzymy dwie oddzielne pary veth. Końce v-nids-tap0 i v-nids-tap1
na hoście nie należą do żadnego bridge'a. Drugi koniec każdej pary
trafia do przestrzeni NIDS jako mon0 i mon1, bez IPv4, IPv6 i ARP.
Hostowy ingress końców TAP odrzuca wszystkie ramki powrotne,
w tym ramki nadane bezpośrednio przez AF_PACKET. Reguły
nftables NIDS blokują również wejście i wyjście L3 na mon0/mon1.

- mon0 otrzymuje kopie ingress z v-edge-dmz, v-int-dmz,
  v-dns01 i v-proxy01 (również ruch wewnątrz YELLOW).
- mon1 otrzymuje kopie ingress z v-web01, v-shared01, v-dns02
  i z v-int-core po filtrze 802.1Q vlan_id 20. Nie kopiujemy
  ruchu innych VLAN-ów z trunku.
- Jedna kopia ramki na danym bridge'u; ten sam przepływ może być
  obserwowany na obu bridge'ach, co jest oczekiwane. W Suricata 7
  rozdzielamy stan przepływów według interfejsu capture
  (livedev.use-for-tracking), a w obrębie jednego TAP wyłączamy
  identyfikację przepływu po tagu VLAN (ruch access i trunk).

Konfigurujemy AF_PACKET w trybie workers z jedną nitką na TAP,
cluster_flow i TPACKET_V3. Na parach TAP wyłączamy agregację,
segmentację i, o ile sterownik pozwala, offload sum kontrolnych.
Nie modyfikujemy offloadów portów biznesowych. W środowisku veth
kopie ramek wychodzących mogą mieć jeszcze nieuzupełnione sumy
kontrolne, dlatego wyłączamy ich walidację w AF_PACKET i stream;
to świadome ograniczenie detekcji anomalii sum kontrolnych w labie.
Kontener ma NET_ADMIN i SYS_NICE na potrzeby inicjalizacji sensora
oraz standardowe NET_RAW; Suricata po inicjalizacji działa jako
użytkownik suricata, bez trybu privileged ani host networking.
Sensor nie pełni funkcji IPS i nie konfiguruje reguł DROP inline.

### Reguły i logowanie

Implementujemy reguły SID 900001–900006 opisane w sekcji 5.
900003 wykrywa próby plaintext HTTP na TCP/80 do PROXY-01;
nie deklarujemy inspekcji zaszyfrowanej ścieżki /app. 900005
jest heurystyką liczby SYN do wybranych portów w 10 s, a nie
licznikiem różnych portów; wykluczamy przewidziany adres SCAN-01,
bez dynamicznego harmonogramu okien skanowania. 900004 obejmuje
próby TCP SYN z BLUE do RED oraz MGMT niezależnie od portu.

EVE JSON zawiera typy alert, dns, tls, http, smb, anomaly i flow,
bez eksportowania surowych pakietów lub treści żądań w alertach.
Rsyslog odczytuje EVE przez imfile i przekazuje dane do SIEM-01
z certyfikatem klienta nids01.bekom.test oraz weryfikacją
certyfikatu serwera. Dedykowany filtr SIEM rozpoznaje adres
10.10.60.30 i tag nids-eve, zapisuje zdarzenia do nids.log;
panel F14 pokazuje odrębną sekcję NIDS. F16 nie wymaga
dodatkowej reguły na FW-INTERNAL, bo oba hosty są w SOC.
Rsyslog korzysta z kolejki LinkedList wspomaganej dyskiem
(do 128 MB) oraz ponawiania wysyłki. Kolejka odtwarzana jest
na tym samym kontenerze, nie po jego usunięciu. TCP/mTLS nie
zapewnia potwierdzenia aplikacyjnego każdego wpisu (możliwe
duplikaty lub utrata przy nagłej awarii). EVE i pliki SIEM
nie są objęte docelową produkcyjną retencją; w długim labie
musimy kontrolować wolny dysk.

### Odbiór

```bash
make down
make build-nids
make up
mkdir -p evidence/bekom-29
set -o pipefail
make test-nids 2>&1 | tee evidence/bekom-29/test-results.txt
```

Wdrożono siedem dodatkowych kontroli healthcheck i 30
sprawdzeń odbiorowych: działający sensor i poprawne pliki
reguł, mirroring obu stref i izolacja portów, zarządzanie
przez bastion, F16 i blokada nieuprawnionych połączeń,
rzeczywisty DNS i TLS na obu TAP, alert 900004 powiązany po
src/dst/port z DROP FW-INTERNAL, kolejka i panel SIEM oraz
działanie HTTPS podczas wstrzymania procesu IDS.
Test 900004 generuje jedną ramkę SYN z rzeczywistego
interfejsu WEB-01 jako kontrolowaną symulację hosta z root:
zwykły socket zatrzymałby firewall hostowy przed bridge'em.
Nie zmieniamy polityk hosta lub FW-INTERNAL ani nie otwieramy
połączenia z bazą. Próba odporności chwilowo blokuje wyłącznie
łącze eksportu NIDS -> SIEM, zamyka jego socket, generuje
nowy alert na monitorowanym bridge'u i przywraca łącze.
Sprawdzamy rzeczywiste zdarzenia i ich zgodność w EVE, SIEM
i panelu, bez sztucznych logów. Test nie symuluje trwałej
awarii dysku oraz nie sprawdza każdej sygnatury ET Open.
Wyniki końcowego przebiegu na VM: 30 PASS, 0 FAIL. Dowody: `evidence/bekom-29/final-tests.txt`, `nids-proof.json` i `sensor-version-rules.txt`. W trakcie integracji usunięto m.in. problem dostępu do plików eve.json i stats.log przez nieuprzywilejowany proces.
