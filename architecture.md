# BEKOM – kontrakt architektoniczny v1.1

Wariant A: nowe biuro firmy | Projekt 2 + Laboratorium 2 | Semestr 26Z

## 1. Cel i status
Dokument stanowi wspólny kontrakt implementacyjny czterech modułów. Podstawą jest instrukcja BEKOM26Z-Proj-Lab-2, strony 3–7 i 11–17. Adresacja, nazwy, porty i technologie poniżej są decyzjami projektowymi zespołu do zatwierdzenia przed rozpoczęciem implementacji. Nie są wynikami wykonanych testów.

Projekt obejmuje wszystkie ARCH.1–11 i A.SEC.1–11. PoC obejmuje VLAN 802.1Q, routing, firewalle, VPN site-to-site, testy oraz fakultatywną usługę SIEM i logi firewalli. Dwa tunele site-to-site są naszym rozszerzeniem minimum laboratoryjnego. Remote Access VPN jest projektowany, a jego wdrożenie zalecane dla pełniejszej weryfikacji. NIDS, HIDS i skaner wymagają pełnego projektu, lecz nie pełnej instalacji w PoC.

## 2. Topologia

```mermaid
flowchart TD
 WAN[Internet laboratoryjny] --- EDGE[FW-EDGE]
 WAN --- BR[FW-BRANCH]
 WAN --- CL[FW-CLOUD]
 WAN --- REM[REMOTE-01]
 BR --- B[BRANCH-01]
 CL --- C[CLOUD-01]
 EDGE --- Y[ŻÓŁTY VLAN 10]
 Y --- INT[FW-INTERNAL]
 INT --- BLUE[NIEBIESKI VLAN 20]
 INT --- G[ZIELONY VLAN 30]
 INT --- R[CZERWONY VLAN 40]
 INT --- M[MGMT VLAN 50]
 INT --- S[SOC VLAN 60]
```

Wszystkie lokalne VLAN są przenoszone przez jeden SW-CORE (Linux Bridge z vlan_filtering=1). Diagram pokazuje logiczne połączenia L3, nie osobne fizyczne przełączniki. Firewalle są routerami stanowymi z nftables. Nie ma routingu na SW-CORE. Porty hostów są access, porty firewalli trunk z ograniczoną listą VLAN. Każdy VLAN ma osobną domenę L2.

FW-EDGE odpowiada za WAN, VPN i ochronę brzegu. FW-INTERNAL realizuje routing i filtrowanie pomiędzy wszystkimi sześcioma lokalnymi VLAN-ami. Oba urządzenia mają interfejs w VLAN 10. Hosty żółte korzystają z FW-EDGE jako bramy domyślnej oraz z jawnych tras do pozostałych lokalnych podsieci przez FW-INTERNAL. Pozostałe hosty lokalne mają jedną bramę: FW-INTERNAL. Centralizacja polityki wewnętrznej upraszcza routing, konfigurację i testowanie, kosztem większej zależności od jednego firewalla.

## 3. Strefy i adresacja

| VLAN | Strefa | Sieć | Brama | Model zaufania |
|---|---|---|---|---|
|10|ŻÓŁTY|10.10.10.0/24|10.10.10.1|Brzeg, niski poziom zaufania|
|20|NIEBIESKI|10.10.20.0/24|10.10.20.1|DMZ, usługi współdzielone|
|30|ZIELONY|10.10.30.0/24|10.10.30.1|Stacje i aplikacja, ograniczone zaufanie|
|40|CZERWONY|10.10.40.0/24|10.10.40.1|Dane krytyczne, minimalny dostęp|
|50|MGMT|10.10.50.0/24|10.10.50.1|Administracja uprzywilejowana|
|60|SOC|10.10.60.0/24|10.10.60.1|Telemetria i detekcja|
|110|BIURO 2|10.20.10.0/24|10.20.10.1|Lokalizacja zdalna|
|210|CHMURA|10.30.10.0/24|10.30.10.1|Lokalizacja zdalna|
|—|VPN pracowników|10.40.10.0/24|10.40.10.1|Niezaufani klienci po uwierzytelnieniu|
|—|WAN|192.0.2.0/24|—|Izolowana symulacja Internetu|

