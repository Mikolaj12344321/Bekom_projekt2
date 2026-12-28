# Model zagrożeń i ścieżki ataku

## 1. Założenia i zakres analizy

Model zagrożeń ocenia odporność architektury sieciowej nowego biura, lokalizacji zdalnych oraz połączeń VPN na wieloetapowe ataki wymierzone w zasoby o najwyższej krytyczności. Analiza jest zgodna z planem adresacji [docs/addressing.csv](addressing.csv), macierzą przepływów [docs/flows.csv](flows.csv), konfiguracją firewalli [docs/network/firewall.md](network/firewall.md) oraz specyfikacją zabezpieczeń hostów [docs/hosts/hardening.md](hosts/hardening.md).

Wszystkie opisane ścieżki ataku zmapowano na matrycę **MITRE ATT&CK Enterprise v20** (wydanie z października 2026 r.).

### 1.1. Chronione zasoby krytyczne

- `DB-01` (`10.10.40.10`, `VLAN 40 RED`) – baza danych PostgreSQL `bekom` przechowująca chronione rekordy biznesowe (poufność i integralność danych).
- `VAULT-01` (`10.10.40.20`, `VLAN 40 RED`) – sejf sekretów i materiału kryptograficznego w strefie o najwyższych wymaganiach izolacji.
- `JUMP-01` (`10.10.50.10`) oraz `ADMIN-01` (`10.10.50.20`, `VLAN 50 MGMT`) – płaszczyzna administracyjna dająca dostęp SSH do serwerów, firewalli oraz panelu `SIEM-01`.
- `FW-EDGE` i `FW-INTERNAL` – punkty egzekucji polityki sieciowej i koncentrator tuneli WireGuard, których przejęcie oznaczałoby zniesienie separacji między strefami.

### 1.2. Zakładane punkty wejścia atakującego

- Niezaufana sieć zewnętrzna `WAN` (`192.0.2.0/24`), z której osiągalne są wyłącznie porty WireGuard (`UDP/51820–51822`) na `FW-EDGE` oraz publiczna usługa HTTPS (`192.0.2.10:443` przekierowana przez DNAT do `PROXY-01`).
- Stacje robocze pracowników w strefie `GREEN` (`PC-01`, `PC-02` w `VLAN 30`), narażone na uruchomienie złośliwego oprogramowania np. z załącznika lub nośnika zewnętrznego.
- Urządzenia poza fizycznym obwodem głównego biura (`REMOTE-01`, a także sieci `BRANCH` i `CLOUD`), na których może dojść do kradzieży kluczy VPN lub poświadczeń użytkownika.

---

## 2. Ścieżki ataku

### 2.1. Ścieżka 1: Przejęta stacja robocza w strefie GREEN próbuje dostępu do bazy danych DB-01

- **Punkt wejścia:** stacja pracownika `PC-01` (`10.10.30.10`, `VLAN 30 GREEN`).
- **Cel atakującego:** odczyt lub zniszczenie danych na serwerze `DB-01` (`10.10.40.10:5432`, `VLAN 40 RED`), bezpośrednio lub z wykorzystaniem sąsiedniego serwera `APP-01` (`10.10.30.20:8443`).
- **Wynik końcowy:** atak zatrzymany na granicach `APP-01` (lokalny `nftables`) oraz `FW-INTERNAL` i wykryty w `SIEM-01`.

#### Przebieg i mapowanie na MITRE ATT&CK Enterprise v20

