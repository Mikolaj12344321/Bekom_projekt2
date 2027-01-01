# Odbiór techniczny BEKOM — wariant A

Stan wykonawczy: 1 stycznia 2027 r., `feature/integration`, commit `c3e9a49`.
Zestawienie dotyczy wyników zapisanych w repozytorium i przebiegów na VM,
nie niezależnego audytu produkcyjnego ani formalnej oceny prowadzącego.

## 1. Zakres PoC i platforma

PoC to 24 kontenery (19 centrali, w tym odizolowany Wazuh Manager korelacji,
i 5 w lokalizacjach zdalnych). Linux Bridge, VLAN 802.1Q, veth, WireGuard
i nftables realizują izolowaną topologię na Linux/Docker. WAN jest siecią
symulowaną, nie Internetem. Środowisko testowano wewnątrz VirtualBox
(hiperwizor typu 2), Ubuntu Server 26.04.1 LTS x86_64, 4 vCPU, ok. 7,1 GiB RAM,
dysk 50 GB, Docker 29.1.3, Compose 2.40.3. W raportowanym końcowym starcie
NIDS infrastruktura uruchomiła się w 543 s. Zalecamy zapas dysku,
pamięci oraz wcześniejsze zbudowanie obrazów przed prezentacją.
Wymagania HV dla hiperwizora typu 1 nie są tu podstawą wdrożenia.

Linux VM pozwala zachować funkcjonalność jądra (m.in. bridge, VLAN, NFLOG,
WireGuard). Wersje oprogramowania sensorów: Wazuh 4.14.11, Suricata 7.0.10;
wersja i skróty reguł NIDS są utrwalone w dowodach. Klucze, certyfikaty
oraz hasła generuje się lokalnie i nie umieszcza w Git.

## 2. Wyniki końcowe

| Obszar | PASS | FAIL | Dowód |
|---|---:|---:|---|
| Healthcheck topologii i gotowości | 177 | 0 | [integration-regression.txt](../evidence/bekom-29/integration-regression.txt) |
| Integracja usług, VPN i SSH | 43 | 0 | [integration-regression.txt](../evidence/bekom-29/integration-regression.txt) |
| SIEM — rzeczywisty NFLOG, mTLS, korelacja | 32 | 0 | [siem-regression.txt](../evidence/bekom-29/siem-regression.txt) |
| SIEM — panel i logi usług | 15 | 0 | [siem-services-regression.txt](../evidence/bekom-29/siem-services-regression.txt) |
| HIDS — 3 agenci, FIM, SSH, eksport alertów | 24 | 0 | [hids-regression.txt](../evidence/bekom-29/hids-regression.txt) |
| NIDS — izolacja TAP, DNS/TLS, alerty, kolejka | 30 | 0 | [final-tests.txt](../evidence/bekom-29/final-tests.txt) |
| Macierz komunikacji, profil full | 85 | 0 | [summary.md](../evidence/final-matrix-final/summary.md) |
| **Suma zaliczonych kontroli** | **406** | **0** | Zestawienie przebiegów powyżej |

Kontrole nakładają się (np. healthcheck jest częścią testu integracji);
nie jest to 406 niezależnych scenariuszy. W macierzy końcowej dodatkowo
odnotowano 0 SKIP i 1 PLANNED: `T-F18-PROJ` (Greenbone).
Wcześniejsze przebiegi ujawniły błędy startu, zapisu EVE i korelacji;
wyniki w tabeli dotyczą ponownych, zakończonych sukcesem testów po poprawkach.

Raporty macierzy: [CSV](../evidence/final-matrix-final/results.csv),
[JSON](../evidence/final-matrix-final/results.json),
[log wykonania](../evidence/final-matrix-final/test-results.txt)
i [zrzuty konfiguracji](../evidence/final-matrix-final/snapshots/).
Cztery odmowy split tunnel (T-F03-NEG1/2, T-F99-NEG3/4) mają wynik NO_ROUTE;
dowodem jest diagnostyka trasy przy działającym PROXY i aktywnym celu.
Nie są dowodem odebrania pakietu przez FW-EDGE. Test T-F99-NEG1 wykorzystuje
kontrolny nasłuch TCP/9999 uruchamiany przez automat i usuwany po próbie.
Brak nasłuchu zwykłej usługi nie jest zaliczany jako DROP.
Dowód wykonania pełnego skanu F18 nie istnieje i nie jest deklarowany.

