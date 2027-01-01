# Projekt centralnego logowania i SOC (A.SEC.6, A.SEC.7, A.SEC.9, A.SEC.10, BEKOM-16)

**Status:** wdrożony PoC po BEKOM-29: SIEM, logi firewalli, usług BLUE i DNS, HIDS i NIDS. SCAN pozostaje w zakresie projektu. Szczegóły ograniczeń: [integracja SIEM](../network/siem-integration.md).
**Rola bezpieczeństwa:** detekcja, korelacja, dowodowość incydentów i wsparcie reakcji.
**Powiązane dokumenty:** `docs/network/architecture.md`, `docs/network/firewall.md`, `docs/security/nids.md`, `docs/security/hids.md`, `docs/security/scanner.md`.

## 1. Architektura i przepływy telemetrii

Centralnym punktem agregacji logów jest **`SIEM-01` (`10.10.60.10`, VLAN 60 `SOC`)** działający z odbiornikiem **`rsyslog` (TCP/6514 TLS)** oraz osobnym, odizolowanym managerem korelacji firewalli **Wazuh** oraz lekkim panelem filtrowania logów. Nie wdrożono Wazuh Indexer ani oficjalnego Dashboard.

```mermaid
flowchart LR
    subgraph YEL["VLAN 10 – YELLOW"]
        EDGE["FW-EDGE (src: 10.10.10.1)<br/>NFLOG gr. 10 → ulogd2 → rsyslog"]
        DNS1["DNS-01 (10.10.10.10)<br/>Unbound query log"]
        PRX["PROXY-01 (10.10.10.20)<br/>poza obecnym F16a (luka do oceny)"]
    end

    subgraph BLUE["VLAN 20 – BLUE"]
        WEB["WEB-01 (10.10.20.10)"]
        SH["SHARED-01 (10.10.20.20)"]
        DNS2["DNS-02 (10.10.20.53)<br/>Unbound + syslog"]
    end

    subgraph GRN["VLAN 30 – GREEN"]
        GHOSTS["PC-01, PC-02, APP-01<br/>Wazuh Agents"]
    end

    FWI["FW-INTERNAL<br/>(src: 10.10.60.1)<br/>NFLOG gr. 20 → ulogd2 → rsyslog"]

    subgraph SOC["VLAN 60 – SOC"]
        HIDS["HIDS-01 (10.10.60.20)<br/>Wazuh Manager"]
        NIDS["NIDS-01 (10.10.60.30)<br/>Suricata EVE JSON"]
        SIEM["SIEM-01 (10.10.60.10)<br/>rsyslog mTLS :6514 + panel; Wazuh koreluje logi FW"]
    end

    JUMP["JUMP-01 (10.10.50.10)<br/>VLAN 50 – MGMT"]

    EDGE -->|"F15/F15a: mTLS 6514"| FWI
    DNS1 -->|"F16a: mTLS 6514"| FWI
    WEB -->|"F16b: mTLS 6514"| FWI
    SH -->|"F16b: mTLS 6514"| FWI
    DNS2 -->|"F16b: mTLS 6514"| FWI
    GHOSTS -->|"F17: TCP 1514/1515"| HIDS
    FWI -->|"F15b + F15a/F16a/F16b: mTLS 6514"| SIEM
    HIDS -->|"VLAN 60: mTLS 6514"| SIEM
    NIDS -->|"VLAN 60: mTLS 6514"| SIEM
    JUMP -->|"F14: HTTPS TCP 443"| SIEM
```

### Tabela wszystkich źródeł logów

