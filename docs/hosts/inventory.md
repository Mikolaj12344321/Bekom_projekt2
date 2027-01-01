# Inwentarz zasobów

## 1. Zakres i klasyfikacja

Dokument zestawia urządzenia sieciowe, hosty, usługi oraz konta techniczne i klucze wykorzystywane w infrastrukturze sieciowej biura, lokalizacji zdalnych i środowiska chmurowego. Szczegółowa tabela adresacji interfejsów znajduje się w pliku [docs/addressing.csv](../addressing.csv), a dozwolone przepływy w [docs/flows.csv](../flows.csv).

Poziomy krytyczności zasobów:

| Krytyczność | Znaczenie |
|---|---|
| Krytyczna | Kompromitacja umożliwia bezpośredni dostęp do chronionych danych lub sekretów, ominięcie segmentacji sieci albo przejęcie administracji nad infrastrukturą. |
| Wysoka | Zasób odpowiada za ciągłość kluczowych usług bezpieczeństwa (VPN, SIEM, HIDS, DNS) lub pośredniczy bezpośrednio w dostępie do danych krytycznych. |
| Średnia | Usługi strefy pośredniej (DMZ), serwery pomocnicze oraz hosty w lokalizacjach zdalnych nieprzechowujące danych krytycznych. |
| Niska | Stacje końcowe użytkowników oraz symulowana sieć zewnętrzna WAN; architektura zakłada możliwość ich przejęcia i izoluje skutki na granicach stref. |

W kolumnie `Status` oznaczono zasoby uruchamiane w środowisku laboratoryjnym (`Wdrożony`) oraz usługi objęte projektem architektonicznym, które w laboratorium są reprezentowane przez kontenery szkieletowe do testów sieciowych (`Projekt`).

## 2. Urządzenia sieciowe

Przełączniki lokalne działają jako mostki Linux Bridge bez routingu IP. Firewalle działają jako odizolowane kontenery Debian 13 (`bekom/firewall:1.0`) z filtrowaniem stanowym `nftables`.

| Zasób | Implementacja | Strefa / VLAN | Właściciel | Funkcja | Krytyczność | Status |
|---|---|---|---|---|---|---|
| `SW-WAN` | Bridge `br-wan` | `WAN` (`192.0.2.0/24`) | Administracja sieci | Izolowana symulacja sieci zewnętrznej łączącej główne biuro z lokalizacjami zdalnymi. | Niska | Wdrożony |
| `SW-DMZ` | Bridge `br-dmz` (`802.1Q`) | `YELLOW` (`VLAN 10`) | Administracja sieci | Przełączanie ruchu w strefie brzegowej pomiędzy `FW-EDGE`, `FW-INTERNAL`, `DNS-01` i `PROXY-01`. | Średnia | Wdrożony |
| `SW-CORE` | Bridge `br-core` (`802.1Q`) | `VLAN 20, 30, 40, 50, 60` | Administracja sieci | Separacja warstwy 2 dla wewnętrznych stref biura (`BLUE`, `GREEN`, `RED`, `MGMT`, `SOC`). | Wysoka | Wdrożony |
| `SW-BRANCH` | Bridge lokalny | `BRANCH` (`VLAN 110`) | IT oddziału | Sieć lokalna Drugiego Biura (`10.20.10.0/24`). | Średnia | Wdrożony |
| `SW-CLOUD` | Bridge lokalny | `CLOUD` (`VLAN 210`) | Zespół chmury | Sieć wirtualna środowiska chmurowego (`10.30.10.0/24`). | Średnia | Wdrożony |
| `FW-EDGE` | Kontener `fw-edge` | `WAN`, `YELLOW` (`10`), tunele `wg-*` | Zespół bezpieczeństwa sieci | Firewall brzegowy (`192.0.2.10`, `10.10.10.1`), koncentrator tuneli WireGuard, DNAT dla publicznego HTTPS oraz źródło logów `NFLOG` (grupa 10). | Krytyczna | Wdrożony |
| `FW-INTERNAL` | Kontener `fw-internal` | `YELLOW` (`10`), `VLAN 20–60` | Zespół bezpieczeństwa sieci | Wewnętrzny router i firewall stanowy (`10.10.10.254`, bramy `.1` dla `VLAN 20–60`) filtrujący ruch między wszystkimi strefami biura; źródło logów `NFLOG` (grupa 20). | Krytyczna | Wdrożony |
| `FW-BRANCH` | Kontener `fw-branch` | `WAN`, `BRANCH` (`110`), `wg0` | Administracja sieci | Firewall i brama WireGuard Drugiego Biura (`192.0.2.20`, `10.20.10.1`, `10.255.1.2`). | Wysoka | Wdrożony |
| `FW-CLOUD` | Kontener `fw-cloud` | `WAN`, `CLOUD` (`210`), `wg0` | Zespół chmury | Firewall i brama WireGuard środowiska chmurowego (`192.0.2.30`, `10.30.10.1`, `10.255.2.2`). | Wysoka | Wdrożony |