| Etap | Działanie atakującego | Taktyka MITRE ATT&CK | Technika MITRE ATT&CK (v20) |
|---|---|---|---|
| 1 | Pracownik otwiera spreparowany plik na `PC-01`, uruchamiając złośliwy skrypt w powłoce użytkownika. | Initial Access (`TA0001`), Execution (`TA0002`) | `T1566.001` Spearphishing Attachment, `T1059.004` Command and Scripting Interpreter: Unix Shell |
| 2 | Skrypt odpytuje `DNS-02` (`10.10.20.53`) o nazwy w domenie `bekom.test` oraz skanuje porty w `VLAN 30` i `VLAN 40`. | Discovery (`TA0007`) | `T1046` Network Service Discovery |
| 3 | Atakujący próbuje połączyć się wewnątrz `VLAN 30` z `APP-01:8443`, aby wykorzystać backend jako pośrednika do bazy. | Lateral Movement (`TA0008`) | `T1210` Exploitation of Remote Services |
| 4 | Po niepowodzeniu skrypt inicjuje serię bezpośrednich połączeń z `PC-01` do `DB-01:5432`, `VAULT-01:22` oraz `JUMP-01:22`. | Lateral Movement (`TA0008`), Collection (`TA0009`) | `T1021.004` Remote Services: SSH, `T1213.006` Data from Information Repositories: Databases |

#### Mechanizmy obronne architektury

- **Prewencja:**
  - `FW-INTERNAL` w łańcuchu `forward` dla interfejsu `lan0.30` dopuszcza ze stacji `@office_clients` wyłącznie ruch do `WEB-01:443` (`F07`), `SHARED-01:445` (`F08`), `DNS-02:53` (`F09`) i `HIDS-01:1514/1515` (`F17`); wszystkie pakiety do `VLAN 40` (`RED`), `VLAN 50` (`MGMT`) oraz `WAN` trafiają do `drop_log` (`F99`).
  - Lokalny filtr `nftables` na `APP-01` odrzuca połączenia na `TCP/8443` przychodzące z `10.10.30.0/24` (akceptuje wyłącznie `WEB-01` `10.10.20.10`), zamykając ruch boczny w obrębie tego samego `VLAN 30`.
  - Dodatkową barierą na `DB-01` jest `pg_hba.conf`, który odrzuca wszelkie połączenia spoza `10.10.30.20/32`.
- **Detekcja:**
  - Agent HIDS/EDR (Wazuh) na `PC-01` rejestruje uruchomienie nietypowego skryptu skanującego i raportuje zdarzenie przez `HIDS-01` do `SIEM-01`.
  - Każdy odrzucony pakiet `PC-01` → `10.10.40.0/24` zwiększa licznik w `drop_log` na `FW-INTERNAL` i generuje komunikat `BEKOM FW-INTERNAL DROP` w grupie `NFLOG 20`, przesyłany po TLS (`TCP/6514`) do `SIEM-01`.
  - Reguła korelacyjna w `SIEM-01` wykrywa co najmniej 5 zablokowanych prób połączeń ze strefy `GREEN` do `RED` z jednego adresu IP w ciągu 60 sekund i podnosi alarm wysokiego priorytetu.
- **Reakcja:**
  - Operator SOC weryfikuje alert w panelu `SIEM-01` (przez `JUMP-01`) i przekazuje incydent administratorowi infrastruktury.
  - Administrator odłącza interfejs `v-pc01` od przełącznika `br-core`, zabezpiecza artefakty z kontenera do analizy i odtwarza stację z czystego obrazu bazowego.

---

### 2.2. Ścieżka 2: Przejęty serwer WEB-01 w strefie BLUE próbuje dostępu do stref MGMT i RED

- **Punkt wejścia:** publiczny interfejs `FW-EDGE` (`192.0.2.10:443`) z przekierowaniem DNAT (`F02`) do `PROXY-01` (`10.10.10.20:443`) i dalej do `WEB-01` (`10.10.20.10:443`, `VLAN 20 BLUE`).
- **Cel atakującego:** przejęcie płaszczyzny zarządzania (`JUMP-01` lub `FW-INTERNAL` po SSH) albo bezpośrednie dostanie się do `DB-01` i `VAULT-01` w strefie `RED`.
- **Wynik końcowy:** atak zatrzymany w strefie `BLUE` przez `FW-INTERNAL`, lokalne filtry hostowe w `VLAN 20` oraz blokadę ruchu wychodzącego do `WAN`.

#### Przebieg i mapowanie na MITRE ATT&CK Enterprise v20

