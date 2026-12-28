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

## Zakres

Ten moduł obejmuje F15 oraz rzeczywisty odbiór i analizę zdarzeń
obu firewalli. Nie jest pełną instalacją Wazuh Dashboard/Indexer.
F14 (dostęp HTTPS do interfejsu SIEM) i F16 (pozostałe źródła logów)
wymagają oddzielnej integracji. Nie uruchamiamy atrap HIDS, NIDS
ani skanera na portach docelowych.
