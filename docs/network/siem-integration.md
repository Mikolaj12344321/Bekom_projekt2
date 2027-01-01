# SIEM-01 — integracja rzeczywistych zdarzeń (BEKOM-26)

## Architektura

SIEM-01 (10.10.60.10/24, VLAN 60) odbiera logi TCP/6514 szyfrowane
i wzajemnie uwierzytelniane przy użyciu TLS. FW-EDGE (10.10.10.1)
i FW-INTERNAL (10.10.60.1) używają odrębnych certyfikatów klientów.
Nie publikujemy portów Dockera na laptopie. Wazuh Manager jest
częścią SIEM-01 — nie posiada interfejsu w sieci laboratoryjnej
i analizuje plik zdarzeń z wolumenu zamontowanego tylko do odczytu.

```text
FW-EDGE: NFLOG grupa 10 ─ ulogd ─ rsyslog ┐
                                            ├─ TCP/6514 mTLS ─ SIEM-01
FW-INTERNAL: grupa 20 ─ ulogd ─ rsyslog ──┘                       │
                                                              firewall.log
                                                                   │
                                                      Wazuh Manager (RO)
                                                                   │
                                                      dekoder → reguły
                                                                   │
                                                              alerts.json
```

Dostęp SSH do kolektora pozostaje ograniczony do JUMP-01.
Reguły nftables urządzeń sieciowych nie są rozluźniane. Lokalne CA
SIEM jest niezależne od CA usług biznesowych; klucz CA pozostaje
na hoście laboratoryjnym, a każdy klient otrzymuje wyłącznie swój klucz.

## Uruchomienie

Na Linuksie po zatrzymaniu wcześniejszego środowiska:

```bash
make build-siem
make up
make healthcheck
mkdir -p evidence/bekom-26
set -o pipefail
make test-siem 2>&1 | tee evidence/bekom-26/test-results.txt
```

Certyfikaty w `security/siem/.runtime/` są wyłączone z Git. Wazuh
jest pobierany z ustaloną wersją obrazu taką jak w module development.
Warunkiem odbioru jest rzeczywiste uruchomienie obrazu i przejście
testów. Wolumen `siem_logs` jest zachowywany przez `make down`;
testy porównują nowe zdarzenia z unikatowymi portami źródłowymi,
nie zaliczają poprzednich logów jako nowych.

## Weryfikacja

- ALLOW na FW-INTERNAL oraz FW-EDGE (HTTPS przez DNAT).
- DROP na FW-EDGE oraz FW-INTERNAL (przy rzeczywistym ruchu TCP).
- Odbiór właściwego zdarzenia z faktycznym portem źródłowym.
- Brak przyjęcia danych bez certyfikatu klienta i przez plaintext.
- Dekodowanie ALLOW/DROP oraz alarm Wazuh 100110 po pięciu
  blokadach PC-02 → DB-01 w ciągu 60 s; cztery blokady PC-01
  nie mogą wywołać tej korelacji. Test odczekuje 65 s po
  wcześniejszych próbach, by odizolować okno czasowe.

Wyniki należy rejestrować w `evidence/bekom-26/` dopiero po wykonaniu
testów na hoście. Nie należy dodawać prywatnych kluczy ani sekretów.

## F14 — panel HTTPS i dostęp administracyjny

Udostępniamy na SIEM-01 port TCP/443 wyłącznie dla JUMP-01.
ADMIN-01 łączy się z bastionem przy użyciu SSH, który dopuszcza
przekierowanie lokalne do 10.10.60.10:443. Panel dodatkowo wymaga
certyfikatu klienta admin01.bekom.test z lokalnego CA SIEM. Klucz
klienta pozostaje na ADMIN-01, nie jest kopiowany na bastion.
Przeglądarka lub klient HTTPS weryfikuje certyfikat serwera.

Panel pozwala odczytywać i filtrować rzeczywiste zdarzenia NFLOG,
logi usług oraz alerty reguł BEKOM z Wazuh. Wazuh zapisuje alerty
do osobnego wolumenu, który kolektor odczytuje w trybie RO.
Nie publikujemy portów hosta ani portów API Wazuh.

Przykład uruchomienia tunelu na ADMIN-01:

```bash
sudo docker exec -u admin -it admin01 ssh -N \
  -L 127.0.0.1:9443:10.10.60.10:443 jump01
```

W drugim terminalu można odczytać panel klientem Python wewnątrz
ADMIN-01; gotowy test poniżej realizuje tunel, walidację TLS i
odczyt API automatycznie. Panel nie jest dostępny bezpośrednio
z przeglądarki laptopa.

## F16 — logi rzeczywistych usług

DNS-01, DNS-02, WEB-01 i SHARED-01 wysyłają wpisy z dzienników
Unbound, Nginx i Samba (oraz lokalnego SSH, jeśli powstały wpisy).
Każdy host ma osobny certyfikat klienta mTLS. Eksport odczytuje
pliki usług; nie generuje sztucznych pozytywnych zdarzeń.
Kolektor oddziela logi hostów od logów firewalli i zapisuje adres
źródła połączenia w polu source_ip. Logi hostów są dostępne w panelu;
reguły korelacyjne Wazuh dotyczą zdarzeń firewalli.

```bash
make build-siem
make up
mkdir -p evidence/bekom-27
set -o pipefail
make test-siem-services 2>&1 | tee evidence/bekom-27/siem-services-results.txt
```

Test generuje unikatowe zapytanie DNS, żądanie HTTPS, pojedynczą
odrzuconą próbę logowania SMB i pięć nowych blokad GREEN → RED.
Sprawdza obecność tych wpisów w panelu, alert Wazuh, mTLS i izolację
portu 443. Dowody JSON trafiają do evidence/bekom-27/siem-services.

## Zakres i ograniczenia PoC

Panel jest lekkim interfejsem odczytu, nie oficjalnym Wazuh Dashboard
ani Indexerem. Pokazuje maksymalnie 100 dopasowań z ostatnich 2 MB
każdego pliku, bez indeksowania pełnej historii. Eksporter plików
ponawia bieżący wpis po błędzie sieci, ale nie zapewnia trwałej
kolejki ani deduplikacji po restarcie. F16 dla HIDS-01 jest wdrożone
w integracji BEKOM-28: osobny certyfikat klienta, plik hids.log i sekcja
Alerty HIDS w panelu. Odbiór opisano w [projekcie HIDS](../security/hids.md).
BEKOM-29 realizuje F16 dla rzeczywistych zdarzeń EVE z NIDS-01:
certyfikat klienta nids01, osobny plik nids.log i sekcja NIDS
w panelu. Odbiór: [projekt NIDS](../security/nids.md).
Skaner pozostaje elementem projektowym; nie uruchamiamy atrap.

Regresje po integracji NIDS: SIEM 32/32, panel i logi usług 15/15, HIDS 24/24, NIDS 30/30. Zob. [odbiór końcowy](../final-acceptance.md).

## Powtarzalność korelacji Wazuh

W środowisku laboratoryjnym ustawiamy:

- analysisd.event_threads=1
- analysisd.rule_matching_threads=1

Ograniczamy współbieżność przetwarzania zdarzeń.
Reguła 100110 nadal wymaga pięciu blokad z tego
samego adresu źródłowego w ciągu 60 sekund.

Konfiguracja jest stosowana automatycznie podczas
uruchamiania infrastruktury.