| Wymaganie | Źródło | Zakres zdarzeń | Transport / port | Reguła / miejsce kontroli |
|---|---|---|---|---|
| `A.SEC.3.1` | `NIDS-01` (`10.10.60.30`) | Alerty i metadane `eve.json` (Suricata) | Syslog over mTLS `TCP/6514` | Hostowy `nftables` na `SIEM-01` (VLAN 60) |
| `A.SEC.4.2` | `HIDS-01` (`10.10.60.20`) | Alerty FIM i SSH (potwierdzone); pozostałe zdarzenia Wazuh w zakresie konfiguracji | Syslog over mTLS `TCP/6514` | Hostowy `nftables` na `SIEM-01` (VLAN 60) |
| `A.SEC.6` | `WEB-01`, `SHARED-01`, `DNS-02` (VLAN 20) | Rzeczywiste logi WWW/SMB/DNS oraz lokalne wpisy SSH, jeśli powstały; nie pełny systemowy syslog | Syslog over mTLS `TCP/6514` | `FW-INTERNAL` (`F16b`) |
| `A.SEC.7` | `FW-EDGE` (`src 10.10.10.1`), `FW-INTERNAL` (`src 10.10.60.1`) | Zdarzenia `ALLOW`/`DROP` nowych połączeń (NFLOG gr. 10 i 20) | Syslog over mTLS `TCP/6514` | `FW-EDGE` (`F15`), `FW-INTERNAL` (`F15a`, `F15b`) |
| `A.SEC.9` | `DNS-01` (`10.10.10.10`) oraz `DNS-02` (`10.10.20.53`) | Zapytania i odpowiedzi DNS Unbound (`query`, `reply`, `NXDOMAIN`, `REFUSED`) | Syslog over mTLS `TCP/6514` | `FW-INTERNAL` (`F16a` dla `DNS-01`, `F16b` dla `DNS-02`) |
| `A.SEC.10` | `SIEM-01` (`10.10.60.10`) | Odbiór, normalizacja, zapis, wyszukiwanie i korelacja | Lokalnie (plik → Wazuh) | Dostęp do panelu `HTTPS TCP/443` wyłącznie z `JUMP-01` (`F14`) |

*Świadoma luka/ryzyko do decyzji zespołu:* `PROXY-01` (`10.10.10.20`, strefa `YELLOW`) nie jest objęty wymogiem `A.SEC.6` ani obecną regułą `F16a`. W środowisku produkcyjnym zaleca się dodanie reguły `PROXY-01 → SIEM-01:6514`, aby mieć pełną widoczność żądań na ścieżkach `/public` i `/app` (w tym nieudanych prób uwierzytelnienia z VPN).

## 2. Format logów firewalli i zbieranie NFLOG (`A.SEC.7`)

Zgodnie z `docs/network/firewall.md`:
- Łańcuch przetwarzania: `nftables` → `NFLOG` (`group 10` dla `FW-EDGE`, `group 20` dla `FW-INTERNAL`) → `ulogd2` → `rsyslog` → `TCP/6514 TLS` → `SIEM-01` (`/var/log/bekom/firewall.log`) → dekoder i reguły Wazuh.
- Wymuszone adresy źródłowe: `10.10.10.1` (`FW-EDGE`) oraz `10.10.60.1` (`FW-INTERNAL`).
- Prefiksy: `BEKOM FW-EDGE ALLOW`, `BEKOM FW-EDGE DROP`, `BEKOM FW-INTERNAL ALLOW`, `BEKOM FW-INTERNAL DROP`.
- Limit logowania odrzuconych pakietów: `20/s`, `burst 40` (liczniki `nftables` zliczają również pakiety powyżej limitu).
- Oczekiwane pola w każdym komunikacie: znacznik czasu (format RFC3164 w pliku firewall.log; JSON alertów Wazuh zawiera czas z przesunięciem), identyfikator firewalla, akcja (`ALLOW`/`DROP`), `IN`, `OUT`, `SRC`, `DST`, `PROTO`, `SPT`, `DPT` (gdy dotyczy).
- *Separacja strumieni na `SIEM-01`:* `rsyslog` zapisuje logi do osobnych plików wg źródła/tagu (np. `/var/log/bekom/firewall.log`, `/var/log/bekom/hosts.log`, `/var/log/bekom/nids.log`, `/var/log/bekom/hids.log`), co ułatwia parsowanie i retencję.