VLAN 110 i 210 są lokalne dla odpowiednich lokalizacji, nie są rozciągane przez VPN. WAN nie jest prawdziwym Internetem. Pobieranie pakietów odbywa się podczas budowania obrazów.

## 4. Interfejsy i routing

| Firewall | Interfejs logiczny | IP |
|---|---|---|
|FW-EDGE|wan0|192.0.2.10/24|
|FW-EDGE|lan0.10|10.10.10.1/24|
|FW-INTERNAL|lan0.10|10.10.10.254/24|
|FW-INTERNAL|lan0.20|10.10.20.1/24|
|FW-INTERNAL|lan0.30|10.10.30.1/24|
|FW-INTERNAL|lan0.40|10.10.40.1/24|
|FW-INTERNAL|lan0.50|10.10.50.1/24|
|FW-INTERNAL|lan0.60|10.10.60.1/24|
|FW-BRANCH|wan0 / lan0.110|192.0.2.20/24 / 10.20.10.1/24|
|FW-CLOUD|wan0 / lan0.210|192.0.2.30/24 / 10.30.10.1/24|

Trasy połączone bezpośrednio powstają automatycznie. Wymagane dodatkowe trasy:

| Urządzenie | Cel | Next hop |
|---|---|---|
|FW-EDGE|10.10.20.0/24, 10.10.30.0/24, 10.10.40.0/24, 10.10.50.0/24, 10.10.60.0/24|10.10.10.254|
|FW-INTERNAL|default|10.10.10.1|
|DNS-01, PROXY-01|10.10.0.0/16|10.10.10.254 (bardziej szczegółowa trasa connected /24 pozostaje nadrzędna)|
|FW-BRANCH, FW-CLOUD|10.10.10.0/24 oraz 10.10.50.0/24|odpowiedni wg-s2s|

Trasy nie są zezwoleniami. FW-EDGE ma blokować przekazywanie ruchu między peerami. Na żółtym wyłączamy ICMP redirects. Na FW-EDGE i FW-INTERNAL wyłączamy wysyłanie i akceptowanie ICMP redirects. Port trunk FW-INTERNAL przenosi VLAN 10, 20, 30, 40, 50, 60; FW-EDGE przenosi wyłącznie VLAN 10 na porcie LAN. Dla logów FW-EDGE do SIEM należy wymusić źródło 10.10.10.1; dla FW-INTERNAL źródło 10.10.60.1. Na wszystkich routerach ip_forward=1; na hostach i sensorach ip_forward=0. Bez NAT między strefami i tunelami. DNAT wyłącznie dla publicznego HTTPS do PROXY-01; odpowiedzi wracają przez FW-EDGE. Zarządzanie zdalnymi firewallami przez adresy LAN w tunelu, nie przez WAN. Wyjątek administracyjny dotyczy wyłącznie JUMP-01 → adres LAN zdalnego firewalla TCP/22; nie daje dostępu do hostów zdalnych ani nie zmienia macierzy biznesowej. Każdy firewall stosuje INPUT i FORWARD default drop, established/related accept, invalid drop i kontrolę źródeł na interfejsach.

## 5. Hosty i kontrakty usług
Plik [addressing.csv](addressing.csv) jest rejestrem adresów. Nazwy kontenerów odpowiadają nazwom hostów zapisanym małymi literami. Wszystkie hosty mają statyczne IP. Nie uruchamiamy dodatkowych sieci Docker zapewniających obejście firewalli.

| Usługa | Kontrakt |
|---|---|
|PROXY-01|Nginx HTTPS 443; publiczny /public, firmowy /app dostępny wyłącznie z autoryzowanych źródeł VPN i po uwierzytelnieniu; backend WEB-01:443|
|WEB-01|HTTPS 443; /health zwraca 200; /app przekazuje do APP-01:8443; publiczna ścieżka nie daje dostępu do danych krytycznych|
|APP-01|HTTPS 8443; /health; /app wykonuje odczyt przykładowego rekordu z DB-01|
|DB-01|PostgreSQL TCP 5432, baza bekom, konto app_reader tylko SELECT; dane syntetyczne|
|SHARED-01|SMB TCP 445, konto testowe, bez anonimowego dostępu|
|DNS-01|Unbound UDP/TCP 53, lokalna domena bekom.test, logowanie zapytań|
|DNS-02|Unbound UDP/TCP 53, forward do DNS-01|
|JUMP-01|SSH TCP 22, klucze, brak logowania root, dostęp z ADMIN-01|
|SIEM-01|rsyslog TLS TCP 6514; Wazuh odbiera plik logów; panel HTTPS 443 wyłącznie przez JUMP-01|
|HIDS-01|Wazuh Manager TCP 1514/1515; projekt|
|NIDS-01|Suricata, dwa interfejsy monitorujące bez IP, interfejs SOC; projekt|
|SCAN-01|Greenbone, skany tylko niebieskiego i zielonego; projekt|