| Etap | Działanie atakującego | Taktyka MITRE ATT&CK | Technika MITRE ATT&CK (v20) |
|---|---|---|---|
| 1 | Atakujący z `WAN` wysyła złośliwe żądanie HTTPS na ścieżkę `/public`, wykorzystując błąd w aplikacji WWW na `WEB-01` i uzyskując zdalne wykonanie kodu jako użytkownik `nginx`. | Initial Access (`TA0001`), Execution (`TA0002`) | `T1190` Exploit Public-Facing Application, `T1059.004` Command and Scripting Interpreter: Unix Shell |
| 2 | Z poziomu `WEB-01` atakujący próbuje pobrać dodatkowe narzędzia z Internetu oraz przeskanować podsieci `10.10.20.0/24`, `10.10.40.0/24` i `10.10.50.0/24`. | Command and Control (`TA0011`), Discovery (`TA0007`) | `T1046` Network Service Discovery |
| 3 | Atakujący próbuje zalogować się po SSH (`TCP/22`) z `WEB-01` na bramę `10.10.20.1` (`FW-INTERNAL`) i bastion `JUMP-01` (`10.10.50.10`) oraz nawiązać połączenie z `DB-01:5432`, `VAULT-01` i sąsiednim `SHARED-01:445`. | Lateral Movement (`TA0008`) | `T1021.004` Remote Services: SSH, `T1210` Exploitation of Remote Services |

#### Mechanizmy obronne architektury

- **Prewencja:**
  - Na `PROXY-01` ruch z `WAN` jest ograniczony do ścieżki `/public` (ścieżka `/app` jest zablokowana dla źródeł spoza VPN), a proces na `WEB-01` działa na nieuprzywilejowanym koncie `nginx` i nie posiada żadnych poświadczeń do `DB-01` ani kluczy SSH.
  - `FW-INTERNAL` na interfejsie `lan0.20` zezwala dla `WEB-01` wyłącznie na połączenia do `APP-01:8443` (`F06`) oraz `SIEM-01:6514` (`F16`); próby połączeń do strefy `RED` (`10.10.40.0/24`), strefy `MGMT` (`10.10.50.0/24`) oraz do `WAN` są odrzucane.
  - Sam `FW-INTERNAL` w łańcuchu `input` przyjmuje połączenia SSH wyłącznie na interfejsie `lan0.50` z adresu `JUMP-01` (`10.10.50.10`), więc interfejs bramy `10.10.20.1:22` jest całkowicie zamknięty od strony DMZ.
  - Wewnątrz `VLAN 20` lokalny filtr `nftables` na `SHARED-01` odrzuca próby połączeń SMB (`TCP/445`) z `WEB-01`.
- **Detekcja:**
  - Sensor `NIDS-01` (Suricata) monitorujący kopię ruchu z `VLAN 10` i `VLAN 20` wykrywa podejrzane żądanie HTTP oraz próby skanowania sieci z `WEB-01`, wysyłając alerty `EVE JSON` do `SIEM-01`.
  - Odrzucone próby połączeń z `10.10.20.10` do `VLAN 40`, `VLAN 50` oraz na `INPUT` `FW-INTERNAL` są rejestrowane przez `NFLOG` (grupa 20) i przekazywane do `SIEM-01`, razem z logami systemowymi samego `WEB-01`.
- **Reakcja:**
  - Zablokowanie źródłowego adresu IP atakującego w łańcuchu `prerouting`/`forward` na `FW-EDGE`, odcięcie portu `v-web01` na `br-core`, przegląd logów dostępowych w `SIEM-01` oraz wdrożenie poprawionego obrazu kontenera `web01`.

---

### 2.3. Ścieżka 3: Skradziony klucz WireGuard VPN próbuje ruchu do strefy GREEN lub innego peera VPN

- **Punkt wejścia:** skradziona konfiguracja klienta Remote Access VPN ze stacji `REMOTE-01` (`192.0.2.40`, adres tunelowy `10.40.10.10/32`) łącząca się do `FW-EDGE` (`192.0.2.10:51822/UDP`).
- **Cel atakującego:** bezpośrednie uderzenie z tunelu VPN w serwery wewnętrzne (`APP-01`, `DB-01`, `SHARED-01`), przeskok do Drugiego Biura (`BRANCH-01` `10.20.10.10`) lub Chmury (`CLOUD-01` `10.30.10.10`), albo nieautoryzowane wejście do aplikacji `/app`.
- **Wynik końcowy:** atak zatrzymany na `FW-EDGE` (izolacja hub-and-spoke i anti-spoofing) oraz na warstwie uwierzytelniania `PROXY-01`.