## 3. Transport TLS i zarządzanie certyfikatami

- **Szyfrowanie:** wyłącznie `TCP/6514` z TLS (minimum TLS 1.2, preferowane TLS 1.3; wyłączone słabe szyfry). Połączenia otwartym tekstem (`UDP/514`, `TCP/514`) są odrzucane na poziomie firewalla i konfiguracji `rsyslog`.
- **PKI (lab i produkcja):** lokalne, dedykowane CA generowane skryptem poza repozytorium Git. `SIEM-01` otrzymuje certyfikat serwera z SAN odpowiadającym `10.10.60.10` / nazwie DNS, a nadawcy weryfikują łańcuch CA (`StreamDriverAuthMode="x509/name"` i obowiązkowy certyfikat klienta mTLS (lista dozwolonych peerów)).
- **Brak sekretów w repo:** klucze prywatne, hasła API i pliki `.env` trafiają do `.gitignore`; w repozytorium znajdują się wyłącznie skrypty generujące oraz przykładowe szablony konfiguracji (`.env.example`).
- **Rotacja (propozycja):** ważność certyfikatów liści 12 miesięcy w produkcji (automatyczne odnowienie 30 dni przed wygaśnięciem) lub regeneracja skryptem przy odtwarzaniu labu.
- **Buforowanie i odporność:** kolejka dyskowa NIDS jest testowana w scenariuszu awarii łącza; eksporter plików usług i HIDS ponawia bieżący wpis, bez trwałej kolejki i pełnej deduplikacji. Trwałość i retencja całej telemetrii pozostają wymaganiami docelowymi. Synchronizacja czasu (NTP/host clock UTC) jest warunkiem poprawnej korelacji czasowej.

## 4. Retencja i ochrona integralności logów (propozycja do zatwierdzenia)

| Rodzaj danych | Magazyn gorący (wyszukiwanie w SIEM) | Archiwum / retencja łączna | Uwagi |
|---|---|---|---|
| Logi firewalli (`A.SEC.7`) | 30 dni (PoC: bieżący cykl labu + limit wolumenu) | 180–365 dni | Ograniczenie objętości dzięki rate-limit NFLOG |
| Logi DNS (`A.SEC.9`) | 30 dni | 180 dni | Istotne przy retrospekcji IOC/domen |
| Logi systemowe `BLUE` (`A.SEC.6`) | 30 dni | 180 dni | W tym rotacja `logrotate` lokalnie na hoście (7 dni) |
| Alerty `NIDS-01` i `HIDS-01` | 90 dni | 365 dni | Mniejsza objętość, wysoka wartość dowodowa |

*Integralność i separacja funkcji:*
- Logi na `SIEM-01` są zapisywane w trybie dopisywania; archiwa okresowo zabezpieczane sumami kontrolnymi SHA-256 i kopią zapasową poza kontener.
- Logi i alerty nie służą jako kanał administracyjny — `SIEM-01` nie uruchamia zdalnych poleceń na firewallach ani hostach.

## 5. Korelacja i detekcja naruszeń firewalli (`BEKOM-12`)

Specyfikacja dekodera i reguły korelacyjnej (implementacja w `security/siem/`, potwierdzona testami BEKOM-26–29):

- **Parsowane pola:** `firewall_id` (`FW-EDGE` / `FW-INTERNAL`), `action` (`ALLOW` / `DROP`), `in_if`, `out_if`, `src_ip`, `dst_ip`, `proto`, `src_port`, `dst_port`.
- **Warunek reguły korelacyjnej (`GREEN → RED`):**
  - Zdarzenie bazowe: `firewall_id == "FW-INTERNAL"`, `action == "DROP"`, `in_if == "lan0.30"` (lub `src_ip` w `10.10.30.0/24`), `out_if == "lan0.40"` (lub `dst_ip` w `10.10.40.0/24`).
  - Próg: **`>= 5` zdarzeń z tego samego `src_ip` w oknie `60 sekund`** (`frequency="5"`, `timeframe="60"`, `same_srcip`).
  - Wynik: alert wysokiego priorytetu wskazujący wielokrotną próbę naruszenia macierzy komunikacji ze strefy `GREEN` do `RED` (np. próba dostępu `PC-01` do `DB-01:5432` lub `VAULT-01`).
  - Warunek braku alertu: `< 5` blokad w `60 s`, albo `5` blokad rozłożonych powyżej `60 s`, albo ruch w innym kierunku.

