# Projekt skanera podatności – Greenbone / OpenVAS (A.SEC.5, BEKOM-15)

**Status:** projekt docelowy (nie podlega pełnej instalacji w bazowym PoC). Reguła `F18` na `FW-INTERNAL` pozostaje w stanie **projektowana / `DROP`** do czasu zatwierdzenia szczegółowego profilu portów.
**Rola bezpieczeństwa:** prewencja / proaktywna ocena podatności.
**Powiązane dokumenty:** `docs/network/architecture.md`, `docs/addressing.csv`, `docs/flows.csv`, `docs/security/logging-soc.md`.

## 1. Cel i zatwierdzony zakres

`SCAN-01` (`10.10.60.40`, VLAN 60 `SOC`) uruchamia cykliczne oraz ad-hoc skany podatności wyłącznie w zatwierdzonym zakresie:

- **BLUE (VLAN 20, `10.10.20.0/24`):** `WEB-01` (`10.10.20.10`), `SHARED-01` (`10.10.20.20`), `DNS-02` (`10.10.20.53`).
- **GREEN (VLAN 30, `10.10.30.0/24`):** `PC-01` (`10.10.30.10`), `PC-02` (`10.10.30.11`), `APP-01` (`10.10.30.20`).

### Jawne wykluczenia z automatycznego skanowania
- **RED (VLAN 40, `10.10.40.0/24` – `DB-01`, `VAULT-01`):** bezwzględny zakaz ruchu z `SCAN-01` (`F99 DROP`). Skanowanie bazy danych i sejfu wymagałoby osobnego procesu zmiany i dedykowanej decyzji `ARCH.10` z uwagi na ryzyko zakłócenia usług krytycznych.
- **MGMT (VLAN 50, `10.10.50.0/24`):** poza zakresem `A.SEC.5`; niedopuszczalne skanowanie `JUMP-01` i `ADMIN-01` bez odrębnej zgody.
- **YELLOW (VLAN 10) i lokalizacje zdalne (BRANCH/CLOUD/REMOTE):** poza zakresem `A.SEC.5`; wykluczone, aby skaner nie generował fałszywych alarmów ani obciążenia na brzegu.
- **Pozostałe hosty w SOC (VLAN 60):** wykluczone z reguł skanowania.

## 2. Diagram architektury

```mermaid
flowchart LR
    JUMP["JUMP-01 (10.10.50.10)"] -->|"F13b: SSH TCP/22 (tunelowanie/zarządzanie)"| SCAN["SCAN-01 (10.10.60.40)<br/>Greenbone / OpenVAS"]
    SCAN -->|"F18 (P, docelowo zatwierdzony profil)"| FWI["FW-INTERNAL<br/>(lan0.60 → lan0.20 / lan0.30)"]

    FWI -->|"ALLOW (po zatwierdzeniu)"| BLUE["VLAN 20: BLUE<br/>WEB-01, SHARED-01, DNS-02"]
    FWI -->|"ALLOW (po zatwierdzeniu)"| GREEN["VLAN 30: GREEN<br/>PC-01, PC-02, APP-01"]
    FWI -.->|"F99: DROP"| RED["VLAN 40: RED<br/>DB-01, VAULT-01"]
    FWI -.->|"F99: DROP"| MGMT["VLAN 50: MGMT"]
    FWI -.->|"F99: DROP"| YEL["VLAN 10: YELLOW"]

    SCAN -->|"Raporty / logi zadań (opcjonalnie, po rozszerzeniu macierzy)"| SIEM["SIEM-01 (10.10.60.10)"]
```

*Uwaga do interfejsu zarządzającego Greenbone (GSA):* zgodnie z `A.SEC.11` panel WWW skanera nie może być wystawiony do Internetu ani do VLAN 30. W bazowej macierzy dla `SCAN-01` otwarty jest wyłącznie `SSH TCP/22` z `JUMP-01` (`F13b`), więc dostęp do panelu lokalnego (`127.0.0.1` na `SCAN-01`) realizowany jest przez tunel SSH z `JUMP-01` lub po osobnym zatwierdzeniu dedykowanej reguły w `flows.csv`.

## 3. Profil portów i uprawnienia

### Profil skanowania (wymaga zatwierdzenia przed otwarciem `F18`)
- **Typ testów:** wyłącznie **bezpieczne testy (Safe Checks = ON)** — wyłączone testy DoS i destrukcyjne exploity, aby nie zawiesić usług `WEB-01`, `SHARED-01`, `APP-01`.
- **Zakres portów (propozycja do `F18`):**
  - *Skan podstawowy (cotygodniowy / szybki):* aktywne porty usługowe z `ARCH.6` (`TCP/22, 53, 443, 445, 8443`, `UDP/53`) + najpopularniejsze porty TCP (np. top 1000) w celu wykrycia nieautoryzowanych usług.
  - *Pełny audyt (comiesięczny, w oknie zmian):* `TCP 1–65535` (rate-limited, np. ograniczona współbieżność hostów i pakietów/s) wyłącznie dla hostów z `BLUE` i `GREEN`.
  - Do czasu wpisania dokładnej listy portów do `docs/flows.csv` i `network/firewall/internal/nftables.conf` reguła `F18` pozostaje zablokowana.