#### Przebieg i mapowanie na MITRE ATT&CK Enterprise v20

| Etap | Działanie atakującego | Taktyka MITRE ATT&CK | Technika MITRE ATT&CK (v20) |
|---|---|---|---|
| 1 | Atakujący wykrada plik konfiguracyjny WireGuard z kluczem prywatnym peera `10.40.10.10` z dysku komputera pracownika zdalnego. | Credential Access (`TA0006`) | `T1552.001` Unsecured Credentials: Credentials In Files |
| 2 | Na własnej maszynie w `WAN` atakujący zestawia tunel WireGuard do `FW-EDGE` (`UDP/51822`) i modyfikuje lokalne `AllowedIPs` na `10.0.0.0/8`. | Initial Access (`TA0001`) | `T1133` External Remote Services |
| 3 | Przez zestawiony tunel skanuje podsieci biura (`10.10.20.0/24`–`10.10.60.0/24`) oraz sieci pozostałych lokalizacji (`10.20.10.0/24`, `10.30.10.0/24`) i próbuje podszyć się pod adres z `BRANCH`. | Discovery (`TA0007`), Lateral Movement (`TA0008`) | `T1046` Network Service Discovery, `T1210` Exploitation of Remote Services |
| 4 | Widząc otwarty wyłącznie `PROXY-01` (`10.10.10.20:443`), próbuje wywołać wewnętrzny zasób `https://10.10.10.20/app` bez znajomości hasła aplikacyjnego. | Initial Access (`TA0001`) | `T1078` Valid Accounts *(próba bez drugiego składnika poświadczeń)* |

#### Mechanizmy obronne architektury

- **Prewencja:**
  - Zmiana `AllowedIPs` po stronie klienta nie rozszerza uprawnień w sieci: `FW-EDGE` w łańcuchu `forward` dla `iifname "wg-remote"` zezwala wyłącznie na pakiety z `10.40.10.10` kierowane przez `oifname "dmz0"` do `10.10.10.20` na port `TCP/443` (`F03`).
  - Brak reguł przekazywania między interfejsami `wg-remote`, `wg-branch` i `wg-cloud` na `FW-EDGE` całkowicie blokuje komunikację spoke-to-spoke między pracownikiem zdalnym, Drugim Biurem i Chmurą, jak również bezpośredni ruch do `BLUE`, `GREEN`, `RED`, `MGMT` i `SOC`.
  - Łańcuch `antispoof` na `FW-EDGE` weryfikuje `iifname "wg-remote" ip saddr != 10.40.10.10 jump drop_log`, uniemożliwiając podszycie się w tunelu pod adres z `BRANCH`, `CLOUD` lub lokalnego LAN.
  - Na `PROXY-01` dostęp do ścieżki `/app` wymaga osobnego uwierzytelnienia kontem `vpn_app_user`, dzięki czemu sam klucz sieciowy WireGuard nie wystarcza do uzyskania dostępu do danych aplikacji.
- **Detekcja:**
  - Wszystkie próby wyjścia z `wg-remote` poza `PROXY-01:443` oraz próby spoofingu adresu IP są logowane na `FW-EDGE` z prefiksem `BEKOM FW-EDGE DROP` (`NFLOG` gr. 10) i przesyłane po TLS do `SIEM-01`.
  - Nieudane próby dostępu do `/app` na `PROXY-01` odkładają wpisy `401/403` powiązane z adresem tunelowym `10.40.10.10`.
- **Reakcja:**
  - Każdy klient VPN posiada indywidualną parę kluczy – administrator przez `JUMP-01` usuwa sekcję `[Peer]` dla klucza `REMOTE-01` na `FW-EDGE`, co natychmiast zrywa dostęp atakującego bez wpływu na tunele `wg-branch`, `wg-cloud` i innych pracowników.
  - Zablokowanie konta użytkownika i wydanie nowych kluczy dopiero po weryfikacji urządzenia końcowego.

