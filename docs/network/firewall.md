# Polityka bezpieczeństwa sieciowego – BEKOM-03

## 1. Cel modułu

Moduł odpowiada za egzekwowanie polityki bezpieczeństwa
komunikacji pomiędzy strefami infrastruktury BEKOM.

Filtrowanie realizowane jest za pomocą nftables
na dwóch dedykowanych firewallach:

- FW-EDGE – firewall brzegowy;
- FW-INTERNAL – firewall wewnętrzny.

Oba urządzenia działają jako routery warstwy trzeciej
oraz stanowe firewalle sieciowe.

## 2. Architektura

```
                     WAN
                      |
                   SW-WAN
                      |
                   FW-EDGE
                      |
                   SW-DMZ
                  VLAN 10
                      |
                 FW-INTERNAL
                      |
                 Trunk 802.1Q
                      |
                   SW-CORE
                      |
        +------+------+------+------+------+
        |      |      |      |      |
       VLAN   VLAN   VLAN   VLAN   VLAN
        20     30     40     50     60
       BLUE  GREEN   RED   MGMT   SOC
```

FW-EDGE kontroluje komunikację pomiędzy siecią WAN,
tunelami VPN oraz strefą YELLOW.

FW-INTERNAL kontroluje komunikację pomiędzy strefami
YELLOW, BLUE, GREEN, RED, MGMT i SOC.

Komunikacja pomiędzy hostami należącymi do tego samego
VLAN-u nie przechodzi przez firewall routujący.
Jej kontrola wymaga zabezpieczeń na hostach lub
dodatkowych mechanizmów warstwy drugiej.

## 3. Implementacja

Konfiguracje firewalli znajdują się w plikach:

- network/firewall/edge/nftables.conf
- network/firewall/internal/nftables.conf

Skrypt ładujący konfigurację:

- network/scripts/apply-firewall-rules.sh

Źródła informacji o adresacji i przepływach:

- docs/addressing.csv
- docs/flows.csv

Każdy firewall posiada własną przestrzeń nazw sieciowych,
a tym samym niezależną konfigurację nftables,
tablicę routingu oraz mechanizm conntrack.

## 4. Domyślna polityka bezpieczeństwa

Łańcuchy INPUT, OUTPUT oraz FORWARD posiadają
domyślną politykę DROP.

Dozwolone są wyłącznie przepływy zdefiniowane
w konfiguracji firewalla.

Pakiety niepasujące do reguł zezwalających
są kierowane do łańcucha drop_log.

## 5. Filtrowanie stanowe

Firewalle wykorzystują mechanizm connection tracking.

Obsługiwane stany:

- NEW – pakiet należący do nowego połączenia;
- ESTABLISHED – pakiet należący do istniejącego połączenia;
- RELATED – pakiet związany z istniejącym połączeniem;
- INVALID – pakiet o nieprawidłowym lub nierozpoznanym stanie.

Nowe połączenia wymagają dopasowania do reguły
zezwalającej na określony przepływ.

Pakiety ESTABLISHED i RELATED są akceptowane,
natomiast pakiety INVALID są odrzucane.

Dzięki temu odpowiedzi na dozwolone połączenia
nie wymagają osobnych reguł zezwalających na inicjowanie
połączeń w przeciwnym kierunku.

## 6. Anti-spoofing

Łańcuch antispoof sprawdza zgodność źródłowego adresu IP
z interfejsem, przez który pakiet został odebrany.

Przykładowo pakiety odebrane przez interfejs lan0.30
muszą posiadać adres źródłowy z podsieci 10.10.30.0/24.

Pakiety niespełniające tego warunku są odrzucane.

Mechanizm ogranicza podszywanie się pod hosty
z innych stref bezpieczeństwa.

Nie zapewnia pełnej ochrony przed podszywaniem się
pod inny host w obrębie tego samego VLAN-u.

## 7. Translacja adresów

FW-EDGE realizuje DNAT dla publicznej usługi HTTPS.

Adres publiczny:

    192.0.2.10:443/TCP

Adres docelowy:

    10.10.10.20:443/TCP

Translacja wykonywana jest w łańcuchu PREROUTING.