## 3. Hosty

Wszystkie hosty posiadają statyczne adresy IPv4. Lokalne kontenery korzystają z `network_mode: none` i są podłączane interfejsem `veth` do odpowiedniego VLAN-u. Hosty w strefie `YELLOW` mają bramę domyślną `10.10.10.1` oraz trasę `10.10.0.0/16` przez `10.10.10.254`.

| Host | Kontener | Strefa | VLAN | Adres IP | Brama | Właściciel | Funkcja | Krytyczność | Status |
|---|---|---|---|---|---|---|---|---|---|
| `DNS-01` | `dns01` | `YELLOW` | `10` | `10.10.10.10/24` | `10.10.10.1` | Infrastruktura IT | Główny lokalny serwer DNS (Unbound) dla domeny `bekom.test` z logowaniem zapytań. | Wysoka | Wdrożony |
| `PROXY-01` | `proxy01` | `YELLOW` | `10` | `10.10.10.20/24` | `10.10.10.1` | Zespół aplikacji | Brzegowe reverse proxy HTTPS (Nginx) rozdzielające ruch publiczny `/public` i wewnętrzny `/app`. | Wysoka | Wdrożony |
| `WEB-01` | `web01` | `BLUE` | `20` | `10.10.20.10/24` | `10.10.20.1` | Zespół aplikacji | Serwer WWW i warstwa prezentacji aplikacji przekazująca żądania `/app` do backendu. | Średnia | Wdrożony |
| `SHARED-01` | `shared01` | `BLUE` | `20` | `10.10.20.20/24` | `10.10.20.1` | Infrastruktura IT | Współdzielony serwer plików SMB (Samba) dla pracowników biurowych. | Średnia | Wdrożony |
| `DNS-02` | `dns02` | `BLUE` | `20` | `10.10.20.53/24` | `10.10.20.1` | Infrastruktura IT | Serwer przekazujący DNS (Unbound forwarder) dla hostów ze stref `GREEN` i `BLUE`. | Średnia | Wdrożony |
| `PC-01` | `pc01` | `GREEN` | `30` | `10.10.30.10/24` | `10.10.30.1` | Wsparcie IT | Stacja robocza pracownika biurowego (klient WWW, SMB, DNS, agent HIDS). | Niska | Wdrożony |
| `PC-02` | `pc02` | `GREEN` | `30` | `10.10.30.11/24` | `10.10.30.1` | Wsparcie IT | Druga stacja robocza pracownika biurowego. | Niska | Wdrożony |
| `APP-01` | `app01` | `GREEN` | `30` | `10.10.30.20/24` | `10.10.30.1` | Zespół aplikacji | Backend aplikacji biznesowej; jedyny host z dostępem do bazy danych w strefie `RED`. | Wysoka | Wdrożony |
| `DB-01` | `db01` | `RED` | `40` | `10.10.40.10/24` | `10.10.40.1` | Administratorzy baz danych | Serwer bazy danych PostgreSQL przechowujący chronione dane aplikacji. | Krytyczna | Wdrożony |
| `VAULT-01` | `vault01` | `RED` | `40` | `10.10.40.20/24` | `10.10.40.1` | Zespół bezpieczeństwa | Sejf sekretów i kluczy kryptograficznych (w laboratorium kontener do testów izolacji `VLAN 40`). | Krytyczna | Projekt |
| `JUMP-01` | `jump01` | `MGMT` | `50` | `10.10.50.10/24` | `10.10.50.1` | Administracja systemów | Bastion SSH pośredniczący w dostępie administracyjnym do hostów, firewalli i panelu SIEM. | Krytyczna | Wdrożony |
| `ADMIN-01` | `admin01` | `MGMT` | `50` | `10.10.50.20/24` | `10.10.50.1` | Administracja systemów | Stacja robocza administratora w strefie zarządzania. | Wysoka | Wdrożony |
| `SIEM-01` | `siem01` | `SOC` | `60` | `10.10.60.10/24` | `10.10.60.1` | Zespół SOC | Kolektor logów (`rsyslog` TLS) oraz system SIEM (Wazuh) z wyszukiwaniem i regułami korelacji. | Wysoka | Wdrożony |
| `HIDS-01` | `hids01` | `SOC` | `60` | `10.10.60.20/24` | `10.10.60.1` | Zespół SOC | Serwer centralny HIDS/EDR (Wazuh Manager) odbierający dane z agentów w strefie `GREEN`. | Wysoka | Wdrożony |
| `NIDS-01` | `nids01` | `SOC` | `60` | `10.10.60.30/24` | `10.10.60.1` | Zespół SOC | Sensor Network IDS (Suricata) analizujący kopię ruchu z `VLAN 10` i `VLAN 20`. | Średnia | Wdrożony |
| `SCAN-01` | `scan01` | `SOC` | `60` | `10.10.60.40/24` | `10.10.60.1` | Zespół SOC | Skaner podatności (Greenbone) przeznaczony do kontroli stref `BLUE` i `GREEN`. | Średnia | Projekt |
| `BRANCH-01` | `branch01` | `BRANCH` | `110` | `10.20.10.10/24` | `10.20.10.1` | IT oddziału | Host w Drugim Biurze komunikujący się z centralą przez tunel Site-to-Site VPN. | Średnia | Wdrożony |
| `CLOUD-01` | `cloud01` | `CLOUD` | `210` | `10.30.10.10/24` | `10.30.10.1` | Zespół chmury | Host w środowisku chmurowym połączony z biurem tunelem Site-to-Site VPN. | Średnia | Wdrożony |
| `REMOTE-01` | `remote01` | `WAN` / `REMOTE` | — | `192.0.2.40/24`, `wg0: 10.40.10.10/32` | `wg0` | Wsparcie IT | Stacja pracownika zdalnego łącząca się przez Remote Access VPN do `PROXY-01`. | Niska | Wdrożony |