---

### 2.4. Ścieżka 4 (ryzyko rezydualne): Kompromitacja backendu APP-01 posiadającego legalny dostęp do DB-01

- **Punkt wejścia:** uwierzytelniona sesja do `/app` (np. po przejęciu zarówno klucza VPN, jak i poświadczeń `vpn_app_user`, lub z przejętej stacji pracownika w `VLAN 30` łączącej się przez `WEB-01:443`).
- **Cel atakującego:** wykorzystanie błędu w logice aplikacji do przejęcia procesu na `APP-01` (`10.10.30.20`) i użycie legalnego przepływu `F11` (`APP-01` → `DB-01:5432`) do kradzieży lub zniszczenia bazy danych `bekom`.
- **Wynik końcowy:** projekt **zamyka** możliwość zniszczenia/modyfikacji bazy, ruchu do `VAULT-01` oraz bezpośredniego wyjścia do Internetu, natomiast **pozostawia ryzyko rezydualne** odczytu rekordów dostępnych przez `SELECT` dla konta `app_reader` do momentu reakcji SOC.

#### Przebieg i mapowanie na MITRE ATT&CK Enterprise v20

| Etap | Działanie atakującego | Taktyka MITRE ATT&CK | Technika MITRE ATT&CK (v20) |
|---|---|---|---|
| 1 | Atakujący wykorzystuje skradzione konto aplikacyjne do wywołania `/app` i eksploatuje błąd w kodzie backendu na `APP-01`, uzyskując wykonanie poleceń na koncie `app_svc`. | Initial Access (`TA0001`), Lateral Movement (`TA0008`), Execution (`TA0002`) | `T1078` Valid Accounts, `T1210` Exploitation of Remote Services, `T1059.004` Command and Scripting Interpreter: Unix Shell |
| 2 | Odczytuje poświadczenia konta `app_reader` używane przez proces aplikacji i łączy się z `DB-01` (`10.10.40.10:5432`) w ramach dozwolonego przepływu `F11`, pobierając tabele bazy `bekom` oraz próbując zmodyfikować dane i dostać się do `VAULT-01`. | Credential Access (`TA0006`), Collection (`TA0009`) | `T1552.001` Unsecured Credentials: Credentials In Files, `T1213.006` Data from Information Repositories: Databases |
| 3 | Ponieważ bezpośrednie połączenia z `APP-01` do `WAN` są zablokowane, atakujący próbuje wynieść odczytane rekordy w treści odpowiedzi HTTPS zwracanych przez `WEB-01`/`PROXY-01` albo zakodować je w zapytaniach DNS wysyłanych przez `DNS-02` do `DNS-01`. | Command and Control (`TA0011`), Exfiltration (`TA0010`) | `T1041` Exfiltration Over C2 Channel, `T1071.004` Application Layer Protocol: DNS |

#### Ograniczenie skutków, detekcja i reakcja

- **Prewencja i redukcja skutków:**
  - Ponieważ `FW-INTERNAL` musi przepuszczać `APP-01` → `DB-01:5432` (`F11`), granica ochrony przesuwa się na uprawnienia bazodanowe i izolację hosta: konto `app_reader` ma wyłącznie prawo `SELECT` na wybranych tabelach (próby `INSERT`, `UPDATE`, `DELETE`, `DROP` oraz wywołania funkcji administracyjnych są blokowane przez PostgreSQL, co chroni integralność i dostępność danych).
  - Konto `postgres` nie ma prawa logowania po sieci (`pg_hba.conf`), a `FW-INTERNAL` nie zezwala `APP-01` na żaden ruch do `VAULT-01` (`10.10.40.20`), `DB-01:22` ani do stref `MGMT` i `SOC` (poza portami agenta HIDS `1514/1515`).
  - Brak możliwości inicjowania połączeń z `APP-01` i `DB-01` do `WAN` blokuje bezpośredni reverse shell i prostą eksfiltrację na zewnętrzny serwer.
  - **Otwarte ryzyko rezydualne:** dopóki kompromitacja `APP-01` nie zostanie wykryta i odcięta, atakujący może odczytać dane widoczne dla konta `app_reader` i zwrócić je w odpowiedzi na własne żądania HTTPS.