Reguła FORWARD zezwala wyłącznie na odpowiedni ruch,
który został wcześniej poddany DNAT.

Bezpośredni dostęp z WAN do prywatnego adresu
PROXY-01 jest blokowany.

Odwrotna translacja pakietów odpowiedzi realizowana
jest automatycznie przez conntrack.

## 8. Najważniejsze dozwolone przepływy

| Źródło | Cel | Protokół | Port |
|---|---|---|---|
| WAN | PROXY-01 przez DNAT | TCP | 443 |
| PROXY-01 | WEB-01 | TCP | 443 |
| WEB-01 | APP-01 | TCP | 8443 |
| PC-01, PC-02 | WEB-01 | TCP | 443 |
| PC-01, PC-02 | SHARED-01 | TCP | 445 |
| Hosty GREEN | DNS-02 | TCP/UDP | 53 |
| DNS-02 | DNS-01 | TCP/UDP | 53 |
| APP-01 | DB-01 | TCP | 5432 |
| JUMP-01 | Zarządzane hosty lokalne | TCP | 22 |
| JUMP-01 | SIEM-01 | TCP | 443 |
| Firewalle | SIEM-01 | TCP | 6514 |
| Wybrane hosty | SIEM-01 | TCP | 6514 |
| Hosty GREEN | HIDS-01 | TCP | 1514,1515 |

Szczegółowe ograniczenia adresów źródłowych,
docelowych i interfejsów zawarte są w konfiguracji
nftables oraz macierzy przepływów.

## 9. Logowanie zdarzeń

Firewalle wykorzystują mechanizm NFLOG.

| Firewall | Grupa NFLOG |
|---|---:|
| FW-EDGE | 10 |
| FW-INTERNAL | 20 |

Prefiksy zdarzeń:

- BEKOM FW-EDGE ALLOW
- BEKOM FW-EDGE DROP
- BEKOM FW-INTERNAL ALLOW
- BEKOM FW-INTERNAL DROP

Łańcuch allow_log rejestruje pakiety dopasowane
do reguł zezwalających na nowe połączenia.

Łańcuch drop_log rejestruje pakiety odrzucane
przez politykę bezpieczeństwa.

Logowanie odrzuconych pakietów ograniczone jest
do 20 zdarzeń na sekundę z dopuszczalną serią
40 pakietów.

Ograniczenie dotyczy logowania, a nie odrzucania
pakietów. Pakiety przekraczające limit również
są odrzucane.

Pakiety należące do istniejących połączeń
nie są standardowo logowane pojedynczo.

## 10. Integracja z SIEM

Docelowy przepływ informacji:

    nftables
        |
       NFLOG
        |
       ulogd2
        |
       rsyslog
        |
    TCP/6514
        |
      SIEM-01
        |
       Wazuh

Parametry komunikacji:

| Parametr | Wartość |
|---|---|
| Adres SIEM-01 | 10.10.60.10 |
| Port | TCP/6514 |
| Adres źródłowy FW-EDGE | 10.10.10.1 |
| Adres źródłowy FW-INTERNAL | 10.10.60.1 |
| Grupa NFLOG FW-EDGE | 10 |
| Grupa NFLOG FW-INTERNAL | 20 |
| Docelowy transport | Syslog over TLS |

Oczekiwane pola zdarzenia:

- znacznik czasu;
- identyfikator firewalla;
- decyzja ALLOW lub DROP;
- interfejs wejściowy;
- interfejs wyjściowy;
- źródłowy adres IP;
- docelowy adres IP;
- protokół transportowy;
- port źródłowy;
- port docelowy.

Konfiguracja odbiornika NFLOG, transportu TLS
oraz reguł korelacji SIEM realizowana jest
w ramach modułu Security & Monitoring.

## 11. Uruchamianie

Z katalogu głównego repozytorium:

```bash
sudo ./network/scripts/setup-firewalls.sh
sudo ./network/scripts/apply-firewall-rules.sh
```

Skrypt apply-firewall-rules.sh najpierw weryfikuje
składnię obu konfiguracji, a następnie je ładuje.

Konfiguracje zawierają instrukcję flush ruleset,
dlatego stanowią kompletną politykę nftables
danego firewalla.

