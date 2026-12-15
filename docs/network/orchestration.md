# Orkiestracja infrastruktury BEKOM

## 1. Cel

Mechanizm orkiestracji umożliwia automatyczne budowanie,
uruchamianie, zatrzymywanie, diagnostykę oraz testowanie
środowiska laboratoryjnego.

Infrastruktura jest odtwarzana na podstawie konfiguracji
przechowywanej w repozytorium Git.

## 2. Technologie

- Linux
- Docker Engine
- Docker Compose v2
- Linux Bridge
- IEEE 802.1Q
- Virtual Ethernet (veth)
- Linux Network Namespaces
- nftables
- Bash
- GNU Make

Referencyjnym środowiskiem wykonawczym jest Ubuntu 24.04 LTS
na architekturze x86_64.

## 3. Architektura środowiska

Lokalna infrastruktura obejmuje:

- 18 kontenerów Docker;
- 16 hostów końcowych;
- 2 firewalle;
- 3 wirtualne przełączniki;
- 6 lokalnych VLAN-ów;
- 20 połączeń veth z przełącznikami.

Przełączniki:

| Przełącznik | Funkcja | Liczba portów |
|---|---|---:|
| br-wan | Symulowana sieć WAN | 1 |
| br-dmz | Strefa YELLOW | 4 |
| br-core | Wewnętrzne strefy bezpieczeństwa | 15 |

Liczby dotyczą bazowej infrastruktury lokalnej przed
integracją modułów zdalnych lokalizacji i monitoringu.

## 4. Docker Compose

Główny plik compose.yaml definiuje kontenery infrastruktury.

Kontenery bazowe wykorzystują network_mode: none.
Docker nie przydziela im standardowych interfejsów sieciowych
ani adresacji z domyślnej sieci bridge.

Interfejsy są tworzone przez skrypty infrastrukturalne
i przenoszone do odpowiednich przestrzeni nazw sieciowych.

Firewalle posiadają uprawnienie NET_ADMIN, wymagane do
konfiguracji routingu, nftables i interfejsów sieciowych.

Bazowe kontenery hostów pełnią funkcję szkieletu
infrastruktury do czasu integracji właściwych usług.

## 5. Struktura plików

| Plik | Przeznaczenie |
|---|---|
| compose.yaml | Definicja kontenerów |
| Makefile | Główny interfejs zarządzania |
| scripts/preflight.sh | Weryfikacja środowiska |
| scripts/up.sh | Uruchamianie infrastruktury |
| scripts/down.sh | Zatrzymywanie infrastruktury |
| scripts/configure-firewalls.sh | Konfiguracja firewalli |
| scripts/configure-hosts.sh | Konfiguracja hostów |
| scripts/enable-forwarding.sh | Aktywacja routingu |
| scripts/healthcheck.sh | Kontrola gotowości |
| scripts/status.sh | Diagnostyka |
| scripts/run-hooks.sh | Integracja modułów |
| docs/addressing.csv | Plan adresacji |
| docs/flows.csv | Macierz przepływów |

## 6. Uruchamianie infrastruktury

Procedura uruchamiania:

1. Weryfikacja wymagań systemowych.
2. Sprawdzenie konfliktów nazw i istniejących zasobów.
3. Utworzenie przełączników Linux Bridge.
4. Uruchomienie kontenerów Docker.
5. Konfiguracja interfejsów i routingu firewalli.
6. Załadowanie polityki nftables.
7. Podłączenie hostów do właściwych VLAN-ów.
8. Włączenie przekazywania pakietów IP.
9. Wykonanie hooków integracyjnych.
10. Wykonanie healthchecka.
11. Wyświetlenie stanu infrastruktury.

Przekazywanie pakietów IP jest włączane dopiero po
załadowaniu polityki bezpieczeństwa firewalli.

Ponowne wywołanie procedury uruchamiania na działającym
środowisku jest blokowane.

## 7. Konfiguracja hostów

Adresacja hostów lokalnych jest pobierana z pliku
docs/addressing.csv.

Skrypt configure-hosts.sh automatycznie:

- identyfikuje lokalne hosty;
- wybiera przełącznik i VLAN;
- tworzy połączenie veth;
- konfiguruje adres IP;
- konfiguruje bramę domyślną;
- dodaje dodatkową trasę dla hostów YELLOW.

Adresacja firewalli jest definiowana również w ich
dedykowanych skryptach konfiguracyjnych.

## 8. Zatrzymywanie infrastruktury

Procedura zatrzymywania obejmuje:

1. Wykonanie hooków pre-down.
2. Zatrzymanie i usunięcie kontenerów projektu.
3. Usunięcie przełączników i pozostałych portów BEKOM.
4. Weryfikację usunięcia zasobów.

Przełączniki i porty infrastruktury są oznaczone
atrybutem ifalias o wartości BEKOM.

Procedura nie usuwa obrazów Docker ani jawnie
zdefiniowanych wolumenów danych.

