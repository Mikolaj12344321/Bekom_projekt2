# Projekt HIDS/EDR – Wazuh (A.SEC.4, BEKOM-14)

**Zakres:** projekt docelowy i wdrożenie integracyjne BEKOM-28; odbiór 24/24 (regresja BEKOM-29).
**Rola bezpieczeństwa:** detekcja na poziomie hosta (FIM, zdarzenia systemowe, detekcja anomalii) oraz wsparcie reakcji.
**Powiązane dokumenty:** `docs/network/architecture.md`, `docs/addressing.csv`, `docs/flows.csv`, `docs/security/logging-soc.md`.

## 1. Cel i zakres

`HIDS-01` realizuje dedykowaną część serwerową HIDS/EDR (Wazuh Manager), logicznie oddzieloną od `SIEM-01` (zgodnie z kontraktem architektury). Monitoring obejmuje wszystkie hosty w strefie **GREEN (VLAN 30, `10.10.30.0/24`)**:

- `PC-01` (`10.10.30.10`) – stanowisko pracownika,
- `PC-02` (`10.10.30.11`) – stanowisko pracownika,
- `APP-01` (`10.10.30.20`) – backend aplikacyjny (jedyny host z uprawnieniem `F11` do `DB-01:5432`, dlatego monitorowanie jego integralności jest kluczowe).

## 2. Diagram architektury i przepływów

```mermaid
flowchart LR
    subgraph G["VLAN 30 – GREEN (10.10.30.0/24)"]
        PC1["PC-01 (10.10.30.10)<br/>Wazuh Agent"]
        PC2["PC-02 (10.10.30.11)<br/>Wazuh Agent"]
        APP["APP-01 (10.10.30.20)<br/>Wazuh Agent"]
    end

    FWI["FW-INTERNAL<br/>F17: TCP 1514, 1515"]

    subgraph S["VLAN 60 – SOC (10.10.60.0/24)"]
        HIDS["HIDS-01 (10.10.60.20)<br/>Wazuh Manager (osobny serwer)"]
        SIEM["SIEM-01 (10.10.60.10)<br/>rsyslog TLS TCP/6514"]
    end

    JUMP["JUMP-01 (10.10.50.10)"]

    PC1 -->|"F17: TCP 1514/1515"| FWI
    PC2 -->|"F17: TCP 1514/1515"| FWI
    APP -->|"F17: TCP 1514/1515"| FWI
    FWI --> HIDS
    HIDS -->|"A.SEC.4.2: alerty JSON / TLS TCP 6514 (VLAN 60)"| SIEM
    JUMP -->|"F13b: SSH TCP/22"| HIDS
```

## 3. Rejestracja agentów i porty

| Kierunek | Źródło → cel | Protokół / port | Punkt egzekucji | Cel |
|---|---|---|---|---|
| Rejestracja (`A.SEC.4.1`) | `PC-01`, `PC-02`, `APP-01` → `HIDS-01` (`10.10.60.20`) | `TCP/1515` (TLS) | `FW-INTERNAL` (`F17`) | Automatyczny lub autoryzowany enrollment agenta (klucz/token, hasło enrollmentu nie trafia do Git) |
| Telemetria i heartbeat (`A.SEC.4.1`) | `PC-01`, `PC-02`, `APP-01` → `HIDS-01` (`10.10.60.20`) | `TCP/1514` (szyfrowany protokół Wazuh) | `FW-INTERNAL` (`F17`) | Przesyłanie zdarzeń FIM, logów systemowych i raportów SCA |
| Eksport alertów (`A.SEC.4.2`) | `HIDS-01` (`10.10.60.20`) → `SIEM-01` (`10.10.60.10`) | `TCP/6514` (syslog over TLS) | Hostowy `nftables` na `SIEM-01` (ten sam VLAN 60) | Centralizacja alertów HIDS w SIEM |
| Administracja (`A.SEC.11`) | `JUMP-01` (`10.10.50.10`) → `HIDS-01` (`10.10.60.20`) | `TCP/22` (SSH) | `FW-INTERNAL` (`F13b`) + hostowy `nftables` | Zarządzanie managerem, kluczami agentów i politykami |

