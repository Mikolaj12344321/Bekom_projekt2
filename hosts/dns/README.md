# Serwery DNS Unbound (`hosts/dns/`)

Moduł dostarcza dwupoziomową infrastrukturę DNS opartą na serwerze **Unbound** dla lokalnej domeny `bekom.test`:

- **`DNS-01` (`dns01`, `10.10.10.10/24`, `VLAN 10 YELLOW`)** – główny, lokalny serwer autorytatywny dla strefy `bekom.test` oraz strefy odwrotnej `10.in-addr.arpa.`, rejestrujący zapytania i odpowiedzi na potrzeby analizy w `SIEM-01`.
- **`DNS-02` (`dns02`, `10.10.20.53/24`, `VLAN 20 BLUE`)** – serwer przekazujący (*forwarder*) z pamięcią podręczną obsługujący hosty ze stref `GREEN` (`VLAN 30`) i `BLUE` (`VLAN 20`), przekazujący zapytania do `DNS-01` bez otwierania bezpośredniej komunikacji `GREEN` → `YELLOW`.

## 1. Struktura katalogu

```text
hosts/dns/
├── Dockerfile                        # bekom/host-dns:1.0 (Alpine 3.22, Unbound, OpenSSH, nftables)
├── compose.yaml                      # definicje kontenerów dns01 i dns02 (network_mode: none)
├── entrypoint.sh                     # wybór profilu (DNS_ROLE), unbound-checkconf, start sshd i unbound
├── sshd_config                       # dostęp SSH wyłącznie dla admin@10.10.50.10
├── dns01/
│   ├── unbound.conf                  # główny serwer DNS (ACL: DNS-02, PROXY-01; logi zapytań)
│   ├── zone-bekom.conf               # rekordy A i PTR dla domeny bekom.test
│   ├── nftables.conf                 # firewall hostowy DNS-01 (F10, F13, F16)
│   └── rsyslog-siem.conf.example     # szablon eksportu logów po TLS TCP/6514 do SIEM-01
├── dns02/
│   ├── unbound.conf                  # forwarder z cache (ACL: GREEN, BLUE, SCAN-01 -> forward 10.10.10.10)
│   └── nftables.conf                 # firewall hostowy DNS-02 (F09, F10, F13, F16, F18)
├── scripts/
│   ├── build.sh                      # budowanie obrazu bekom/host-dns:1.0
│   └── apply-dns-firewalls.sh        # ładowanie reguł nftables i sysctl przez nsenter
└── tests/
    ├── compose.yaml                  # kontenery testowe w network_mode: none
    └── test-dns.sh                   # testy modułowe z VLAN-ami, forwardingiem, cache, ACL i logami
```

## 2. Zgodność z macierzą przepływów

| Ruch | Źródło | Cel | Protokół i port | Punkt kontroli |
|---|---|---|---|---|
| Zapytania ze strefy biurowej (`F09`) | `PC-01`, `PC-02`, `APP-01` (`10.10.30.0/24`) | `DNS-02` (`10.10.20.53`) | `UDP/53`, `TCP/53` | `FW-INTERNAL`, `DNS-02` (`nftables` + `access-control`) |
| Zapytania wewnątrz DMZ | `WEB-01`, `SHARED-01` (`10.10.20.0/24`) | `DNS-02` (`10.10.20.53`) | `UDP/53`, `TCP/53` | `DNS-02` (`nftables` + `access-control`) |
| Przekazywanie zapytań (`F10`) | `DNS-02` (`10.10.20.53`) | `DNS-01` (`10.10.10.10`) | `UDP/53`, `TCP/53` | `FW-INTERNAL`, `DNS-01` (`nftables` + `access-control`) |
| Zapytania wewnątrz strefy brzegowej | `PROXY-01` (`10.10.10.20`) | `DNS-01` (`10.10.10.10`) | `UDP/53`, `TCP/53` | `DNS-01` (`nftables` + `access-control`) |
| Eksport logów (`F16`) | `DNS-01`, `DNS-02` | `SIEM-01` (`10.10.60.10`) | `TCP/6514` (TLS) | `FW-INTERNAL`, `OUTPUT` na `DNS-01`/`DNS-02` |
| Administracja (`F13`) | `JUMP-01` (`10.10.50.10`) | `DNS-01`, `DNS-02` | `TCP/22` | `FW-INTERNAL`, `sshd` + `nftables` |