## 3. Powiązanie wymagań architektury z repozytorium

| Wymaganie | Dokument / podstawa oceny |
|---|---|
| ARCH.1 — inwentarz | [Hosty, urządzenia, usługi i konta](hosts/inventory.md) |
| ARCH.2 — strefy, model zaufania | [Architektura, sekcja 3](network/architecture.md) |
| ARCH.3 — punkty kontroli | [Architektura, sekcje 4, 6–8](network/architecture.md) |
| ARCH.4 — macierze i pola ? | [Macierz nadrzędna i szczegółowa](network/architecture.md), [flows.csv](flows.csv) |
| ARCH.5 — separacja oraz adresacja | [Topologia i VLAN](network/architecture.md), [addressing.csv](addressing.csv) |
| ARCH.6 — porty i utwardzanie | [Profile hostów](hosts/hardening.md); pozostałe wymagania docelowe nie są automatycznie zaliczone |
| ARCH.7 — diagramy | Diagram ogólny w [architekturze](network/architecture.md); schematy w dokumentach usług |
| ARCH.8 — usługi bezpieczeństwa | Dokumenty w tabeli wariantu A niżej |
| ARCH.9 — ścieżki ataku | [Model zagrożeń](threats.md): cztery scenariusze, mapowanie do wersji ATT&CK wskazanej w dokumencie; nie oznacza wykonania pełnych ataków |
| ARCH.10 — decyzje i odstępstwa | [Architektura, sekcja 12](network/architecture.md), ograniczenia niżej |
| ARCH.11 — plan i wyniki | [Plan](verification.md), [raport macierzy](../evidence/final-matrix-final/summary.md), regresje |

## 4. Wariant A — status realizacji

| Wymaganie | Realizacja projektowa i PoC | Dowód / ograniczenie |
|---|---|---|
| A.SEC.1 | Dwa tunele S2S WireGuard przez FW-EDGE | Integracja F01/F03/F04 |
| A.SEC.2 | Remote Access WireGuard, split tunnel do PROXY | Integracja F01/F03/F04, odmowy NO_ROUTE |
| A.SEC.3, A.SEC.3.1 | Suricata, kopia YELLOW/BLUE, EVE do SIEM | [NIDS](security/nids.md), NIDS-T1–T6 |
| A.SEC.4, A.SEC.4.1, A.SEC.4.2 | Wazuh na całym GREEN, dedykowany HIDS-01, mTLS alertów do SIEM | [HIDS](security/hids.md), HIDS-T1–T6 |
| A.SEC.5 | Projekt Greenbone w SOC dla BLUE/GREEN | [Skaner](security/scanner.md); F18-PROJ = PLANNED, blokady RED/MGMT = PASS |
| A.SEC.6 | Eksport logów WEB, SHARED, DNS-02 i lokalnych wpisów SSH | Częściowy zakres wykonawczy: logi usług i SSH, nie pełen strumień auth/daemon/kern wszystkich hostów |
| A.SEC.7 | NFLOG obu lokalnych firewalli, ulogd, rsyslog mTLS | [SIEM](network/siem-integration.md), 32/32 |
| A.SEC.8, A.SEC.8.1 | Unbound DNS-01 i DNS-02, lokalna hierarchia | F09/F10, testy DNS; brak publicznego resolvera |
| A.SEC.9 | Rzeczywiste logi DNS do SIEM | F16, test panelu 15/15 |
| A.SEC.10 | Agregacja i filtrowanie logów, Wazuh 100110 | [SOC](security/logging-soc.md); lekki panel, bez Indexera i produkcyjnego RBAC |
| A.SEC.11 | SSH przez JUMP, dostęp panelu przez tunel SSH + mTLS | F12/F13/F14, odmowy bezpośrednie i w VLAN; MGMT izolowane od Internetu |