Zasada izolacji:
- Hosty z `BLUE`, `YELLOW`, `RED` i `WAN` nie mają dostępu do portów `1514/1515` na `HIDS-01`.
- Agenci w `GREEN` nie wysyłają zdarzeń bezpośrednio do `SIEM-01` – jedynym nadawcą alertów HIDS do `SIEM-01` jest `HIDS-01`.
- **Rejestracja agentów (wymagania bezpieczeństwa):** w PoC enrollment na `TCP/1515` korzysta z hasła rejestracyjnego (`authd.pass`) i weryfikacji certyfikatu managera przez agenta; po rejestracji każdy agent ma unikalny identyfikator i klucz w `client.keys`. Dla nowych lub wycofanych stacji obowiązuje procedura ręcznego zatwierdzania lub usuwania klucza.

## 4. Zakres monitorowania (FIM i zdarzenia)

### Integralność plików (FIM / Syscheck)
Projektowy zakres monitorowania (szczegóły rzeczywistej konfiguracji PoC w sekcji 9; w trybie rzeczywistego czasu `realtime="yes"` dla kluczowych katalogów konfiguracyjnych oraz cykliczne sprawdzanie hashy SHA-256):

- **Wszystkie hosty GREEN:** `/etc`, `/etc/ssh/sshd_config`, `/etc/passwd`, `/etc/group`, `/etc/shadow`, `/etc/sudoers`, `/usr/local/bin`, `/var/spool/cron`.
- **Dodatkowo na `APP-01`:** katalog kodu i konfiguracji aplikacji backendowej, katalog certyfikatów publicznych/konfiguracji TLS (bez kopiowania zawartości kluczy prywatnych do logów – `report_changes="no"` dla plików wrażliwych).

### Zdarzenia systemowe i audyt bezpieczeństwa
- **Uwierzytelnianie i eskalacja uprawnień:** logi `auth.log`/`journald` (nieudane logowania SSH, użycie `sudo`, zmiana uprawnień plików, dodanie użytkownika lub klucza SSH).
- **Wykonywanie poleceń i procesów (opcjonalnie `auditd`):** uruchomienie powłoki/podejrzanych narzędzi sieciowych (np. `nmap`, `nc`, `tcpdump`, `psql` na `PC-01`/`PC-02`).
- **Inwentarz i ocena konfiguracji (SCA / Syscollector):** okresowa kontrola zgodności z baseline’em hardeningu `ARCH.6` (np. wyłączone logowanie `root`, aktywny firewall lokalny, stan `ip_forward=0`).
- **Active Response:** w projekcie bazowym wyłączone automatyczne blokowanie po stronie agenta (ryzyko DoS na `APP-01` przy fałszywym alarmie); działania naprawcze uruchamia administrator po analizie alertu.

## 5. Przekazywanie alertów do SIEM (`A.SEC.4.2`)

Wazuh Manager zapisuje wygenerowane alerty w `/var/ossec/logs/alerts/alerts.json`. Lokalny agent `rsyslog` (`imfile`) lub wbudowany forwarder przekazuje wyłącznie zdarzenia od zdefiniowanego progu istotności (propozycja: poziom Wazuh `>= 5` dla alertów ogólnych i `>= 3` dla `auth`/`sudo`/`fim` na `APP-01`) przez `TCP/6514` z TLS do `SIEM-01` (`10.10.60.10`). Pozwala to zachować rozdział funkcji między wyspecjalizowanym serwerem HIDS a centralnym kolektorem/SIEM oraz ograniczyć hałas w indeksie SIEM.

## 6. Hardening `HIDS-01`