Certyfikaty laboratoryjne: wspólne CA generowane lokalnie, dystrybucja publicznego CA do klientów. Nie commitować kluczy prywatnych, haseł ani plików .env. W PoC dopuszczalne uproszczone usługi testowe, jeśli zachowują porty i pozwalają wykazać rzeczywiste przepływy; odstępstwa dokumentować. VAULT-01, PC-02 i systemy SOC poza SIEM mogą być atrapami do testów osiągalności, nie należy przedstawiać ich jako wdrożonych usług bezpieczeństwa.

## 6. Macierz nadrzędna
Wiersz oznacza inicjatora nowego połączenia. T = dozwolone tylko wskazane usługi; N = zakaz bezpośredni; O = wyjątek aplikacyjny. Odpowiedzi stanowe nie stanowią nowego połączenia.

|Źródło / cel|Zdalny|Chmura|Biuro 2|Żółty|Niebieski|Zielony|Czerwony|
|---|---|---|---|---|---|---|---|
|Zdalny|—|N|N|T|N|N|N|
|Chmura|N|—|N|T|N|N|N|
|Biuro 2|N|N|—|T|N|N|N|
|Żółty|T|T|T|—|T|N|N|
|Niebieski|N|N|N|T|—|T|N|
|Zielony|N|N|N|N|T|—|O|
|Czerwony|N|N|N|N|N|N|—|

Rozstrzygnięcie wszystkich sześciu pól ?: zdalny↔niebieski i zdalny↔zielony zakazane, dostęp przez proxy; zielony→czerwony tylko APP-01→DB-01:5432, czerwony→zielony zakaz nowych połączeń. Dla par TAK z instrukcji przewidujemy selektywny ruch dwustronny, a nie pełne otwarcie. Szczegóły w [flows.csv](flows.csv). MGMT i SOC są dodatkowymi strefami, nie pośrednikami ruchu biznesowego. Telemetria jest inicjowana do SOC, administracja z JUMP-01. Hostowe firewalle egzekwują reguły wewnątrz tego samego VLAN (np. dostęp do panelu SIEM). Wszystko poza allowlistą jest blokowane.

## 7. VPN
WireGuard hub-and-spoke, bez komunikacji spoke-to-spoke.

| Interfejs EDGE | IP EDGE | IP peer | UDP | Peer WAN |
|---|---|---|---|---|
|wg-branch|10.255.1.1/30|10.255.1.2/30|51820|192.0.2.20|
|wg-cloud|10.255.2.1/30|10.255.2.2/30|51821|192.0.2.30|
|wg-remote|10.40.10.1/24|10.40.10.10/32|51822|192.0.2.40|

EDGE AllowedIPs: odpowiednio adres tunelowy peer /32 i jego LAN /24; remote tylko 10.40.10.10/32. Na peerach site-to-site: adres tunelowy EDGE /32, żółty /24 oraz MGMT /24 (wyłącznie odpowiedzi administracyjne i jawne reguły). Remote: adres EDGE i PROXY-01 /32. Dla dwustronnego testu żółty→remote klient udostępnia dedykowany HTTPS 8443 wyłącznie PROXY-01; w produkcji taki kanał wymaga uzasadnienia, np. zarządzana usługa synchronizacji. Analogiczny endpoint na BRANCH-01 i CLOUD-01. Klucze osobne dla każdego peer, usuwanie peer przy odebraniu dostępu, bez współdzielonych kluczy. Test: handshake, ruch aplikacyjny, PCAP WAN pokazujący UDP zamiast wewnętrznego HTTP, blokada spoke-to-spoke.