Dane zapisane wyłącznie w warstwie zapisywalnej
kontenera nie są zachowywane po jego usunięciu.

## 9. Mechanizm rollback

W przypadku błędu podczas uruchamiania wykonywana jest
procedura zatrzymywania infrastruktury.

Mechanizm ogranicza ryzyko pozostawienia częściowo
skonfigurowanego środowiska.

Rollback został zweryfikowany przez kontrolowane
wprowadzenie błędu w hooku post-network.

Po wystąpieniu błędu:

- uruchamianie zostało przerwane;
- zwrócono niezerowy kod zakończenia;
- usunięto kontenery;
- usunięto przełączniki;
- możliwe było ponowne uruchomienie środowiska.

## 10. Healthcheck

Mechanizm kontroli gotowości sprawdza:

- stan kontenerów;
- tryb sieciowy Docker;
- istnienie i oznaczenie przełączników;
- konfigurację VLAN filtering;
- liczbę portów;
- konfigurację portów access i trunk;
- adresację IPv4;
- bramy domyślne;
- dodatkowe trasy hostów YELLOW;
- stan IP forwarding;
- domyślne polityki nftables;
- wybrane dozwolone i zabronione przepływy ICMP.

Bazowa infrastruktura przechodzi 123 kontrole.

Healthcheck zwraca kod 0 w przypadku sukcesu
lub kod 1 w przypadku niezaliczenia kontroli.

## 11. Integracja dodatkowych modułów

Mechanizm hooków umożliwia rozszerzanie infrastruktury
bez bezpośredniego modyfikowania głównej procedury startowej.

Dostępne katalogi:

- scripts/hooks/post-network/
- scripts/hooks/pre-down/

Hooki są wykonywane w kolejności alfabetycznej.

Proponowana kolejność uruchamiania:

| Hook | Moduł |
|---|---|
| 10-vpn.sh | Zdalne lokalizacje i VPN |
| 20-hosts.sh | Usługi aplikacyjne |
| 30-access.sh | Dostęp administracyjny |
| 40-security.sh | Monitoring i SIEM |

Hooki zatrzymujące powinny uwzględniać odwrotną
kolejność zależności między modułami.

Każdy moduł powinien:

- zwracać kod 0 po poprawnym wykonaniu;
- zwracać kod niezerowy w przypadku błędu;
- posiadać mechanizm usuwania własnych zasobów;
- tolerować częściowo zakończone uruchamianie;
- zachowywać uzgodnioną adresację i segmentację;
- nie publikować nieuzgodnionych portów na hoście;
- nie modyfikować polityki firewalli bez uzgodnienia.

Hooki wykonywane są z uprawnieniami root.
Do repozytorium należy włączać wyłącznie zweryfikowane
skrypty integracyjne.

## 12. Obsługa środowiska

Budowanie obrazów:

    make build

Uruchamianie:

    make up

Zatrzymywanie:

    make down

Ponowne uruchamianie:

    make restart

Diagnostyka:

    make status

Kontrola gotowości:

    make healthcheck

Logi kontenerów:

    make logs

Testy modułu sieciowego:

    make test

Testy modułowe wymagają wcześniejszego zatrzymania
głównego środowiska.

## 13. Wyniki weryfikacji

| Obszar | Wynik |
|---|---:|
| Testy segmentacji VLAN | 14/14 |
| Testy routingu | 64/64 |
| Testy firewalli | 106/106 |
| Healthcheck infrastruktury | 123/123 |
| Automatyczne uruchamianie | PASS |
| Automatyczne zatrzymywanie | PASS |
| Pełny restart | PASS |
| Ochrona przed ponownym uruchomieniem | PASS |
| Rollback po awarii hooka | PASS |
| Ponowne uruchomienie po awarii | PASS |

Łącznie zaliczono 307 testów modułowych i kontroli
gotowości, niezależnie od dodatkowych testów cyklu życia.

Zaobserwowany czas uruchamiania infrastruktury
z healthcheckiem wynosił od 55 do 72 sekund.

Materiały dowodowe znajdują się w evidence/bekom-04/.

## 14. Ograniczenia i dalsza integracja

Aktualna wersja obejmuje bazową infrastrukturę lokalną.

Integracja VPN, usług biznesowych, dostępu administracyjnego
oraz centralnego monitoringu wymaga rozszerzenia konfiguracji.

Po integracji należy dostosować oczekiwaną liczbę kontenerów
i portów oraz rozszerzyć healthcheck o testy usług.

Kontrole polityki DROP nie zastępują pełnej weryfikacji
wszystkich reguł macierzy komunikacji.

Test rollbacku obejmuje kontrolowaną awarię hooka.
Nie stanowi dowodu odporności na wszystkie możliwe awarie,
w szczególności awarię systemu lub Docker Engine.

Równoczesne uruchamianie procedur zarządzania środowiskiem
nie jest obecnie obsługiwane.