- **Detekcja:**
  - Agent HIDS/EDR (Wazuh) na `APP-01` wykrywa uruchomienie interpretera powłoki przez proces `app_svc`, zmianę plików lub nietypowy dostęp do pliku z sekretem (`HIDS-01` → `SIEM-01`).
  - Próby wykonania niedozwolonych instrukcji SQL (`permission denied`) na `DB-01` oraz nietypowe serie zapytań DNS (długie etykiety subdomen przy próbie tunelowania przez `DNS-02` → `DNS-01`) są rejestrowane w logach przekazywanych do `SIEM-01`.
  - Próby połączeń z `APP-01` na inne adresy lub porty w `VLAN 40` (np. `VAULT-01` lub `DB-01:22`) są natychmiast blokowane i logowane przez `FW-INTERNAL` (`NFLOG` gr. 20).
- **Reakcja:**
  - Natychmiastowe zablokowanie reguły `F11` na `FW-INTERNAL` (lub wyłączenie lokalizacji `/app` na `PROXY-01`) w celu przerwania wycieku danych.
  - Izolacja kontenera `app01`, unieważnienie i rotacja hasła `app_reader` na `DB-01`, przegląd zapytań w logach PostgreSQL oraz `DNS-01`, usunięcie podatności w kodzie backendu i odtworzenie kontenera z czystego obrazu.

---

## 3. Zbiorcze zestawienie ścieżek i barier ochronnych

| Ścieżka ataku | Punkt wejścia i cel | Główne techniki MITRE ATT&CK (v20) | Główna bariera zatrzymująca (Prewencja) | Główne źródło wykrycia (Detekcja) | Status ryzyka |
|---|---|---|---|---|---|
| 1. Przejęta stacja biurowa → baza danych | `PC-01` (`GREEN`) → `DB-01` (`RED`) / `APP-01` | `T1566.001`, `T1059.004`, `T1046`, `T1210`, `T1021.004`, `T1213.006` | `FW-INTERNAL` (`lan0.30` → `RED` `DROP`) oraz lokalny `nftables` na `APP-01:8443` | `NFLOG` gr. 20 + reguła korelacji w `SIEM-01` (`>= 5` blokad w `60 s`) + agent HIDS na `PC-01` | Zamknięte na granicy sieci i hosta |
| 2. Przejęty serwer WWW w DMZ → `MGMT` i `RED` | `WAN` → `PROXY-01` → `WEB-01` (`BLUE`) → `JUMP-01` / `DB-01` | `T1190`, `T1059.004`, `T1046`, `T1021.004`, `T1210` | `FW-INTERNAL` (`lan0.20` → `RED`/`MGMT` `DROP`, brak SSH na `lan0.20`), konto `nginx`, filtr L2 w `VLAN 20` | `NIDS-01` (Suricata na kopii `VLAN 10/20`), `NFLOG` gr. 20 w `SIEM-01`, logi z `WEB-01` | Zamknięte w obrębie DMZ |
| 3. Skradziony klucz VPN → `GREEN` lub inny peer | `REMOTE-01` (`wg-remote`) → `GREEN` / `BRANCH` / `CLOUD` / `/app` | `T1552.001`, `T1133`, `T1046`, `T1210`, `T1078` | `FW-EDGE` (`wg-remote` tylko do `PROXY-01:443`, blokada spoke-to-spoke, `antispoof`) + autoryzacja `/app` na `PROXY-01` | `NFLOG` gr. 10 na `FW-EDGE` → `SIEM-01` oraz logi `401/403` na `PROXY-01` | Zamknięte na brzegu i proxy |
| 4. Przejęcie backendu z legalnym dostępem do bazy | `/app` → `APP-01` (`GREEN`) → `DB-01:5432` (`RED`) | `T1078`, `T1210`, `T1059.004`, `T1552.001`, `T1213.006`, `T1041`, `T1071.004` | Konto `app_reader` tylko `SELECT` (ochrona integralności), izolacja `VAULT-01`, blokada wyjścia z `APP-01`/`DB-01` do `WAN` | Agent HIDS na `APP-01`, logi błędów SQL na `DB-01`, logi zapytań `DNS-01` w `SIEM-01` | Ryzyko częściowo rezydualne (odczyt `SELECT`) |