Dodatkowy kontener `bekom-wazuh-manager` (właściciel: SOC; krytyczność wysoka) realizuje korelację firewalli na potrzeby SIEM. Nie ma adresu ani interfejsu w topologii laboratoryjnej; plik wejściowy otrzymuje przez wolumen tylko do odczytu. Jest odrębny od HIDS-01.

## 4. Usługi

| Usługa | Hosty | Strefa | Protokół i port | Właściciel | Funkcja | Krytyczność | Status |
|---|---|---|---|---|---|---|---|
| Reverse proxy HTTPS | `PROXY-01` | `YELLOW` | `TCP/443` | Zespół aplikacji | Terminacja TLS na brzegu, wystawienie `/public` oraz kontrola dostępu użytkowników VPN do `/app`. | Wysoka | Wdrożony |
| Usługa zwrotna lokalizacji zdalnych | `BRANCH-01`, `CLOUD-01`, `REMOTE-01` | `BRANCH`, `CLOUD`, `REMOTE` | `TCP/8443` | Zespół aplikacji | Zatwierdzony endpoint HTTPS odpytywany wyłącznie przez `PROXY-01` przez tunele VPN. | Średnia | Wdrożony |
| Serwer WWW | `WEB-01` | `BLUE` | `TCP/443` | Zespół aplikacji | Obsługa strony publicznej, ruchu z biura oraz przekazywanie żądań `/app` do `APP-01`. | Średnia | Wdrożony |
| Backend aplikacji | `APP-01` | `GREEN` | `TCP/8443` | Zespół aplikacji | Logika biznesowa odczytująca dane z `DB-01`; oddziela strefę `BLUE` od `RED`. | Wysoka | Wdrożony |
| Baza danych PostgreSQL | `DB-01` | `RED` | `TCP/5432` | Administratorzy baz danych | Przechowywanie danych w bazie `bekom` z dostępem ograniczonym do `APP-01`. | Krytyczna | Wdrożony |
| Serwer plików SMB | `SHARED-01` | `BLUE` | `TCP/445` | Infrastruktura IT | Udostępnianie udziałów sieciowych SMB3 dla stacji roboczych w `VLAN 30`. | Średnia | Wdrożony |
| Sejf sekretów | `VAULT-01` | `RED` | `TCP/8200` (projekt) | Zespół bezpieczeństwa | Przechowywanie i rotacja sekretów w odizolowanej strefie `RED`. | Krytyczna | Projekt |
| Site-to-Site VPN (WireGuard) | `FW-EDGE`, `FW-BRANCH`, `FW-CLOUD` | `WAN` / `VPN` | `UDP/51820`, `UDP/51821` | Zespół bezpieczeństwa sieci | Szyfrowane połączenie nowego biura z Drugim Biurem (`10.255.1.0/30`) i Chmurą (`10.255.2.0/30`) w układzie hub-and-spoke. | Wysoka | Wdrożony |
| Remote Access VPN (WireGuard) | `FW-EDGE`, `REMOTE-01` | `WAN` / `VPN` | `UDP/51822` | Zespół bezpieczeństwa sieci | Szyfrowany dostęp zdalny pracowników (`10.40.10.0/24`) z trasami ograniczonymi do `PROXY-01`. | Wysoka | Wdrożony |
| Główny serwer DNS (Unbound) | `DNS-01` | `YELLOW` | `UDP/53`, `TCP/53` | Infrastruktura IT | Utrzymanie lokalnej strefy `bekom.test` oraz eksport logów zapytań DNS do SIEM. | Wysoka | Wdrożony |
| Przekazujący serwer DNS (Unbound) | `DNS-02` | `BLUE` | `UDP/53`, `TCP/53` | Infrastruktura IT | Obsługa zapytań DNS z `VLAN 30` i `VLAN 20` z przekazywaniem do `DNS-01`. | Średnia | Wdrożony |
| Bastion administracyjny SSH | `JUMP-01` | `MGMT` | `TCP/22` | Administracja systemów | Centralny punkt dostępu SSH do serwerów i firewalli oraz jedyne źródło dostępu do panelu SIEM. | Krytyczna | Wdrożony |
| Kolektor logów i SIEM | `SIEM-01` | `SOC` | `TCP/6514`, `TCP/443` | Zespół SOC | Odbiór logów przez `rsyslog` TLS, agregacja, wyszukiwanie i korelacja zdarzeń w Wazuh. | Wysoka | Wdrożony |
| Network IDS (Suricata) | `NIDS-01` | `SOC` | Pasywny L2, eksport `TCP/6514` | Zespół SOC | Analiza kopii ruchu ze stref `YELLOW` i `BLUE` (SPAN / `tc mirred`) i wysyłka alertów `EVE JSON` do `SIEM-01`. | Średnia | Wdrożony |
| Host IDS / EDR (Wazuh) | `HIDS-01` oraz agenci w `GREEN` | `SOC`, `GREEN` | `TCP/1514`, `TCP/1515`, eksport `TCP/6514` | Zespół SOC | Monitorowanie stacji `PC-01`, `PC-02` i serwera `APP-01` z przesyłaniem alertów do `SIEM-01`. | Wysoka | Wdrożony |
| Skaner podatności (Greenbone) | `SCAN-01` | `SOC` | `TCP/UDP` (okno skanowania) | Zespół SOC | Okresowe skanowanie podatności hostów w strefach `BLUE` i `GREEN`. | Średnia | Projekt |