Część obowiązkowa obejmuje segmentację i S2S VPN wraz z udokumentowanymi
testami. Zgodnie z instrukcją wystarczy jedna usługa fakultatywna;
rekomendowany główny pokaz to **SIEM i logi firewalli** (ze względu
na jednoznaczną korelację naruszenia macierzy). Dodatkowo działają HIDS
i NIDS. Nie ma potrzeby przedstawiać nieuruchomionego Greenbone jako
wykonanego skanu ani instalować go tylko w celu usunięcia PLANNED.

## 5. Ograniczenia i uzasadnienia

- Nie ma produkcyjnej usługi sejfu VAULT; host reprezentuje chroniony zasób
  i jest używany do testów segmentacji oraz zarządzania.
- Wymaganie A.SEC.6 w projekcie obejmuje systemowe logowanie BLUE; w PoC
  potwierdzono tylko określone pliki usług i opcjonalne lokalne wpisy SSH.
  Rozszerzenie do pełnego logowania systemowego jest odrębnym zadaniem.
- Panel SIEM filtruje bieżące pliki i alerty (do 100 wyników z ostatnich
  2 MB każdego pliku); brak pełnego indeksu, trwałej retencji, HA i osobnego
  RBAC. Wazuh Manager odczytuje logi firewalli przez wolumen RO. Alerty
  HIDS/NIDS są agregowane i prezentowane, ale nie deklarujemy pełnej
  korelacji między wszystkimi źródłami.
- Eksport NIDS ma kolejkę dyskową i przechodzi test przerwy łącza. Eksport
  plików usług/HIDS ponawia bieżący wpis, bez trwałej kolejki lub pełnej
  deduplikacji. Rate-limit NFLOG ogranicza kompletność logów przy dużym ruchu.
- Correlation 100110 ma próg pięciu blokad z tego samego adresu GREEN do
  RED w 60 s. Testy rozdzielamy czasowo, aby nie mieszać okien korelacji.
- NIDS analizuje kopię ruchu i nie jest IPS; awaria sensora nie blokuje usług.
  Przy TLS nie widzi odszyfrowanej treści. Wyniki nie potwierdzają skuteczności
  każdej reguły ET Open.
- Kontenery ze wspólnym jądrem są demonstratorem, nie odpowiednikiem
  produkcyjnych odizolowanych VM. Aktualizacje, zarządzanie sekretami,
  szczegółowa ochrona L2 i monitoring dostępności wymagają osobnego utrzymania.

## 6. Powtórzenie odbioru

Jeśli infrastruktura jest wyłączona, z katalogu repozytorium:

```bash
make preflight
make build
make up
```

Jeżeli już działa, nie uruchamiać drugiego `make up`; użyć poniższych testów.
Uruchamiać kolejno, nie równolegle. Pełny start może trwać kilka–kilkanaście
minut na VM. Zachować zapas czasu i nie przerywać startu bez diagnostyki.

```bash
set -o pipefail
RUN="evidence/recheck-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$RUN"

make test-integration 2>&1 | tee "$RUN/integration.txt" &&
make test-siem 2>&1 | tee "$RUN/siem.txt" &&
make test-siem-services 2>&1 | tee "$RUN/siem-services.txt" &&
make test-hids 2>&1 | tee "$RUN/hids.txt" &&
make test-nids 2>&1 | tee "$RUN/nids.txt" &&
sudo ./tests/run-tests.sh --profile full --output-dir "$RUN/matrix" \
    2>&1 | tee "$RUN/matrix.txt"
```

Nie uruchamiać testów izolowanych modułów z nasłuchami zastępczymi na
pełnej topologii. Testy SIEM/HIDS/NIDS nadpisują też niektóre starsze pliki
dowodowe w `evidence/bekom-26`, `bekom-27`, `bekom-28`, `bekom-29`.
Przed nowym przebiegiem zachować je, a po nim przenieść potrzebne nowe
dowody do osobnego katalogu; nie dodawać zbiorczo wszystkich
zmodyfikowanych historycznych plików do commita. Przy błędzie zachować
raport i ustalić przyczynę, zamiast usuwać niezaliczony wynik.
Na zakończenie, jeśli nie jest potrzebna dalsza demonstracja: `make down`.