*Dodatkowe propozycje korelacji (rozszerzenie SOC):*
- Zapytania DNS do podejrzanych/nieistniejących domen z jednego źródła w krótkim czasie (na bazie `A.SEC.9`).
- Połączenie alertu `NIDS-01` z `SID 900004` i `BEKOM FW-INTERNAL DROP` w tym samym oknie 60 s.
- Brak jakichkolwiek zdarzeń typu keepalive/log z `FW-EDGE` lub `FW-INTERNAL` przez > 10 min (detekcja utraty widoczności / awarii kolektora).

## 6. Hardening `SIEM-01` (`A.SEC.10`, `A.SEC.11`)

- `net.ipv4.ip_forward=0`.
- Brak publikacji portów dashboardu na hoście Docker / w sieci WAN lub VLAN 30 (`docs/network/architecture.md`: panel `HTTPS TCP/443` osiągalny wyłącznie z `JUMP-01`, `10.10.50.10`, przez regułę `F14`).
- Hostowy `nftables` na `SIEM-01` z polityką domyślną `DROP`:
  - `TCP/443` wyłącznie z `10.10.50.10` (`JUMP-01`),
  - `TCP/22` wyłącznie z `10.10.50.10` (`JUMP-01`, klucze SSH, bez `root`),
  - `TCP/6514` wyłącznie z dozwolonej listy nadawców: `10.10.10.1` (`FW-EDGE`), `10.10.60.1` (`FW-INTERNAL`), `10.10.10.10` (`DNS-01`), `10.10.20.10` (`WEB-01`), `10.10.20.20` (`SHARED-01`), `10.10.20.53` (`DNS-02`), `10.10.60.20` (`HIDS-01`), `10.10.60.30` (`NIDS-01`).
- Manager Wazuh korelujący logi firewalli nie posiada interfejsu w topologii laboratoryjnej; z kolektorem wymienia pliki przez wolumeny. Osobny HIDS-01 pracuje w SOC.
- Docelowy RBAC (nie wdrożony w lekkim panelu mTLS): osobne konta dla analityków (tylko odczyt/triaging) i administratorów SOC; zmiana reguł korelacyjnych wymaga przeglądu i wpisu do repozytorium.

## 7. Model operacyjny SOC i reakcja (propozycja do zatwierdzenia)

| Rola | Zakres odpowiedzialności |
|---|---|
| Analityk SOC (L1) | Monitoring kolejki alertów w `SIEM-01`, korelacja logów FW/DNS/NIDS/HIDS, odsiew testów zaplanowanych (np. `SCAN-01`), eskalacja incydentów |
| Inżynier bezpieczeństwa (L2) | Aktualizacja dekoderów i reguł korelacyjnych, strojenie progów, utrzymanie certyfikatów TLS i retencji, analiza incydentów |
| Administrator infrastruktury | Reakcja sieciowa i hostowa na wniosek SOC (izolacja konta/hosta/portu, przywrócenie usługi z kopii) |