- **Skan nieuwierzytelniony vs. uwierzytelniony:**
  - *Nieuwierzytelniony (zewnętrzny z perspektywy SOC):* ocena wystawionych portów, konfiguracji TLS, nagłówków HTTP i banerów usług.
  - *Uwierzytelniony (docelowy, pełna ocena łatek):* dedykowane konto techniczne `svc_scanner` na hostach `BLUE`/`GREEN`, logowanie wyłącznie kluczem SSH przechowywanym w bezpiecznym sejfie Greenbone (poza repozytorium), bez uprawnień `root` (ewentualnie wąskie reguły odczytu list pakietów i konfiguracji bez prawa zapisu).

## 4. Hardening `SCAN-01`

- `net.ipv4.ip_forward=0`.
- Hostowy `nftables` z polityką domyślną `DROP` (brak ruchu do `RED`, `MGMT`, `YELLOW` i `WAN`).
- Dostęp do danych uwierzytelniających (klucz `svc_scanner`) i interfejsu Greenbone ograniczony do administratorów bezpieczeństwa z `MGMT` (RBAC, silne hasła/MFA poza repozytorium).
- Aktualizacja baz podatności (NVT/SCAP/CERT feeds) wykonywana w kontrolowanym procesie offline/staging — `SCAN-01` nie ma bezpośredniego dostępu do Internetu w środowisku izolowanym.
- W raportach nie umieszcza się haseł, tokenów ani surowych danych produkcyjnych.

## 5. Harmonogram i proces raportowania (propozycja)

| Typ skanu | Zakres | Częstotliwość / okno | Odbiorca raportu |
|---|---|---|---|
| Skan bieżący (podstawowy, Safe Checks) | VLAN 20 (`BLUE`) + VLAN 30 (`GREEN`) | Raz w tygodniu (np. sobota 02:00–05:00) | Zespół bezpieczeństwa + administratorzy systemów |
| Pełny skan (uwierzytelniony) | VLAN 20 (`BLUE`) + VLAN 30 (`GREEN`) | Raz w miesiącu (ustalone okno zmian) | Zespół bezpieczeństwa, właściciele `WEB-01`/`APP-01`/`SHARED-01` |
| Skan po zmianie (ad-hoc) | Pojedynczy zmieniony host | Po wdrożeniu nowej usługi lub załataniu podatności Critical/High | Osoba zamykająca zmianę |

*Korelacja z monitoringiem:* okna skanowania są z góry przekazywane do zespołu SOC, aby alerty z `NIDS-01` (`SID 900005`) i `FW-INTERNAL` wywołane przez `10.10.60.40` zostały powiązane z zaplanowanym zadaniem, a nie z realnym atakiem.

### Triaging i SLA obsługi wyników (propozycja)

| Poziom (CVSS v3.1/v4.0) | Kryterium | Czas reakcji / łatania |
|---|---|---|
| Krytyczny (`9.0–10.0`) | Szczególnie w strefie `BLUE` lub na `APP-01` | Ocena w 24 h; łata lub kompensacja (np. zaostrzenie `nftables`) w 7 dni |
| Wysoki (`7.0–8.9`) | Podatność zdalna lub lokalna eskalacja | Łata lub mitygacja w 14–30 dni |
| Średni (`4.0–6.9`) | Ograniczony wpływ lub wymagane warunki wstępne | Łata w cyklu miesięcznym / kwartalnym (60–90 dni) |
| Niski (`0.1–3.9`) | Informacyjne / drobne odchylenia konfiguracji | W miarę prac utrzymaniowych |

Wyjątki (akceptacja ryzyka) wymagają uzasadnienia technicznego, terminu ważności oraz wskazania kontroli kompensacyjnej (np. ograniczenia na `FW-INTERNAL`). Format eksportu raportu: PDF (przegląd zarządczy) oraz XML/CSV (śledzenie ticketów i porównywanie kolejnych skanów). Po wdrożeniu poprawki obowiązuje ponowny skan weryfikacyjny.

## 6. Plan testów projektowych (bez wyników wykonawczych)

| ID testu | Typ | Opis testu | Oczekiwany wynik i dowód |
|---|---|---|---|
| `SCAN-T1` | Pozytywny (po otwarciu `F18`) | Skan z `SCAN-01` (`10.10.60.40`) na `WEB-01` (`10.10.20.10`) i `PC-01` (`10.10.30.10`) w zatwierdzonym profilu | Raport Greenbone z wykrytymi usługami (`443`, `22`), logi `ALLOW` na `FW-INTERNAL` |
| `SCAN-T2` | Negatywny (obecny stan przed otwarciem `F18`) | Próba połączenia `SCAN-01` → `WEB-01:443` | `DROP` w NFLOG `FW-INTERNAL` (potwierdzenie domyślnego zamknięcia) |
| `SCAN-T3` | Negatywny (ochrona `RED`) | Próba skanu z `SCAN-01` → `DB-01` (`10.10.40.10:5432`) i `VAULT-01` (`10.10.40.20`) | `DROP` na `FW-INTERNAL` (`F99`), brak wyników portu w raporcie |
| `SCAN-T4` | Negatywny (ochrona `MGMT`/`YELLOW`) | Próba skanu z `SCAN-01` → `JUMP-01` (`10.10.50.10`) oraz `DNS-01` (`10.10.10.10`) | `DROP` na `FW-INTERNAL` |
| `SCAN-T5` | Negatywny (dostęp do panelu) | Próba dostępu z `PC-01` (`10.10.30.10`) do panelu/SSH na `SCAN-01` | `DROP` na `FW-INTERNAL` |
| `SCAN-T6` | Pozytywny (dowód zamykania podatności) | Wykrycie testowej niepożądanej usługi/baneru, wyłączenie jej i ponowny skan | Zmiana statusu znaleziska w raporcie porównawczym |