## 7. Proponowany scenariusz prezentacji na żywo

Uruchomić środowisko przed spotkaniem i potwierdzić healthcheck.

1. Pokazać diagram architektury oraz `make status`, adresację i VLAN.
2. Pokazać aktywne tunele `sudo docker exec fw-edge wg show` (bez ujawniania
   kluczy prywatnych). Zestawiane są dwa S2S i jeden RA.
3. Pozytywny test: połączenie PC-01 z WEB-01 i odczyt danych z DB przez
   APP (F07/F06/F11):

   ```bash
   sudo docker exec pc01 curl -fsS --connect-timeout 4 --max-time 30 \
     https://10.10.20.10/app
   ```

4. Negatywny test: brak bezpośredniego dostępu PC-01 do nasłuchującej
   bazy (F99) — timeout oczekiwany, nie brak usługi:

   ```bash
   sudo docker exec db01 ss -ltn
   sudo docker exec pc01 nc -z -v -w 2 10.10.40.10 5432
   sudo docker exec siem01 tail -n 10 /var/log/bekom/firewall.log
   ```

5. Usługa fakultatywna: `make test-siem` generuje m.in. pięć kontrolowanych
   blokad z PC-02 i cztery z PC-01, czeka na świeże logi oraz potwierdza
   alert 100110 i brak korelacji dla czterech blokad. Test zawiera
   odczekanie 65 s; nie zaczynać go w ostatniej minucie prezentacji.
   `make test-siem-services` pokazuje dodatkowo dostęp do panelu po mTLS
   przez JUMP. Alternatywnie wybrać `make test-hids` lub `make test-nids`
   jako pokaz detekcji.
6. Zakończyć tabelą wyników i jawnie wskazać F18 jako projekt.

## 8. Model operacyjny (zalecenia utrzymaniowe)

| Obszar | Właściciel | Kontrola / działanie w razie awarii |
|---|---|---|
| VLAN, routing, firewall, VPN | Administracja sieci | Healthcheck po zmianie; kontrola tras, handshake, reguł i liczników; odtwarzanie skryptami; brak ręcznego rozszerzania wyjątków |
| Usługi biznesowe i DNS | Administratorzy systemów i aplikacji | Test odpowiedzi usług, TLS, DNS i DB po zmianie; analiza błędów, rollback obrazu/konfiguracji |
| SIEM | SOC | Kontrola świeżości logów, wolnego miejsca, certyfikatów i korelacji; triaging alertów, eskalacja do admina, zapis dowodów |
| HIDS | SOC | Kontrola aktywności wszystkich trzech agentów, FIM/SSH, statusu enrollment; weryfikacja dostarczenia alertów |
| NIDS | SOC | Kontrola EVE/stats, kolejek, uprawnień logów, mirroringu i wersji reguł; aktualizacja reguł po odbiorze testowym |
| SCAN (projekt) | SOC | Dopiero po zatwierdzeniu profilu: okno skanu, raport podatności, priorytet, poprawka, ponowny skan |
| VM, obrazy, repozytorium | Zespół integracji | Kontrola dysku, wersji i kopia repo; test po odtworzeniu; bez archiwizacji kluczy runtime w repo |

## 9. Prace organizacyjne do zamknięcia

Według instrukcji BEKOM26Z-Proj-Lab-2: prezentacja wdrożenia do 8 stycznia
2027 r.; całościowy raport Projekt 2 + Laboratorium 2 do 22 stycznia 2027 r.
godz. 23:59. Do raportu włączyć aktualne diagramy, różnice projektu i PoC,
odnośniki do dowodów, model operacyjny oraz wnioski. Zespół uzgadnia
wybraną usługę demonstracyjną, podział prezentacji i ostateczne zatwierdzenie
gałęzi. Nie deklarujemy formalnego zaliczenia przed odbiorem prowadzącego.
