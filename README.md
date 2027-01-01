# BEKOM – Projekt laboratoryjny, wariant A

## Wymagania

- Linux, zalecany Ubuntu 24.04 LTS
- Docker Engine
- Docker Compose v2
- GNU Make
- iproute2
- nftables
- tcpdump
- Python 3
- Git
- uprawnienia sudo

## Szybkie uruchomienie

    make preflight
    make build
    make up

## Zarządzanie

| Polecenie | Funkcja |
|---|---|
| make help | Lista poleceń |
| make preflight | Weryfikacja wymagań |
| make build | Budowanie obrazów |
| make up | Uruchomienie centrali, VPN, usług biznesowych i monitoringu |
| make up-local | Uruchomienie samej centrali z usługami |
| make down | Zatrzymanie |
| make restart | Ponowne uruchomienie |
| make status | Diagnostyka |
| make healthcheck | Kontrola gotowości |
| make logs | Logi kontenerów |
| make test | Izolowane testy sieciowe (po make down) |
| make test-integration | Test rzeczywistych usług po make up |
| make test-siem | Logi firewalli, mTLS i korelacja Wazuh |
| make test-siem-services | Panel i logi usług |
| make test-hids | Agenci GREEN, FIM i alerty SSH |
| make test-nids | Pasywny Suricata, alerty i eksport |

## Testowanie

Przed uruchomieniem testów modułowych:

    make down
    make test

## Dokumentacja

- [Architektura sieciowa – ARCH.2–ARCH.5](docs/network/architecture.md)

- [Adresacja](docs/addressing.csv)
- [Macierz przepływów](docs/flows.csv)
- [Routing](docs/network/routing.md)
- [Firewalle](docs/network/firewall.md)
- [Orkiestracja](docs/network/orchestration.md)

## Integracja usług i VPN

`make up` uruchamia centralę (19 kontenerów, w tym odizolowany Wazuh Manager) oraz trzy lokalizacje
zdalne (5 kontenerów). Kontenery są przyłączane przez veth do
przełączników Linux bridge, bez domyślnych sieci Docker i portów
publikowanych na hoście. Uruchamiane są DNS, HTTPS, PostgreSQL, SMB,
WireGuard oraz administracja SSH przez jump server. SIEM odbiera rzeczywiste
logi firewalli i usług, HIDS monitoruje GREEN, a NIDS pasywnie obserwuje
YELLOW i BLUE. Greenbone (F18) i usługa sejfu VAULT pozostają projektowe;
ich kontenery służą do kontroli izolacji i zarządzania, nie udają usług.

`make up-local` pomija VPN i jego usługi; w tym trybie należy użyć
`sudo env BEKOM_LOCAL_ONLY=1 ./scripts/healthcheck.sh` oraz
`sudo ./tests/test-integration.sh --local-only`.

Szczegóły uruchomienia i weryfikacji: [Integracja laboratorium](docs/integration.md).

## Materiały dowodowe

Katalog `evidence/` zawiera wyniki testów laboratoryjnych.
**[Odbiór końcowy, zgodność z wymaganiami i instrukcja demonstracji](docs/final-acceptance.md)**
przedstawia zweryfikowany zakres po integracji BEKOM-29 i końcowej macierzy.
PoC sprawdzono również w Ubuntu Server 26.04.1 LTS w VirtualBox, na 4 vCPU
i ok. 7,1 GiB RAM. Zalecana większa przestrzeń dyskowa przy kolejnych modułach.
