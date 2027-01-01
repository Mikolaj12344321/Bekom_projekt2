# Automatyczne testy weryfikacyjne macierzy komunikacji (`tests/`)

Moduł realizuje automatyczną weryfikację wszystkich wierszy macierzy komunikacji (`docs/flows.csv`), szczegółowych reguł firewalli (`docs/network/architecture.md`) oraz zabezpieczeń warstwy hostowej i aplikacyjnej zgodnie z planem opisanym w [docs/verification.md](../docs/verification.md).

## 1. Zawartość katalogu

```text
tests/
├── README.md                 # instrukcja uruchomienia, profile, kody wyjścia i struktura raportów
├── matrix_cases.csv          # deklaratywny katalog testów pozytywnych i negatywnych (F01–F18, F99, L2, L7)
├── run_matrix.py             # silnik testowy Python 3 (walidacja, precheck usług, sondy, liczniki nftables)
├── run-tests.sh              # skrypt powłoki gotowy do podpięcia w procesie integracji
└── selftest/
    ├── test-engine.py        # autotest silnika w Dockerze (walidacja, PASS, brak usługi, luka w firewallu)
    └── test-matrix-denial.py # jednostkowa kontrola klasyfikacji odmowy routingu i nasłuchu testowego
```

## 2. Kluczowe mechanizmy silnika

1. **Walidacja spójności z kontraktami CSV:** Przed uruchomieniem testów `run_matrix.py` sprawdza, czy każdy wiersz z `docs/flows.csv` (`F01`–`F18`, `F99`) ma co najmniej jeden przypadek pozytywny (`ALLOW`) i jeden negatywny (`DROP`), oraz czy wszystkie nazwy hostów i docelowe adresy IP zgadzają się z `docs/addressing.csv`.
2. **Kontrola dostępności usługi przed testem blokady (`precheck`):** Przed każdym testem `DROP` skrypt sprawdza wewnątrz kontenera docelowego (`ss -tln` / `ss -uln`), czy docelowy port faktycznie nasłuchuje. Jeżeli usługa docelowa jest wyłączona, test nie jest zaliczany jako pozorna blokada, lecz kończy się błędem `FAIL (PRECHECK_SERVICE_DOWN)`.
3. **Odczyt liczników `nftables` i zrzuty dowodów:** Dla każdego aktywnego punktu egzekucji (`FW-EDGE`, `FW-INTERNAL`, firewalle hostowe) rejestrowany jest stan licznika pakietów przed i po teście oraz zrzut tablicy `nft list ruleset` w podkatalogu `snapshots/`.
4. **Obsługa usług projektowanych:** Scenariusze dla usług pozostających w zakresie projektowym (`scope=project`) są raportowane jako `PLANNED` z odwołaniem do `docs/verification.md`, bez generowania fikcyjnych wyników wykonania.

5. **Izolacja routingu VPN (`tcp_no_route`):** wyłącznie `T-F03-NEG1/2` i `T-F99-NEG3/4` wymagają braku trasy na `REMOTE-01` lub `FW-BRANCH`, prawidłowej trasy przez `wg0` do `PROXY-01`, rzeczywistego TCP/443 do tego proxy oraz błędu `ENETUNREACH` z sondy niedozwolonego połączenia. Wynik `NO_ROUTE` oznacza odmowę na poziomie routingu, a nie udowodnione odrzucenie na `FW-EDGE`. Inne błędy pozostają błędami; nie zmieniamy konfiguracji VPN. Wynik kontroli jest zapisywany w `snapshots/<id>-route.txt`; liczniki nftables nie są dowodem odmowy routingu.
6. **Kontrolny nasłuch TCP/9999 (`tcp_fixture`):** tylko `T-F99-NEG1` automatycznie uruchamia tymczasowy nasłuch na `WEB-01` przy braku usługi, potwierdza jego dostępność i zamyka go po próbie. Pozostałe usługi są testowane bez atrap w trybie `full` bez `--ephemeral-listeners`.
7. FIM i alerty HIDS są testowane przez `make test-hids`, a mirroring i alerty NIDS przez `make test-nids`. Katalog macierzy obejmuje 86 scenariuszy (85 wykonawczych oraz 1 projektowy F18); wynik tych osobnych testów nie jest zastępowany statusem `PLANNED`.