- Dedykowany system w VLAN 60, `net.ipv4.ip_forward=0`.
- Brak wystawionego panelu webowego na `HIDS-01` (przegląd alertów odbywa się w `SIEM-01` wyłącznie z `JUMP-01`, reguła `F14`).
- `client.keys`, `authd.pass` i klucze prywatne TLS przechowywane wyłącznie lokalnie z uprawnieniami `0600`/`0640` – poza repozytorium Git.
- Hostowy `nftables` z polityką domyślną `DROP`: akceptuje `TCP/1514,1515` wyłącznie z `10.10.30.10`, `10.10.30.11`, `10.10.30.20`, `TCP/22` wyłącznie z `10.10.50.10` i zezwala na połączenia wychodzące `TCP/6514` wyłącznie do `10.10.60.10`.
- Aktualizacje sygnatur/agentów realizowane poza siecią produkcyjną lub przez zatwierdzone okno zmian.

## 7. Model operacyjny (propozycja do zatwierdzenia)

| Rola | Zadanie | Reakcja / SLA (propozycja) |
|---|---|---|
| Analityk SOC | Triaging alertów FIM, `auth`, `sudo` i anomalii procesów na `SIEM-01`; korelacja z logami `FW-INTERNAL` | Alerty na `APP-01` i FIM w `/etc/ssh` – weryfikacja w < 15 min |
| Administrator hostów/Linux | Rejestracja i usuwanie kluczy agentów, sprawdzanie stanu połączenia agentów (`disconnected`), analiza rozbieżności SCA | Przegląd codzienny statusu agentów; okno zmian dla aktualizacji |
| Zespół incydentowy | Odizolowanie stacji `PC-01`/`PC-02` lub zatrzymanie `APP-01` w przypadku potwierdzonego przejęcia hosta | Natychmiastowa eskalacja dla alertów krytycznych (poziom Wazuh >= 12) |

Procedura obsługi alertu zmiany integralności pliku (FIM):
1. Potwierdzić, czy zmiana odpowiada zatwierdzonemu oknu wdrożeniowemu lub zgłoszeniu administratora.
2. Jeśli brak zgłoszenia – porównać alert z logami SSH (`JUMP-01`) oraz logami sieciowymi `FW-INTERNAL` i `NIDS-01`.
3. Dla `APP-01` (styk z `DB-01:5432`) natychmiast eskalować podejrzenie kompromitacji, tymczasowo zablokować ruch `F11` lub konto `app_reader` i zachować artefakty.

## 8. Plan testów projektowych (dowody wykonawcze w sekcji 9)

| ID testu | Typ | Opis testu | Oczekiwany wynik i dowód |
|---|---|---|---|
| `HIDS-T1` | Pozytywny (rejestracja) | Enrollment agenta z `PC-01`, `PC-02`, `APP-01` na `HIDS-01:1515` | Status `Active` na `HIDS-01`, licznik `F17` rośnie |
| `HIDS-T2` | Pozytywny (FIM) | Kontrolowana edycja pliku testowego w monitorowanym katalogu na `PC-01` | Alert FIM na `HIDS-01` oraz przesłany wpis JSON w `SIEM-01` |
| `HIDS-T3` | Pozytywny (`auth`) | 5 nieudanych prób logowania/użycia `sudo` na `APP-01` | Alert autoryzacyjny na `HIDS-01` i widoczny w `SIEM-01` |
| `HIDS-T4` | Negatywny (izolacja stref) | Próba połączenia z `WEB-01` (VLAN 20) do `HIDS-01:1514` oraz `1515` | `DROP` na `FW-INTERNAL` (widoczny w NFLOG) |
| `HIDS-T5` | Negatywny (brak bezpośredniego dostępu do SIEM) | Próba połączenia z `PC-01` do `SIEM-01:6514` | `DROP` na `FW-INTERNAL`, brak wpisu w kolektorze |
| `HIDS-T6` | Negatywny (nieautoryzowany enrollment) | Próba rejestracji hosta bez prawidłowego hasła/certyfikatu na `TCP/1515` | Odrzucenie rejestracji i wpis w logach `HIDS-01` |

