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
| make up | Uruchomienie |
| make down | Zatrzymanie |
| make restart | Ponowne uruchomienie |
| make status | Diagnostyka |
| make healthcheck | Kontrola gotowości |
| make logs | Logi kontenerów |
| make test | Testy sieciowe |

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

## Aktualny zakres

Bazowa infrastruktura lokalna obejmuje 18 kontenerów,
2 firewalle, 3 przełączniki i 6 VLAN-ów.

Właściwe usługi aplikacyjne, VPN oraz monitoring są
integrowane jako osobne moduły.

## Materiały dowodowe

Katalog evidence/ zawiera wyniki testów laboratoryjnych.
