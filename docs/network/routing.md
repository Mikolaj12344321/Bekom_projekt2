# BEKOM – konfiguracja routingu

## 1. Cel modułu

Moduł zapewnia komunikację warstwy trzeciej pomiędzy
strefami sieciowymi infrastruktury BEKOM.

Routing realizowany jest przez dwa urządzenia:
FW-EDGE oraz FW-INTERNAL, uruchamiane jako kontenery
Docker wykorzystujące system Debian 13.

## 2. Topologia

    SW-WAN (br-wan)
          |
       FW-EDGE
          |
    SW-DMZ (br-dmz, VLAN 10)
          |
      FW-INTERNAL
          |
    Trunk 802.1Q
          |
    SW-CORE (br-core)
          |
    VLAN 20, 30, 40, 50, 60

## 3. Adresacja FW-EDGE

| Interfejs | Adres IP | Strefa |
|---|---|---|
| wan0 | 192.0.2.10/24 | WAN |
| dmz0 | 10.10.10.1/24 | YELLOW |

## 4. Adresacja FW-INTERNAL

| Interfejs | Adres IP | Strefa |
|---|---|---|
| dmz0 | 10.10.10.254/24 | YELLOW |
| lan0 | Brak | Trunk 802.1Q |
| lan0.20 | 10.10.20.1/24 | BLUE |
| lan0.30 | 10.10.30.1/24 | GREEN |
| lan0.40 | 10.10.40.1/24 | RED |
| lan0.50 | 10.10.50.1/24 | MGMT |
| lan0.60 | 10.10.60.1/24 | SOC |

## 5. Routing statyczny

### FW-EDGE

| Sieć docelowa | Next hop | Interfejs |
|---|---|---|
| 192.0.2.0/24 | Bezpośrednio | wan0 |
| 10.10.10.0/24 | Bezpośrednio | dmz0 |
| 10.10.20.0/24 | 10.10.10.254 | dmz0 |
| 10.10.30.0/24 | 10.10.10.254 | dmz0 |
| 10.10.40.0/24 | 10.10.10.254 | dmz0 |
| 10.10.50.0/24 | 10.10.10.254 | dmz0 |
| 10.10.60.0/24 | 10.10.10.254 | dmz0 |

### FW-INTERNAL

| Sieć docelowa | Next hop | Interfejs |
|---|---|---|
| 10.10.10.0/24 | Bezpośrednio | dmz0 |
| 10.10.20.0/24 | Bezpośrednio | lan0.20 |
| 10.10.30.0/24 | Bezpośrednio | lan0.30 |
| 10.10.40.0/24 | Bezpośrednio | lan0.40 |
| 10.10.50.0/24 | Bezpośrednio | lan0.50 |
| 10.10.60.0/24 | Bezpośrednio | lan0.60 |
| 0.0.0.0/0 | 10.10.10.1 | dmz0 |

## 6. Konfiguracja hostów

Hosty w strefach BLUE, GREEN, RED, MGMT i SOC
wykorzystują adres odpowiedniego podinterfejsu
FW-INTERNAL jako bramę domyślną.

Hosty w strefie YELLOW wykorzystują:

- bramę domyślną 10.10.10.1,
- trasę 10.10.0.0/16 przez 10.10.10.254.

Dodatkowa trasa zapewnia bezpośrednie przekazywanie
ruchu do FW-INTERNAL bez angażowania FW-EDGE.

## 7. Implementacja

Firewalle wykorzystują:

- Docker z network_mode: none,
- Linux network namespaces,
- pary interfejsów veth,
- Linux bridge,
- VLAN 802.1Q,
- routing statyczny IPv4,
- capability NET_ADMIN.

Kontenery nie wymagają trybu privileged.

Parametry sieciowe jądra konfigurowane są przez
Docker Compose oraz polecenia nsenter wykonywane
z poziomu hosta w odpowiednim network namespace.

Na obu firewallach włączono IP forwarding
oraz skonfigurowano wyłączenie ICMP Redirect.

## 8. Uruchomienie

Z głównego katalogu repozytorium:

    sudo ./network/scripts/setup-firewalls.sh

Polecenie wymaga wolnego środowiska BEKOM,
bez wcześniej uruchomionych firewalli.

Skrypt tworzy przełączniki, buduje obrazy,
uruchamia kontenery, podłącza interfejsy
oraz konfiguruje routing.

## 9. Diagnostyka

    sudo docker exec fw-edge ip -br addr
    sudo docker exec fw-edge ip route

    sudo docker exec fw-internal ip -br addr
    sudo docker exec fw-internal ip route

    sudo docker exec fw-edge sysctl net.ipv4.ip_forward
    sudo docker exec fw-internal sysctl net.ipv4.ip_forward

    bridge vlan show

## 10. Testy automatyczne

Uruchomienie:

    mkdir -p evidence/bekom-02
    set -o pipefail
    sudo ./network/tests/test-routing.sh 2>&1 | tee evidence/bekom-02/test-results.txt

Testy wymagają wolnego środowiska laboratoryjnego.

Zestaw obejmuje:

| Kategoria | Liczba testów |
|---|---:|
| Osiągalność bram domyślnych | 7 |
| Routing pomiędzy strefami | 42 |
| Trasy statyczne | 7 |
| Weryfikacja TTL | 4 |
| IP forwarding | 2 |
| Kontrolowane wyłączenie routingu | 1 |
| Przywrócenie routingu | 1 |
| Razem | 64 |

Wynik testów z 15.12.2026:

- PASSED: 64
- FAILED: 0
- TOTAL: 64

Dowody laboratoryjne znajdują się w katalogu
evidence/bekom-02/.

Po zakończeniu testów infrastruktura testowa
jest automatycznie usuwana.

## 11. Ręczne zatrzymanie infrastruktury

Wyłącznie dla samodzielnego środowiska laboratoryjnego:

    sudo docker compose -f network/firewall/compose.yaml down
    sudo ./network/scripts/cleanup-network.sh

## 12. Ograniczenia

Moduł zapewnia routing, ale nie implementuje
docelowej polityki filtrowania ruchu.

Pełna osiągalność pomiędzy strefami jest celowym
założeniem testów warstwy trzeciej.

Filtrowanie nftables, NAT, VPN oraz kontrola
dostępu zgodna z macierzą bezpieczeństwa
stanowią odrębne moduły projektu.