## 5. Konta techniczne i materiał kryptograficzny

Hasła, klucze prywatne oraz pliki `.env` są wykluczone z repozytorium Git ([.gitignore](../../.gitignore)) i generowane lokalnie podczas inicjalizacji środowiska.

| Konto lub materiał | Miejsce użycia | Właściciel | Uprawnienia i przeznaczenie | Krytyczność |
|---|---|---|---|---|
| `admin` + klucze `Ed25519` | `ADMIN-01`, `JUMP-01`, firewalle i zarządzane hosty lokalne | Administracja systemów | Jedyne konto dopuszczone do zdalnego logowania SSH (wyłączone hasła oraz zdalne logowanie `root`). | Krytyczna |
| `app_reader` | `DB-01` (baza `bekom`, połączenia z `APP-01`) | Administratorzy baz danych | Konto PostgreSQL ograniczone wyłącznie do instrukcji `SELECT` na tabelach aplikacji, powiązane w `pg_hba.conf` z adresem `10.10.30.20/32`. | Wysoka |
| `postgres` | `DB-01` (lokalnie) | Administratorzy baz danych | Konto administracyjne silnika bazy danych dostępne wyłącznie przez lokalny socket UNIX (zablokowane po sieci). | Krytyczna |
| `smb_user` | `SHARED-01` (połączenia z `PC-01`, `PC-02`) | Infrastruktura IT | Konto dostępowe do udziału SMB przy wyłączonym dostępie anonimowym i gościa. | Średnia |
| `vpn_app_user` | `PROXY-01` (ścieżka `/app`) | Zespół aplikacji | Konto uwierzytelniania użytkowników łączących się przez VPN do wewnętrznej części aplikacji. | Średnia |
| `siem_analyst` | `SIEM-01` (panel HTTPS `:443`) | Zespół SOC | Rola docelowa; w PoC dostęp do panelu odczytu przez JUMP z certyfikatem klienta admin01.bekom.test (bez oddzielnego RBAC). | Wysoka |
| `svc_scanner` (projekt) | Hosty w `VLAN 20` i `VLAN 30` (projekt) | Zespół SOC | Rezerwowane na ewentualny przyszły, osobno zatwierdzony skan uwierzytelniony; konto tylko do odczytu wykorzystywane przez `SCAN-01` w oknie skanowania; nie występuje w strefach `RED` i `MGMT`. | Wysoka |
| Konta systemowe demonów (`nginx`, `unbound`, `app_svc`, `smbd`, `ulogd`, `rsyslog`, `wazuh`, `suricata`, `gvm`) | Kontenery usługowe | Właściciele poszczególnych usług | Lokalne konta nieuprzywilejowane bez powłoki (`/sbin/nologin`) uruchamiające procesy sieciowe zamiast `root`. | Średnia |
| Klucze WireGuard (`Curve25519`) | `FW-EDGE`, `FW-BRANCH`, `FW-CLOUD`, `REMOTE-01` | Zespół bezpieczeństwa sieci | Osobna para kluczy dla każdego peera VPN; brak kluczy współdzielonych, możliwość odwołania pojedynczego peera na `FW-EDGE`. | Krytyczna |
| Lokalne CA i certyfikaty TLS | `PROXY-01`, `WEB-01`, `APP-01`, `SIEM-01`, endpointy `:8443` oraz klienci | Zespół bezpieczeństwa | Odrębne lokalne CA usług biznesowych i SIEM podpisujące certyfikaty HTTPS i kolektora logów `TCP/6514`; klucz prywatny CA pozostaje poza kontenerami roboczymi. | Krytyczna |
| Klucze agentów HIDS | `HIDS-01`, `PC-01`, `PC-02`, `APP-01` | Zespół SOC | Indywidualne klucze uwierzytelniające agentów Wazuh raportujących ze strefy `GREEN`. | Wysoka |