Dodatkowe moduły nie powinny niezależnie nadpisywać
konfiguracji nftables.

## 12. Testy automatyczne

Pliki środowiska testowego:

- network/tests/test-firewall.sh
- network/tests/compose-firewall.yaml
- network/tests/firewall/Dockerfile
- network/tests/firewall/probe.py

Uruchomienie:

```bash
sudo docker compose \
    -f network/tests/compose-firewall.yaml \
    build wan01

mkdir -p evidence/bekom-03

set -o pipefail

sudo ./network/tests/test-firewall.sh 2>&1 \
    | tee evidence/bekom-03/test-results.txt
```

Testy wymagają wolnej infrastruktury BEKOM.
Nie należy ich uruchamiać równocześnie
z właściwym środowiskiem integracyjnym.

Skrypt tworzy 17 hostów testowych,
uruchamia firewalle, konfiguruje sieć,
ładuje politykę bezpieczeństwa,
wykonuje testy i usuwa środowisko.

Usługi aplikacyjne symulowane są przez serwery TCP i UDP.

Przed testami negatywnymi sprawdzana jest
dostępność odpowiedniej usługi docelowej.

## 13. Wyniki testów

Data wykonania: 15.12.2026.

| Parametr | Wynik |
|---|---:|
| Liczba testów | 106 |
| Testy zaliczone | 106 |
| Testy niezaliczone | 0 |
| Skuteczność | 100% |

Potwierdzono:

- dozwolone przepływy pomiędzy strefami;
- blokowanie niedozwolonych przepływów;
- filtrowanie na podstawie adresów IP i portów;
- filtrowanie stanowe;
- działanie DNAT;
- podstawową ochronę anti-spoofing;
- domyślną politykę odrzucania;
- komunikację firewalli z symulowanym odbiornikiem logów;
- generowanie zdarzeń NFLOG na obu firewallach.

## 14. Dowody laboratoryjne

Materiały znajdują się w katalogu:

    evidence/bekom-03/

Obejmują między innymi:

- wyniki testów automatycznych;
- konfiguracje nftables;
- liczniki pakietów;
- tablice routingu;
- konfigurację VLAN;
- listę usług testowych;
- przechwycone zdarzenia NFLOG w formacie PCAP;
- tekstową reprezentację przechwyconych pakietów.

## 15. Diagnostyka

Wyświetlenie reguł:

```bash
sudo docker exec fw-edge nft list ruleset
sudo docker exec fw-internal nft list ruleset
```

Wyświetlenie liczników odrzuconych pakietów:

```bash
sudo docker exec fw-internal \
    nft list chain inet bekom_filter drop_log
```

Wyświetlenie aktywnych połączeń:

```bash
sudo docker exec fw-internal conntrack -L
```

Przechwytywanie zdarzeń NFLOG:

```bash
sudo docker exec fw-edge tcpdump -i nflog:10 -nn
sudo docker exec fw-internal tcpdump -i nflog:20 -nn
```

## 16. Ograniczenia i zadania integracyjne

Testy wykorzystują symulowane usługi TCP i UDP.
Nie potwierdzają działania rzeczywistych protokołów
aplikacyjnych ani konfiguracji TLS.

Do wykonania podczas integracji pozostają:

- weryfikacja reguł dla rzeczywistych tuneli VPN;
- dopuszczenie zatwierdzonych przepływów administracyjnych
  do zdalnych firewalli przez FW-INTERNAL;
- ustalenie i wdrożenie profilu skanera podatności;
- ustalenie komunikacji DNS z resolverami zewnętrznymi;
- weryfikacja transportu zdarzeń NFLOG do SIEM;
- konfiguracja i weryfikacja korelacji zdarzeń;
- zabezpieczenie komunikacji wewnątrz poszczególnych VLAN-ów;
- weryfikacja ochrony przed podszywaniem się pod hosty
  należące do tej samej podsieci;
- ponowne wykonanie testów po integracji usług.

Testy negatywne oraz zbiorcze liczniki potwierdzają
działanie polityki w przygotowanych scenariuszach.
Nie stanowią dowodu bezpieczeństwa wszystkich
możliwych przepływów sieciowych.