Bezpośrednie zapytania z `GREEN`, `RED`, `MGMT` lub `WAN` do `DNS-01` oraz zapytania ze stref `RED`, `MGMT`, `YELLOW` lub `WAN` do `DNS-02` są blokowane dwuwarstwowo: w regułach `nftables` oraz w dyrektywach `access-control` Unbound.

## 3. Logi zapytań i pamięć podręczna

- Oba serwery zapisują zapytania i odpowiedzi ze znacznikiem czasu ASCII do pliku `/var/log/unbound/unbound.log` (`log-queries: yes`, `log-replies: yes`, `log-tag-queryreply: yes`).
- Na `DNS-01` skonfigurowano `local-zone: "." static`, dzięki czemu w izolowanym laboratorium zapytania spoza `bekom.test.` oraz `10.in-addr.arpa.` otrzymują natychmiastową odpowiedź `NXDOMAIN` (bez zawieszania na próbach kontaktu z serwerami root w Internecie), a sama próba odpytania zewnętrznej domeny zostaje zarejestrowana w logu.
- `DNS-02` buforuje odpowiedzi w pamięci podręcznej (`msg-cache-size: 8m`, `rrset-cache-size: 16m`, `cache-min-ttl: 60`, `cache-max-ttl: 3600`, `prefetch: yes`) i działa z `forward-first: no` (nigdy nie pomija `DNS-01`).

## 4. Budowanie i testowanie

Budowanie obrazu:

```bash
./hosts/dns/scripts/build.sh
```

lub przez Docker Compose:

```bash
docker compose -f hosts/dns/compose.yaml build
```

Uruchomienie testów modułowych z podłączaniem VLAN-ów przez `veth` na systemie Linux:

```bash
sudo ./hosts/dns/tests/test-dns.sh
```

Podgląd logów zapytań na działającym kontenerze:

```bash
docker exec dns01 tail -n 30 /var/log/unbound/unbound.log
docker exec dns02 tail -n 30 /var/log/unbound/unbound.log
```

## 5. Wyniki weryfikacji i materiały dowodowe

Wykonano budowę obrazu `bekom/host-dns:1.0`, kontrolę startu w `network_mode: none` oraz testy end-to-end przekazywania zapytań, pamięci podręcznej, kontroli dostępu i logowania (`38/38 PASS`). Artefakty zapisano w `evidence/bekom-19/`:

- `evidence/bekom-19/test-results.txt` – pełny zapis przebiegu 38 testów pozytywnych i negatywnych;
- `evidence/bekom-19/dns01-unbound.log` – rzeczywiste logi zapytań i odpowiedzi zarejestrowane na `DNS-01` (w tym zapytania przekazane z `10.10.20.53` z randomizacją `0x20` oraz odpowiedź `NXDOMAIN` dla domeny zewnętrznej);
- `evidence/bekom-19/dns02-unbound.log` – rzeczywiste logi zapytań klienta `10.10.30.10` oraz odpowiedzi z pamięci podręcznej na `DNS-02`;
- `evidence/bekom-19/nftables-dns01.txt` oraz `evidence/bekom-19/nftables-dns02.txt` – załadowane w jądrze zestawy reguł firewalli hostowych.

Szczegółowy opis architektury usługi, diagramów konfiguracji oraz modelu operacyjnego znajduje się w [docs/hosts/dns.md](../../docs/hosts/dns.md).