## 8. Usługi bezpieczeństwa i wymagania projektowe

| Wymaganie | Realizacja docelowa | Właściciel |
|---|---|---|
|A.SEC.1|Dwa tunele site-to-site|B|
|A.SEC.2|Remote Access VPN, indywidualne klucze i autoryzacja aplikacji|B|
|A.SEC.3–3.1|Suricata, kopia VLAN 10 i 20 przez SPAN/tc mirred, EVE JSON do kolektora|C|
|A.SEC.4–4.2|Agenci na wszystkich hostach zielonych, HIDS-01, eksport alertów do SIEM|C|
|A.SEC.5|SCAN-01, zatwierdzone okno skanowania VLAN 20/30|C|
|A.SEC.6|Logi systemowe niebieskiego do SIEM|C|
|A.SEC.7|Logi lokalnych firewalli do SIEM (PoC)|C + A|
|A.SEC.8–8.1|DNS-01 w żółtym, DNS-02 w niebieskim, zielony korzysta z DNS-02|D|
|A.SEC.9|Logi DNS-01 do SIEM|C + D|
|A.SEC.10|Dedykowany kolektor i SIEM, wyszukiwanie i korelacja|C|
|A.SEC.11|MGMT, JUMP-01, brak zarządzania z WAN i zielonego|B + A|

Każdy właściciel dostarcza diagram konfiguracji, porty, wymagania hardeningu, rolę prewencja/detekcja/reakcja, model operacyjny (kto, kiedy, jak reaguje) oraz uzasadnienia decyzji. NIDS nie routuje i nie ma IP na portach monitorujących; szyfrowany ruch ogranicza widoczność treści. HIDS-01 i SIEM-01 są logicznie osobnymi serwerami. Skaner nie ma dostępu do czerwonego. Logi i alerty nie mogą być używane jako kanał administracyjny.

## 9. Kontrakt logowania
Firewall używa prefiksów `BEKOM FW-EDGE DROP `, `BEKOM FW-INTERNAL DROP ` oraz analogicznych ALLOW. Log zawiera timestamp, identyfikator firewalla, IN, OUT, SRC, DST, PROTO, SPT, DPT (jeżeli dotyczy). Reguły logujące mają ograniczenie częstotliwości; liczniki pakietów pozostają niezależne. Kolektor odbiera TCP/6514 z TLS, zapisuje do /var/log/bekom/firewall.log. Wazuh dekoduje zdarzenia i wykrywa >=5 blokad zielony→czerwony z jednego SRC w 60 s. Testy pozytywne i negatywne mają widoczne dowody. Osoba C może testować parser na syntetycznych komunikatach, ale końcowy dowód musi pochodzić z rzeczywistego firewalla.

Uwaga implementacyjna: logi nftables w kontenerach mogą trafiać do jądra hosta i nie być dostępne przez zwykły syslog kontenera. A i C uzgadniają NFLOG + ulogd2 lub zbieranie logów jądra na hoście z zachowaniem identyfikatora firewalla. Preferowany NFLOG z odrębnymi grupami 10 (EDGE) i 20 (INTERNAL). Nie zakładać, że logger symuluje prawdziwy dowód.

## 10. Kontrakt środowiska i integracji
Linux x86_64 jako referencyjna platforma, Docker Compose v2, iproute2, nftables, WireGuard. Na macOS uruchamiać wewnątrz Linux VM. Obrazy budowane z przypiętych wersji, bez pobierania zależności podczas testów. Kontenery sieciowe otrzymują tylko potrzebne capabilities (NET_ADMIN, w razie potrzeby NET_RAW); nie stosować privileged bez uzasadnienia. Moduły jądra muszą być dostępne na hoście.

SW-CORE i veth tworzy skrypt hosta. Kontenery infrastruktury i hosty biznesowe startują z network_mode: none, skrypt dołącza veth do ich namespace, ustawia IP i trasy; następnie uruchamiane są usługi. SIEM może mieć własną izolowaną sieć wewnętrzną komponentów, ale jedyny punkt dostępu z laboratorium to SIEM-01 w SOC. Nie publikować portów panelu na hoście. Każdy moduł dostarcza Dockerfile, konfigurację, skrypt startowy, README i lokalny smoke test. Nazwy interfejsów zgodne z sekcją 4; zwykłe hosty eth0. Główny compose.yaml i skrypt łączenia sieci mają jednego właściciela (A).