### Scenariusz reakcji na alert korelacyjny (`5× DROP GREEN → RED / 60 s`)
1. **Triaging (< 15 min):** sprawdzenie `src_ip`, `dst_ip`, `dst_port` oraz weryfikacja, czy trwa zatwierdzony test `ARCH.11` lub skan.
2. **Korelacja:** sprawdzenie na `SIEM-01` powiązanych alertów z `HIDS-01` (procesy/logowania na stacji `PC-01`/`PC-02`/`APP-01`) oraz zapytań DNS z tego hosta.
3. **Powstrzymanie:** w przypadku braku uzasadnienia — tymczasowa izolacja źródłowego hosta przez administratora, weryfikacja braku udanego dostępu do `DB-01`/`VAULT-01` (`ALLOW` w logach FW).
4. **Zamknięcie i lekcje:** zabezpieczenie eksportu logów z `SIEM-01`, raport incydentu i ewentualna aktualizacja reguł lub hardeningu (`ARCH.6`).

### Obsługa awarii logowania
W przypadku ciszy z któregokolwiek firewalla lub serwera DNS analityk sprawdza stan usługi `ulogd2`/`rsyslog`, ważność certyfikatu TLS i przestrzeń dyskową kolejki na nadawcy oraz na `SIEM-01`.

## 8. Plan testów i odniesienie do odbioru PoC

Poniższa tabela zawiera również scenariusze projektowe. Nie należy utożsamiać jej z pełnym zestawem wykonanych testów.

| ID testu | Wymaganie | Typ | Opis testu | Oczekiwany wynik i dowód |
|---|---|---|---|---|
| `SOC-T1` | `A.SEC.10` | Pozytywny | Wysłanie rzeczywistego logu przez `TCP/6514` mTLS | Rekord zapisany i wyszukiwalny w `SIEM-01` |
| `SOC-T2` | `A.SEC.10` | Negatywny | Wysłanie logu bez TLS (`plaintext`) na `6514` lub na `514` | Połączenie odrzucone |
| `SOC-T3` | `A.SEC.11` | Pozytywny / Negatywny | Dostęp do `SIEM-01:443` z `JUMP-01` vs z `PC-01` (VLAN 30) | Z `JUMP-01` OK (`F14`); z `PC-01` `DROP` na `FW-INTERNAL` |
| `SOC-T4` | `A.SEC.7` | Pozytywny | Rzeczywisty ruch `ALLOW` i `DROP` na `FW-EDGE` oraz `FW-INTERNAL` | Zdarzenia obu firewalli widoczne w `/var/log/bekom/firewall.log` i `SIEM-01` |
| `SOC-T5` | `BEKOM-12` | Pozytywny (próg) | 5 blokad `DROP` z `10.10.30.11` → `10.10.40.10:5432` w `< 60 s` | Wygenerowany alert korelacyjny wysokiego priorytetu |
| `SOC-T6` | `BEKOM-12` | Negatywny (poniżej progu) | 4 blokady `DROP` w `60 s` (oraz test 5 blokad w `> 60 s`) | Brak alertu korelacyjnego (widoczne same pojedyncze wpisy `DROP`) |
| `SOC-T7` | `A.SEC.6` | Pozytywny / Negatywny | Test wysyłki z `WEB-01:6514` vs nieautoryzowanego hosta (np. `PC-01:6514`) | `WEB-01` przyjęty (`F16b`); `PC-01` zablokowany na `FW-INTERNAL` |
| `SOC-T8` | `A.SEC.9` | Pozytywny | Zapytanie DNS do `DNS-01` przez `DNS-02` | Rekord zapytania `DNS` widoczny w `SIEM-01` (`F16a` / `F16b`) |
| `SOC-T9` | `A.SEC.10` | Negatywny (VLAN 60) | Próba wysyłki na `SIEM-01:6514` z `SCAN-01` (`10.10.60.40`, spoza listy nadawców) | Odrzucenie przez hostowy `nftables` na `SIEM-01` |

Wykonawcze dowody SIEM 32/32, panelu 15/15 oraz eksportu HIDS 24/24 i NIDS 30/30 zebrano w `evidence/bekom-29/`. Scenariusze niewystępujące w tych raportach (np. pełna retencja lub kompletny systemowy syslog) pozostają wymaganiami projektowymi.