## 9. Implementacja integracyjna BEKOM-28

Zachowujemy topologię, adresację i zaplanowane przepływy. HIDS-01
uruchomi osobny Wazuh Manager 4.14.11, niezależny od managera korelacji
na SIEM-01. PC-01, PC-02 i APP-01 otrzymają obrazy Debian Bookworm z
pakietem Wazuh Agent 4.14.11 oraz dotychczasowymi usługami, konfiguracją
SSH i hostowymi regułami nftables. Oryginalne obrazy Alpine pozostają
w repozytorium dla testów modułowych. Pakiety Wazuh będą pobierane z
repozytorium APT z weryfikacją podpisu i przypiętą wersją.

Przy starcie środowiska po zestawieniu sieci automatycznie wykonamy:

1. Wygenerowanie lokalnego CA enrollmentu, certyfikatu serwera i losowego
   hasła rejestracji, bez umieszczania kluczy w repozytorium.
2. Uruchomienie HIDS-01 na TCP/1514 (komunikacja agentów) oraz TCP/1515
   (rejestracja), przy polityce domyślnej DROP.
3. Rejestrację trzech agentów z weryfikacją CA serwera i hasłem;
   identyfikację agentów także po adresie źródłowym i wyłączenie
   automatycznego zastępowania istniejących kluczy. Hasło zostanie
   usunięte z agentów po rejestracji.
4. Uruchomienie FIM w czasie rzeczywistym, zbierania logów SSH, SCA
   i Syscollector. FIM nie przekazuje treści monitorowanych plików,
   jedynie metadane i skróty. Active Response pozostaje wyłączony.
5. Przekazywanie rzeczywistych alertów agentów przez mTLS do SIEM-01
   (F16, TCP/6514). Alerty FIM od poziomu 3, pozostałe od poziomu 5,
   z metadanymi oraz ograniczoną treścią zdarzenia SSH. SIEM rozpoznaje
   certyfikat HIDS-01, źródło 10.10.60.20 i identyfikator hids-alert.
   Wpisy trafią do osobnego pliku hids.log i sekcji Alerty HIDS w panelu
   F14.

### Uruchomienie i odbiór

```bash
make down
make build-hids
make up
mkdir -p evidence/bekom-28
set -o pipefail
make test-hids 2>&1 | tee evidence/bekom-28/test-results.txt
```

Test automatyczny planuje 24 sprawdzenia: aktywność wszystkich agentów,
dostępność obu portów F17 z GREEN i blokadę z BLUE, izolację kolektora,
odrzucenie błędnego hasła enrollmentu, wykrycie utworzenia i zmiany
unikatowego pliku na każdym z trzech hostów (weryfikujemy SHA-256),
wykrycie odrzuconych logowań SSH APP-01 przez bastion i obecność
wszystkich siedmiu alertów w panelu SIEM. Wyniki i selektywne alerty
testowe zapisujemy w evidence/bekom-28; brak wyniku nie jest PASS.
Healthcheck zawiera sześć kontroli dotyczących agentów i usług HIDS.

### Ograniczenia środowiska laboratoryjnego

Monitorowane są pliki i zdarzenia wewnątrz kontenerów, a nie system
gospodarza. Klucze enrollmentu i stan managera HIDS są odtwarzane przy
ponownym utworzeniu kontenerów; nie jest to trwała produkcyjna instalacja.
Eksporter ponawia bieżący wpis, ale nie ma trwałej kolejki ani gwarancji
deduplikacji. SCA i Syscollector są skonfigurowane, ale ich kompletność
nie stanowi przedmiotu powyższego testu. Nie wdrażamy auditd ani
automatycznej reakcji. Wykonanie testów w Linux/Docker jest warunkiem
odbioru; nie deklarujemy wyników bez rzeczywistych dowodów.

**Wynik końcowy:** 24 PASS, 0 FAIL w regresji BEKOM-29; [raport wykonawczy](../../evidence/bekom-29/hids-regression.txt).