---

## 4. Weryfikacja laboratoryjna ścieżek ataku

Zatrzymywanie powyższych ścieżek w warstwie sieciowej zostało potwierdzone w testach automatycznych modułu firewalli z dnia `15.12.2026` (`106/106 PASS`, pełne artefakty w katalogu `evidence/bekom-03/`), a kontrole warstwy aplikacyjnej i SIEM stanowią scenariusze testów integracyjnych:

| Ścieżka | Weryfikacja w warstwie sieciowej (`evidence/bekom-03/`) | Scenariusz weryfikacji aplikacyjnej i detekcyjnej po pełnej integracji |
|---|---|---|
| Ścieżka 1 (`PC-01` → `RED` / `APP-01`) | Potwierdzono odrzucanie połączeń z `PC-01` (`10.10.30.10`) do `DB-01:5432`, `VAULT-01` oraz `MGMT` na `FW-INTERNAL` wraz z rejestracją pakietów w `fw-internal-nflog.txt` i inkrementacją licznika w `fw-internal-drop-counter.txt`. | Wysłanie serii `>= 6` prób połączeń `PC-01` → `10.10.40.10:5432` w ciągu `60 s` i potwierdzenie wygenerowania alertu korelacyjnego w `SIEM-01` oraz potwierdzenie blokady `PC-01` → `APP-01:8443` przez lokalny `nftables` na `APP-01`. |
| Ścieżka 2 (`WEB-01` → `MGMT` / `RED`) | Potwierdzono działanie DNAT `WAN` → `PROXY-01:443` przy jednoczesnym blokowaniu na `FW-INTERNAL` prób połączeń z `WEB-01` (`10.10.20.10`) do `DB-01:5432`, `JUMP-01:22`, `10.10.20.1:22` oraz blokadzie wyjścia `WEB-01` → `WAN`. | Potwierdzenie odrzucenia dostępu z `WAN` do ścieżki `/app` na `PROXY-01` (`403 Forbidden`) oraz braku nasłuchu SSH dla źródeł spoza `JUMP-01`. |
| Ścieżka 3 (`wg-remote` → `GREEN` / peer) | Potwierdzono na `FW-EDGE` blokadę ruchu między interfejsami tunelowymi (brak spoke-to-spoke), działanie reguł `antispoof` oraz odrzucanie ruchu z `10.40.10.10` do wszystkich stref poza `PROXY-01:443` (`fw-edge-nflog.txt`). | Po zestawieniu tunelu WireGuard z `REMOTE-01` próba połączenia do `10.10.30.10`, `10.20.10.10` (timeout / `FW-EDGE DROP` w `SIEM-01`) oraz wywołanie `https://10.10.10.20/app` bez konta `vpn_app_user` (`401 Unauthorized`). |
| Ścieżka 4 (`APP-01` → `DB-01` / `VAULT-01`) | Potwierdzono przepuszczanie wyłącznie `APP-01` (`10.10.30.20`) → `DB-01:5432` (`F11`) przy jednoczesnym odrzucaniu na `FW-INTERNAL` ruchu z `APP-01` do `VAULT-01` (`10.10.40.20`), `DB-01:22` oraz `WAN`, a także całkowitą blokadę nowych połączeń inicjowanych z `DB-01`. | Z poziomu `APP-01` wykonanie poprawnego `SELECT` na koncie `app_reader` oraz potwierdzenie odrzucenia instrukcji `INSERT`/`DROP TABLE` przez PostgreSQL (`permission denied`) i zapisu zapytań z `APP-01` → `DNS-02` → `DNS-01` w logach `DNS-01`. |