## 3. Uruchamianie

Statyczna kontrola kompletności katalogu testów (bez uruchamiania kontenerów):

```bash
python3 ./tests/run_matrix.py --validate-only
```

Uruchomienie na działającym środowisku laboratoryjnym:

```bash
# Tryb adaptacyjny (uruchamia testy wszystkich włączonych w danej chwili modułów)
sudo ./tests/run-tests.sh --profile auto --output-dir evidence/matrix

# Test samej bazowej infrastruktury sieciowej (z tymczasowymi odbiornikami na kontenerach szkieletowych)
sudo ./tests/run-tests.sh --profile core --ephemeral-listeners --output-dir evidence/matrix-core

# Rygorystyczny tryb odbiorczy po pełnej integracji PoC (wymaga obecności wszystkich modułów)
sudo ./tests/run-tests.sh --profile full --output-dir evidence/final-matrix
```

Autotest logiki klasyfikacji (bez Dockera, z symulowanymi odpowiedziami sond):

```bash
python3 ./tests/selftest/test-matrix-denial.py
```

Autotest silnika w izolowanej sieci Docker:

```bash
python3 ./tests/selftest/test-engine.py
```

## 4. Kody wyjścia i generowane raporty

| Kod wyjścia | Znaczenie |
|---:|---|
| `0` | Wszystkie uruchomione przypadki testowe zakończone statusem `PASS` (lub poprawna walidacja `--validate-only`). |
| `1` | Co najmniej jeden przypadek zakończony statusem `FAIL` (w tym brak nasłuchu usługi przed testem `DROP`, nieoczekiwane przepuszczenie pakietu, odrzucenie ruchu dozwolonego lub brak wymaganego modułu w `--profile full`). |
| `2` | Błąd konfiguracji, brak plików wejściowych lub niespójność `matrix_cases.csv` z `addressing.csv` / `flows.csv`. |

W katalogu wyjściowym (`--output-dir`) tworzone są:
- `results.csv` – pełna tabela wyników (`id, flow_id, scope, source, destination, protocol, port, expected, actual, status, precheck, timestamp, enforcement, nft_counter_before, nft_counter_after, evidence_path, details`);
- `results.json` – podsumowanie liczbowe i lista rekordów JSON;
- `summary.md` – tabela Markdown gotowa do dołączenia do raportu końcowego;
- `snapshots/<wezel>-ruleset.txt` – zrzuty reguł i liczników `nftables`; `snapshots/<id>-route.txt` – osobny dowód odmowy routingu.

## 5. Wyniki weryfikacji i materiały dowodowe

W odbiorze pierwotnego katalogu (BEKOM-22) przeprowadzono walidację 87 przypadków testowych względem `docs/addressing.csv` i `docs/flows.csv` oraz autotest silnika w środowisku Docker z aktywnym filtrowaniem `nftables` (`8/8 PASS`). Artefakty zapisano w `evidence/bekom-22/`:

- `evidence/bekom-22/test-results.txt` – log weryfikacji katalogu przypadków, scenariusza zgodnej polityki (kod `0`), scenariusza wyłączonej usługi docelowej przed testem blokady (`PRECHECK_SERVICE_DOWN`, kod `1`) oraz scenariusza luki w regule `DROP` (kod `1`);
- `evidence/bekom-22/selftest-pass-run/` – przykładowy wygenerowany komplet raportów (`results.csv`, `results.json`, `summary.md`) oraz zrzuty liczników `nftables` w `snapshots/`.
