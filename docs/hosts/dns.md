# Architektura i konfiguracja lokalnej usługi DNS

## 1. Przeznaczenie i umiejscowienie w sieci

Rozwiązywanie nazw w domenie wewnętrznej `bekom.test` (oraz odwrotnej strefy `10.in-addr.arpa.`) realizowane jest przez dwie odseparowane instancje serwera **Unbound**:

- **`DNS-01` (`10.10.10.10/24`, strefa `YELLOW`, `VLAN 10`)** – główny, dedykowany serwer DNS firmy przechowujący rekordy strefy lokalnej i rejestrujący zapytania przekazywane do `SIEM-01`.
- **`DNS-02` (`10.10.20.53/24`, strefa `BLUE`, `VLAN 20`)** – pośredniczący serwer przekazujący (*forwarder*) z pamięcią podręczną dla stacji roboczych i serwerów ze stref `GREEN` (`VLAN 30`) oraz `BLUE` (`VLAN 20`).

### Uzasadnienie podziału na dwie instancje

Macierz komunikacji zabrania bezpośredniego ruchu ze strefy biurowej `GREEN` (`VLAN 30`) do strefy brzegowej `YELLOW` (`VLAN 10`), dopuszczając jednocześnie kontrolowaną komunikację `GREEN` → `BLUE` oraz `BLUE` → `YELLOW`. Umieszczenie forwardera `DNS-02` w strefie `BLUE` pozwala stacjom `PC-01`, `PC-02` i backendowi `APP-01` rozwiązywać nazwy usług bez otwierania wyjątku `VLAN 30` → `VLAN 10` na `FW-INTERNAL`.

```mermaid
flowchart LR
    subgraph GREEN["GREEN (VLAN 30)"]
        G["PC-01, PC-02, APP-01"]
    end

    subgraph BLUE["BLUE (VLAN 20)"]
        B["WEB-01, SHARED-01"]
        DNS2["DNS-02 Unbound forwarder 10.10.20.53:53"]
    end

    subgraph YELLOW["YELLOW (VLAN 10)"]
        P["PROXY-01"]
        DNS1["DNS-01 Unbound bekom.test 10.10.10.10:53"]
    end

    subgraph SOC["SOC (VLAN 60)"]
        SIEM["SIEM-01 kolektor TLS 10.10.60.10:6514"]
    end

    G -->|"F09: UDP/TCP 53"| DNS2
    B -->|"lokalny VLAN 20: UDP/TCP 53"| DNS2
    DNS2 -->|"F10: forward UDP/TCP 53"| DNS1
    P -->|"lokalny VLAN 10: UDP/TCP 53"| DNS1
    DNS1 -->|"F16: rsyslog TLS TCP/6514"| SIEM
    DNS2 -->|"F16: rsyslog TLS TCP/6514"| SIEM
```

Hosty w strefie `RED` (`DB-01`, `VAULT-01`) oraz w strefie `MGMT` (`ADMIN-01`, `JUMP-01`) nie inicjują zapytań DNS, co ogranicza możliwość wykorzystania protokołu DNS jako ukrytego kanału eksfiltracji danych z zasobów krytycznych.

## 2. Konfiguracja i zabezpieczenia

| Parametr | `DNS-01` (`10.10.10.10`) | `DNS-02` (`10.10.20.53`) |
|---|---|---|
| Tryb pracy Unbound | Serwer autorytatywny (`local-zone: "bekom.test." static`, `10.in-addr.arpa.`) | Przekazywanie z buforowaniem (`forward-zone: "."` → `10.10.10.10`, `forward-first: no`) |
| Konto procesu | Nieuprzywilejowane `unbound` | Nieuprzywilejowane `unbound` |
| Dozwoleni klienci (`access-control` i `nftables`) | `10.10.20.53/32` (`DNS-02`), `10.10.10.20/32` (`PROXY-01`), `127.0.0.0/8` | `10.10.30.0/24` (`GREEN`), `10.10.20.0/24` (`BLUE`), `10.10.60.40/32` (`SCAN-01`), `127.0.0.0/8` |
| Dozwolone wyjścia (`OUTPUT` w `nftables`) | Wyłącznie `SIEM-01` (`10.10.60.10:6514/TCP`) | `DNS-01` (`10.10.10.10:53/UDP,TCP`) oraz `SIEM-01` (`10.10.60.10:6514/TCP`) |
| Pamięć podręczna | Lokalna strefa statyczna (`TTL 300 s`) | `msg-cache-size: 8m`, `rrset-cache-size: 16m`, `TTL 60–3600 s`, `prefetch: yes` |
| Obsługa domen zewnętrznych w PoC | `local-zone: "." static` (natychmiastowy `NXDOMAIN` z zapisem w logu, brak ruchu do WAN) | Przekazanie do `DNS-01` bez samodzielnego wychodzenia do Internetu |
| Utwardzenie protokołu | `hide-identity: yes`, `hide-version: yes`, `harden-glue: yes`, `use-caps-for-id: yes`, `do-ip6: no`, brak AXFR | `hide-identity: yes`, `hide-version: yes`, `harden-glue: yes`, `use-caps-for-id: yes`, `do-ip6: no` |
| Logowanie zapytań | `/var/log/unbound/unbound.log` (`log-queries: yes`, `log-replies: yes`) + eksport TLS do `SIEM-01` | `/var/log/unbound/unbound.log` (`log-queries: yes`, `log-replies: yes`) + eksport TLS do `SIEM-01` |