Docelowe polecenia: `make build`, `make up`, `make test`, `make down`. Make up czeka na gotowość usług; make down usuwa wyłącznie zasoby projektu. Nie modyfikować globalnego firewalla hosta. Testy tylko we własnym izolowanym labie.

## 11. Podział niezależnych modułów

| Pakiet | Dostarcza | Lokalny sposób pracy |
|---|---|---|
|A network/|bridge, VLAN, FW-EDGE i FW-INTERNAL, trasy, nftables, logowanie, ARCH.2–5/7|tymczasowe hosty z adresami kontraktowymi|
|B vpn/|FW-BRANCH/CLOUD, WireGuard, remote, jump, dokumentacja A.SEC.1/2/11|tymczasowy FW-EDGE z identycznym WAN i LAN|
|C security/|SIEM, kolektor, dekodery, reguły, projekty NIDS/HIDS/skanera|syntetyczne logi i własny testowy firewall|
|D hosts/ i tests/|hosty, aplikacja, DNS, inwentarz, hardening, model zagrożeń, testy|tymczasowa sieć usług, bez oczekiwania na A|

A jest właścicielem macierzy, B/C/D zgłaszają potrzebne przepływy przez PR. D koordynuje ARCH.1/6/9/10/11, ale każdy dostarcza informacje o własnych zasobach i decyzjach. Zmiana IP, portu, nazwy lub reguły wymaga aktualizacji CSV i akceptacji zainteresowanych właścicieli.

## 12. Weryfikacja i odbiór
Każdy wiersz szczegółowej macierzy ma ID, test dozwolonej komunikacji i test zabronionego wariantu (dla reguł DROP test kontrolny z autoryzowanego źródła do tej samej działającej usługi). Dodatkowo pokryć wszystkie zakazane pary macierzy nadrzędnej, także ruch z WAN, nowe połączenia w kierunku odwrotnym i dostęp administracyjny. Brak nasłuchującej usługi nie dowodzi blokady. Testy zapisują ID, źródło, cel, port, oczekiwanie, wynik, timestamp, licznik nftables i ścieżkę dowodu. Dla usług tylko projektowanych powstaje plan testów, bez fikcyjnych wyników. PCAP i logi bez sekretów w evidence/.

Scenariusze ARCH.9 do rozwinięcia: przejęta stacja zielona próbuje dostępu do DB (blokada FW-INTERNAL); przejęty serwer DMZ próbuje dostępu do MGMT i czerwonego (blokada); skradziony klucz VPN próbuje ruchu do zielonego lub innego peer (blokada EDGE). Opisać też ryzyko przejęcia APP-01, który ma legalny dostęp do DB. D mapuje ścieżki na zweryfikowaną wersję MITRE ATT&CK i techniki.

Integracja: (1) L2 i routing, (2) hosty, (3) reguły, (4) VPN i MGMT, (5) SIEM, (6) pełna weryfikacja, (7) odtworzenie od zera. Każdy PR ma test lokalny i dokumentację. Raport PDF + edytowalny dokument, zgodnie z instrukcją. Prezentacja obejmuje test pozytywny i negatywny na żywo oraz fakultatywną usługę.

## 13. Otwarte ryzyka i decyzje
- Wydajność Wazuh i obsługa NFLOG muszą być sprawdzone pierwszego dnia; alternatywa SIEM wymaga zachowania wyszukiwania i korelacji.
- Wersje obrazów, szczegóły CA i format aplikacji ustalają właściciele w PR przed integracją.
- Dostęp do Internetu w produkcji (DNS upstream, aktualizacje) wymaga osobnej polityki egress; w izolowanym PoC nie jest wymagany, DNS obsługuje lokalne rekordy.
- Model dwustronnych przepływów TAK jest interpretacją selektywnego dostępu; potwierdzić z prowadzącym, jeżeli wymaga innej semantyki.
- Dokument jest kontraktem startowym, nie ukończonym raportem ARCH ani dowodem działania.
