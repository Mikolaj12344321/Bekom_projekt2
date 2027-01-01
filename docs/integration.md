# Uruchomienie i weryfikacja zintegrowanego laboratorium

## Zakres integracji

Główny plik Compose uruchamia obrazy modułów `hosts/`, `access/`
i `network/`, zachowując adresację oraz porty access z `docs/addressing.csv`.
`scripts/up.sh` uruchamia następnie moduł VPN (trzy tunele WireGuard).
Firewall hosta jest konfigurowany przed dołączeniem veth; osobny tryb
`managed-ssh` wdraża SSH bez kasowania reguł nftables urządzenia.
Reguły FW-INTERNAL F13 obejmują także adresy LAN firewalli zdalnych.

Usługi zdalne F04 udostępniają jedynie stan `/health` po HTTPS/8443
na adresach prywatnych. Jest to minimalny demonstrator przyjętego
w projekcie przepływu, nie usługa biznesowa przechowująca dane.

PKI i hasła są generowane lokalnie i nie wchodzą do kontekstu budowania
obrazów. Każda usługa otrzymuje tylko swój klucz, certyfikat, publiczny
certyfikat CA i niezbędne poświadczenia. Administracja wymaga klucza
użytkownika admin z ADMIN-01, przejścia przez JUMP-01 oraz przypiętego
klucza serwera. Dostęp do powłoki nie oznacza uprawnień root.

## Uruchomienie

Na Linuksie (zalecana wersja Ubuntu 24.04 LTS; końcowy przebieg sprawdzono na Ubuntu Server 26.04.1 LTS w VirtualBox) z Docker Engine i Docker Compose v2:

```bash
make preflight
make build
make up
make status
make healthcheck
```

Budowanie obrazów może wymagać dostępu do rejestrów i repozytoriów
pakietów. Po starcie komunikacja usług odbywa się w izolowanej topologii.
Uruchomienie zakończy się niepowodzeniem i sprzątaniem, jeśli etap
konfiguracji nie powiedzie się. Danych środowiska nie należy traktować
jako trwałych zasobów produkcyjnych.

## Odbiór techniczny zakresu BEKOM-23–25

```bash
mkdir -p evidence/integration
set -o pipefail
sudo ./scripts/status.sh 2>&1 | tee evidence/integration/status.txt
sudo ./tests/test-integration.sh 2>&1 | tee evidence/integration/hosts-vpn-access.txt
python3 tests/run_matrix.py --validate-only
```

Test integracyjny sprawdza realne nasłuchy i odpowiedzi, weryfikuje
certyfikaty usług oraz przejście przez ProxyJump. Negatywne testy TCP
wymagają działającej usługi docelowej i timeoutu, nie uznają błędu
lokalnego ani odmowy połączenia za udowodniony DROP. Stare testy
modułu VPN uruchamiają zastępcze serwery na portach zajętych przez
rzeczywiste usługi; nie należy ich stosować na zintegrowanym
środowisku. Macierz końcowa na pełnym PoC: 85 PASS, 0 FAIL, 0 SKIP, 1 PLANNED (F18).

SIEM-01 odbiera rzeczywiste logi firewalli (F15) i przekazuje je do
Wazuh Manager. Logi DNS, WEB i SHARED (F16) oraz alerty Wazuh
są dostępne w panelu HTTPS przez JUMP-01 (F14), z mTLS.
Instrukcja i testy: [integracja SIEM](network/siem-integration.md).
Odbiór potwierdzają rzeczywiste testy na działającym środowisku (32/32 i 15/15).
BEKOM-28 wdraża rzeczywistych agentów GREEN i osobnego managera
HIDS-01 oraz integrację F16 z SIEM. Instrukcja i odbiór:
[HIDS](security/hids.md), `make build-hids`, `make test-hids`.
BEKOM-29 wdraża pasywny NIDS Suricata w YELLOW/BLUE,
ET Open, wymianę zdarzeń EVE z SIEM oraz odbiór integralności
mirroringu i alertów: [NIDS](security/nids.md),
`make build-nids`, `make test-nids`. Skaner nie jest zastępowany atrapą. Końcowy zakres, dowody, ograniczenia i procedura demonstracji: [odbiór końcowy](final-acceptance.md).

## Sprzątanie

```bash
make down
```

Usuwane są wyłącznie kontenery modułów i przełączniki oznaczone jako
BEKOM. Klucze, certyfikaty i hasła runtime pozostają lokalne; nie należy
ich dodawać do Git ani archiwum dowodowego. Aby ponownie wygenerować
całą PKI, administrator musi najpierw zatrzymać środowisko i świadomie
usunąć lokalny katalog runtime wraz z poświadczeniami.