*Uwaga dotycząca środowiska produkcyjnego:* W izolowanym laboratorium `DNS-01` nie łączy się z publicznym Internetem. W wdrożeniu produkcyjnym rozwiązywanie domen zewnętrznych wymaga dodania na `DNS-01` oraz `FW-EDGE` jawnej reguły wychodzącej `DNS-over-TLS` (`TCP/853`) wyłącznie do wskazanych resolverów operatora.

## 3. Rola w systemie bezpieczeństwa

- **Prewencja:**
  - separacja zapytań strefy `GREEN` od `YELLOW` przez pośrednika `DNS-02` oraz blokada bezpośrednich zapytań DNS do serwerów zewnętrznych na `FW-INTERNAL` i `FW-EDGE` (eliminacja obejścia kontroli DNS przez własny resolver na stacji roboczej);
  - listy `access-control` oraz lokalne reguły `nftables` na `DNS-01` i `DNS-02` odrzucające zapytania z nieuprawnionych stref (w tym ze strefy `RED`);
  - ukrycie wersji oprogramowania, wyłączenie transferów strefowych oraz praca procesu na koncie `unbound`.
- **Detekcja:**
  - rejestrowanie każdego zapytania i odpowiedzi DNS (`A`, `AAAA`, `TXT`, `PTR`, kody `NXDOMAIN` i `REFUSED`) na `DNS-01` i `DNS-02` oraz przekazywanie logów szyfrowanym kanałem `TCP/6514` do `SIEM-01`;
  - wykrywanie w `SIEM-01` prób odpytywania zewnętrznych domen C2 (`NXDOMAIN` spoza `bekom.test`), wzorców tunelowania DNS (wysoka częstotliwość zapytań lub nienaturalnie długie etykiety subdomen z `DNS-02`) oraz prób bezpośrednich zapytań z `GREEN` do `DNS-01` odrzucanych na `FW-INTERNAL`.
- **Reakcja (wsparcie operacyjne):**
  - możliwość natychmiastowego przekierowania lub zablokowania złośliwej domeny (*DNS sinkhole* / `local-zone: "domena" always_nxdomain`) w jednym punkcie centralnym na `DNS-01` wraz z wymuszeniem opróżnienia bufora na `DNS-02`.

## 4. Model operacyjny usługi

```mermaid
sequenceDiagram
    participant Host as Host w GREEN (np. PC-01)
    participant DNS2 as DNS-02 (BLUE)
    participant DNS1 as DNS-01 (YELLOW)
    participant SIEM as SIEM-01 (SOC)
    participant SOC as Analityk SOC / Admin

    Host->>DNS2: Zapytanie DNS (np. nieznana domena zewnętrzna / seria TXT)
    DNS2->>DNS1: Przekazanie zapytania (F10)
    DNS1-->>DNS2: Odpowiedź NXDOMAIN + zapis w unbound.log
    DNS2-->>Host: Odpowiedź NXDOMAIN
    DNS1->>SIEM: Przesłanie wpisu logu po TLS (TCP/6514)
    DNS2->>SIEM: Przesłanie wpisu logu klienta źródłowego (10.10.30.x)
    SIEM->>SOC: Alert anomalii DNS (domena spoza bekom.test / podejrzenie tunelowania)
    SOC->>SOC: Korelacja logu DNS-01 z adresem klienta w logu DNS-02 i HIDS
    SOC->>Host: Izolacja portu veth stacji przez administratora (JUMP-01)
```

Podział odpowiedzialności operacyjnej:
- **Infrastruktura IT (właściciel usługi):** utrzymuje rekordy strefy `bekom.test` w repozytorium konfiguracji, wdraża zmiany przez `JUMP-01` po weryfikacji `unbound-checkconf` i monitoruje dostępność procesu `unbound`.
- **Zespół SOC:** monitoruje w `SIEM-01` strumień logów z `DNS-01` i `DNS-02`; ponieważ na `DNS-01` jako adres źródłowy zapytań z biura widoczny jest forwarder `10.10.20.53`, identyfikacja konkretnej zarażonej stacji w `VLAN 30` odbywa się przez zestawienie znacznika czasu i nazwy domeny z logiem `DNS-02` (lub logami `FW-INTERNAL`).
- **Procedura reakcji na incydent DNS:** po wykryciu powtarzających się zapytań do nieautoryzowanych domen lub próby tunelowania DNS analityk SOC wskazuje źródłowy host z logu `DNS-02`, a administrator systemu przez `ADMIN-01` → `JUMP-01` izoluje dany host i w razie potrzeby dodaje blokadę domeny na `DNS-01`.
